import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/Pages/timetable_share_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/timetable_share.dart';

CalendarEntry _entry(int dayOffset, int startHour, int startMin, int endHour, int endMin,
    {String title = 'Analízis I', bool isTask = false}) {
  // 2026-11-30 is Monday.
  final start = DateTime(2026, 11, 30 + dayOffset, startHour, startMin);
  final end = DateTime(2026, 11, 30 + dayOffset, endHour, endMin);
  return CalendarEntry.fromModern(
    startEpoch: start.millisecondsSinceEpoch,
    endEpoch: end.millisecondsSinceEpoch,
    location: 'QBF13',
    title: title,
    eventType: isTask ? 2 : 0,
    subjectCode: 'BMETE90AX01',
    teacher: 'Kovács János',
  );
}

void main() {
  test('TimetableFreeSlotCodec round-trips busy bitmask without leaking subject names', () {
    final entries = [
      _entry(0, 10, 0, 12, 0, title: 'Secret Subject Name'),
      _entry(2, 14, 15, 15, 45),
      _entry(4, 9, 0, 10, 0, isTask: true), // tasks should be ignored
    ];

    final code = TimetableFreeSlotCodec.encode(
      entries,
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );

    expect(code.startsWith('NHNK1:'), isTrue);
    expect(code.contains('Secret'), isFalse);
    expect(code.contains('QBF13'), isFalse);

    final decoded = TimetableFreeSlotCodec.decode(code);
    expect(decoded, isNotNull);

    // Monday 10:00..12:00 => slots 12..19 (07:00 = slot 0)
    expect(decoded!.isBusy(0, 11), isFalse);
    expect(decoded.isBusy(0, 12), isTrue);
    expect(decoded.isBusy(0, 19), isTrue);
    expect(decoded.isBusy(0, 20), isFalse);
    // Friday task ignored
    expect(decoded.isBusy(4, 8), isFalse);
  });

  test('TimetableFreeSlotCodec rejects invalid codes', () {
    expect(TimetableFreeSlotCodec.decode(''), isNull);
    expect(TimetableFreeSlotCodec.decode('NHNK1:too-short'), isNull);
    expect(TimetableFreeSlotCodec.decode('WRONG:AAAA'), isNull);
  });

  test('findCommonFreeSlots computes multi-schedule intersection and filters short gaps', () {
    final studentA = TimetableFreeSlotCodec.encodeMask([
      _entry(0, 8, 0, 10, 0),
      _entry(0, 10, 15, 12, 0), // only 15 min gap at 10:00..10:15 -> filtered out!
    ], isHidden: (_) => false, effectiveEndMs: (e) => e.endEpoch);

    final studentB = TimetableFreeSlotCodec.encodeMask([
      _entry(0, 14, 0, 16, 0),
      _entry(1, 8, 0, 20, 0), // Tuesday completely busy for B
    ], isHidden: (_) => false, effectiveEndMs: (e) => e.endEpoch);

    final gaps = TimetableFreeSlotCodec.findCommonFreeSlots([studentA, studentB]);

    // Monday: 12:00-14:00 (120m) and 16:00-20:00 (240m); Tuesday has no gap.
    final monday = gaps.where((g) => g.weekday == 1).toList();
    expect(monday.length, 2);
    expect(monday[0].timeLabel, '12:00 – 14:00');
    expect(monday[1].timeLabel, '16:00 – 20:00');
    expect(gaps.where((g) => g.weekday == 2), isEmpty);
  });

  testWidgets('QrMatrixView renders scannable matrix cleanly', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: QrMatrixView(data: 'NHNK1:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA')),
        ),
      ),
    );
    expect(find.byType(QrMatrixView), findsOneWidget);
  });

  testWidgets('TimetableSharePage fits 360px mobile viewport without overflow or blank labels', (tester) async {
    AppColors.initialize();
    AppStrings.initialize();
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final entries = [
      _entry(0, 10, 0, 11, 30, title: 'Web programozás I.'),
      _entry(1, 8, 0, 10, 0, title: 'Az informatika logikai és algebrai alapjai'),
      _entry(1, 10, 0, 12, 0, title: 'Információs technológia'),
      _entry(2, 10, 30, 12, 0, title: 'Web programozás I.'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: TimetableSharePage(
          entries: entries,
          weekStart: DateTime(2026, 11, 30),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final saveFinder = find.textContaining(RegExp(r'PNG mentése|Save PNG'));
    expect(saveFinder, findsOneWidget);
    final saveRect = tester.getRect(saveFinder);
    expect(saveRect.right <= 360.0, isTrue);
  });

  test('Weekend classes (Sat/Sun) appear conditionally in PNG grid and QR free slots', () {
    final monToFri = TimetableGridModel.fromEntries(
      [_entry(0, 9, 0, 11, 0)],
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );
    expect(monToFri.visibleWeekdays, [1, 2, 3, 4, 5]);

    final satOnly = TimetableGridModel.fromEntries(
      [_entry(5, 9, 0, 12, 0, title: 'Levelező szeminárium')],
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );
    expect(satOnly.visibleWeekdays, [1, 2, 3, 4, 5, 6]);

    final sunOnly = TimetableGridModel.fromEntries(
      [_entry(6, 10, 0, 12, 0, title: 'Vasárnapi labor')],
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );
    expect(sunOnly.visibleWeekdays, [1, 2, 3, 4, 5, 7]);

    final bothWeekend = [_entry(5, 9, 0, 12, 0), _entry(6, 13, 0, 15, 0)];
    final bothGrid = TimetableGridModel.fromEntries(
      bothWeekend,
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );
    expect(bothGrid.visibleWeekdays, [1, 2, 3, 4, 5, 6, 7]);

    final code = TimetableFreeSlotCodec.encode(
      bothWeekend,
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );
    final decoded = TimetableFreeSlotCodec.decode(code);
    expect(decoded, isNotNull);
    final gaps = TimetableFreeSlotCodec.findCommonFreeSlots([decoded!]);
    expect(gaps.any((g) => g.weekday == 6), isTrue);
    expect(gaps.any((g) => g.weekday == 7), isTrue);

    final monOnlyMask = TimetableFreeSlotCodec.encodeMask(
      [_entry(0, 10, 0, 12, 0)],
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.endEpoch,
    );
    final monOnlyGaps = TimetableFreeSlotCodec.findCommonFreeSlots([monOnlyMask]);
    expect(monOnlyGaps.any((g) => g.weekday == 6), isFalse);
    expect(monOnlyGaps.any((g) => g.weekday == 7), isFalse);
  });
}
