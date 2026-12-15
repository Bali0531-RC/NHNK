import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/Pages/home/week_builder.dart';
import 'package:nhnk/TimetableElements/timetable_element_widget.dart';

void main() {
  // Monday 2026-12-14.
  api.CalendarEntry entry(int day, int startH, int endH, {int type = 0, String title = 'c', int startM = 0}) =>
      api.CalendarEntry.fromModern(
        startEpoch: DateTime(2026, 12, 13 + day, startH, startM).millisecondsSinceEpoch,
        endEpoch: DateTime(2026, 12, 13 + day, endH).millisecondsSinceEpoch,
        location: 'L',
        title: title,
        eventType: type,
        subjectCode: 'X',
        teacher: 'T',
      );

  WeekLayout build(List<api.CalendarEntry> entries, {DateTime? now, bool current = true, Set<String> hidden = const {}}) =>
      buildWeek(entries,
          now: now ?? DateTime(2026, 12, 14, 10, 30),
          isCurrentWeek: current,
          isHidden: (e) => hidden.contains(e.title),
          effectiveEndMs: (e) => e.endEpoch);

  List<int> positions(List<dynamic> day) => [for (final w in day) if (w is TimetableElementWidget) w.position];

  test('an exam and classes on the same day number separately (this used to crash)', () {
    final week = build([entry(1, 8, 9, type: 1, title: 'exam'), entry(1, 10, 11), entry(1, 11, 12)]);
    expect(positions(week.days[0]), [1, 1, 2]);
  });

  test('classes starting together share a number, whatever their position', () {
    final week = build([entry(1, 8, 9), entry(1, 10, 11, title: 'a'), entry(1, 10, 11, title: 'b'), entry(1, 12, 13)]);
    expect(positions(week.days[0]), [1, 2, 2, 3]);
  });

  test('numbering restarts each day and follows start time, not input order', () {
    final week = build([entry(2, 12, 13), entry(2, 8, 9), entry(1, 9, 10)]);
    expect(positions(week.days[0]), [1]);
    expect(positions(week.days[1]), [1, 2]);
    expect((week.days[1].first as TimetableElementWidget).entry.startEpoch, lessThan((week.days[1].last as TimetableElementWidget).entry.startEpoch));
  });

  test('a long gap gets a break marker, a short one does not', () {
    final week = build([entry(1, 8, 9), entry(1, 9, 10, startM: 10), entry(1, 12, 13)]);
    expect(week.days[0].whereType<BreakMarker>().map((b) => b.minutes), [120]);
  });

  test('hidden classes are left out, exams never are', () {
    final week = build([entry(1, 8, 9, title: 'gym'), entry(1, 10, 11, title: 'gym', type: 1)], hidden: {'gym'});
    expect(week.days[0].whereType<TimetableElementWidget>().single.entry.isExam, isTrue);
  });

  test('today and the running class only count in the current week', () {
    final entries = [entry(1, 10, 11), entry(2, 10, 11)];
    final week = build(entries);
    expect(week.today, hasLength(1));
    expect((week.days[0].single as TimetableElementWidget).isCurrent, isTrue);
    final other = build(entries, current: false);
    expect(other.today, isEmpty);
    expect((other.days[0].single as TimetableElementWidget).isCurrent, isFalse);
  });

  test('break labels', () {
    expect(BreakMarker.label(45, hu: true), '45 perc szünet');
    expect(BreakMarker.label(60, hu: true), '1 óra szünet');
    expect(BreakMarker.label(80, hu: false), '1h 20m break');
  });
}
