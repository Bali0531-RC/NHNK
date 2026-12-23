import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/native_calendar_sync.dart';

void main() {
  test('the sync window covers whole weeks, so edge cancellations are inside it', () {
    api.CalendarEntry at(DateTime s, DateTime e) => api.CalendarEntry.fromModern(
        startEpoch: s.millisecondsSinceEpoch, endEpoch: e.millisecondsSinceEpoch,
        location: '', title: 't', eventType: 0, subjectCode: '', teacher: '');
    // Wednesday 10:00 to the next week's Tuesday 12:00.
    final w = NativeCalendarSync.syncWindowFor([
      at(DateTime(2026, 12, 16, 10), DateTime(2026, 12, 16, 12)),
      at(DateTime(2026, 12, 22, 10), DateTime(2026, 12, 22, 12)),
    ]);
    expect(DateTime.fromMillisecondsSinceEpoch(w.start), DateTime(2026, 12, 14));
    expect(DateTime.fromMillisecondsSinceEpoch(w.end), DateTime(2026, 12, 28));
  });

  test('a fetched week with no classes left is still inside the window', () {
    final fetched = (from: DateTime(2026, 12, 14), to: DateTime(2026, 12, 27, 23, 59, 59));
    final emptied = NativeCalendarSync.syncWindowFor([], fetched: fetched);
    expect(DateTime.fromMillisecondsSinceEpoch(emptied.start), DateTime(2026, 12, 14));
    expect(DateTime.fromMillisecondsSinceEpoch(emptied.end), DateTime(2026, 12, 28));
  });

  test("an event without the app's key is never deleted", () {
    final plan = NativeCalendarSync.planReconcile(
        [ExistingSyncEvent(id: '1', syncKey: '', contentHash: '', startEpoch: 5)],
        [], 0, 10);
    expect(plan.toDeleteIds, isEmpty);
  });
}
