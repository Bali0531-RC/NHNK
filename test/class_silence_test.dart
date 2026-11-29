import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/class_silence.dart';

CalendarEntry _makeEntry(
  DateTime start,
  DateTime end, {
  String title = 'Analízis I',
  bool isTask = false,
  bool isExam = false,
}) {
  return CalendarEntry.fromModern(
    startEpoch: start.millisecondsSinceEpoch,
    endEpoch: end.millisecondsSinceEpoch,
    location: 'QBF13',
    title: title,
    eventType: isTask ? 2 : (isExam ? 1 : 0),
    subjectCode: 'TEST101',
    teacher: 'Teszt Tanár',
  );
}

void main() {
  test('computeWindows merges overlapping and adjacent windows, excludes tasks and hidden classes', () {
    final base = DateTime(2026, 11, 30, 8, 0);
    final entries = [
      // Past class -> excluded
      _makeEntry(base.subtract(const Duration(hours: 2)), base.subtract(const Duration(minutes: 30))),
      // Task deadline -> excluded
      _makeEntry(base.add(const Duration(hours: 1)), base.add(const Duration(hours: 2)), isTask: true),
      // Hidden class -> excluded
      _makeEntry(base.add(const Duration(hours: 1)), base.add(const Duration(hours: 3)), title: 'Hidden Class'),
      // First class 10:00-11:30
      _makeEntry(DateTime(2026, 11, 30, 10, 0), DateTime(2026, 11, 30, 11, 30)),
      // Adjacent within 1 min: 11:31-12:30 -> merges into 10:00-12:30
      _makeEntry(DateTime(2026, 11, 30, 11, 31), DateTime(2026, 11, 30, 12, 30)),
      // Separate afternoon exam 14:00-15:00
      _makeEntry(DateTime(2026, 11, 30, 14, 0), DateTime(2026, 11, 30, 15, 0), isExam: true),
    ];

    final windows = ClassSilence.computeWindows(
      entries,
      now: base,
      isHidden: (e) => e.title == 'Hidden Class',
      effectiveEndMs: (e) => e.endEpoch,
    );

    expect(windows.length, 2);
    expect(windows[0].startEpoch, DateTime(2026, 11, 30, 10, 0).millisecondsSinceEpoch);
    expect(windows[0].endEpoch, DateTime(2026, 11, 30, 12, 30).millisecondsSinceEpoch);
    expect(windows[1].startEpoch, DateTime(2026, 11, 30, 14, 0).millisecondsSinceEpoch);
    expect(windows[1].endEpoch, DateTime(2026, 11, 30, 15, 0).millisecondsSinceEpoch);
  });

  test('computeWindows respects custom class end overrides', () {
    final now = DateTime(2026, 11, 30, 9, 0);
    final entry = _makeEntry(
      DateTime(2026, 11, 30, 10, 15),
      DateTime(2026, 11, 30, 12, 0),
    );
    final overrideEnd = DateTime(2026, 11, 30, 11, 45).millisecondsSinceEpoch;

    final windows = ClassSilence.computeWindows(
      [entry],
      now: now,
      isHidden: (_) => false,
      effectiveEndMs: (_) => overrideEnd,
    );

    expect(windows.length, 1);
    expect(windows.single.endEpoch, overrideEnd);
  });
}
