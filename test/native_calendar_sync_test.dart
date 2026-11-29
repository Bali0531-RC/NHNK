import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/native_calendar_sync.dart';

CalendarEntry _makeClass({
  required String id,
  required DateTime start,
  required DateTime end,
  String title = 'Adatbázisok',
  String location = 'IB028',
}) {
  return CalendarEntry.fromModern(
    startEpoch: start.millisecondsSinceEpoch,
    endEpoch: end.millisecondsSinceEpoch,
    location: location,
    title: title,
    eventType: 0,
    subjectCode: 'BMEVITMA004',
    teacher: 'Teszt Oktató',
    classInstanceId: id,
  );
}

void main() {
  test('NativeCalendarSync is completely idempotent across unchanged re-syncs', () {
    final start = DateTime(2026, 12, 1, 10, 15);
    final end = DateTime(2026, 12, 1, 11, 45);
    final desired = NativeCalendarSync.buildDesiredEvents(
      [_makeClass(id: 'inst-42', start: start, end: end)],
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );

    final firstPlan = NativeCalendarSync.planReconcile(
      const [],
      desired,
      start.millisecondsSinceEpoch,
      end.millisecondsSinceEpoch,
    );
    expect(firstPlan.toInsert.length, 1);
    expect(firstPlan.toUpdate, isEmpty);
    expect(firstPlan.toDeleteIds, isEmpty);

    // Second sync with identical state: zero inserts, zero updates, zero deletes!
    final existing = [
      ExistingSyncEvent(
        id: 'row-1',
        syncKey: desired.single.syncKey,
        contentHash: desired.single.contentHash,
        startEpoch: desired.single.startEpoch,
      ),
    ];
    final secondPlan = NativeCalendarSync.planReconcile(
      existing,
      desired,
      start.millisecondsSinceEpoch,
      end.millisecondsSinceEpoch,
    );
    expect(secondPlan.toInsert, isEmpty);
    expect(secondPlan.toUpdate, isEmpty);
    expect(secondPlan.toDeleteIds, isEmpty);
    expect(secondPlan.unchangedCount, 1);
  });

  test('NativeCalendarSync updates room changes in place and deletes cancelled/duplicate events', () {
    final start = DateTime(2026, 12, 1, 10, 15);
    final end = DateTime(2026, 12, 1, 11, 45);
    final initial = NativeCalendarSync.buildDesiredEvents(
      [
        _makeClass(id: 'inst-1', start: start, end: end, location: 'QBF13'),
        _makeClass(id: 'inst-2', start: start.add(const Duration(hours: 2)), end: end.add(const Duration(hours: 2))),
      ],
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );

    // Suppose inst-1 moved room QBF13 -> IB028, and inst-2 was cancelled;
    // plus an accidental duplicate row for inst-1 exists.
    final existing = [
      ExistingSyncEvent(
        id: 'row-1',
        syncKey: initial[0].syncKey,
        contentHash: initial[0].contentHash,
        startEpoch: initial[0].startEpoch,
      ),
      ExistingSyncEvent(
        id: 'row-1-dup',
        syncKey: initial[0].syncKey,
        contentHash: initial[0].contentHash,
        startEpoch: initial[0].startEpoch,
      ),
      ExistingSyncEvent(
        id: 'row-2',
        syncKey: initial[1].syncKey,
        contentHash: initial[1].contentHash,
        startEpoch: initial[1].startEpoch,
      ),
    ];

    final updatedDesired = NativeCalendarSync.buildDesiredEvents(
      [_makeClass(id: 'inst-1', start: start, end: end, location: 'IB028')],
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );

    final plan = NativeCalendarSync.planReconcile(
      existing,
      updatedDesired,
      start.millisecondsSinceEpoch,
      end.add(const Duration(hours: 4)).millisecondsSinceEpoch,
    );

    expect(plan.toInsert, isEmpty);
    expect(plan.toUpdate.length, 1);
    expect(plan.toUpdate.single.existingId, 'row-1');
    expect(plan.toUpdate.single.desired.location, 'IB028');
    expect(plan.toDeleteIds, containsAll(['row-1-dup', 'row-2']));
  });
}
