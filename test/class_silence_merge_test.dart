import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/class_silence.dart';

void main() {
  test('a back-to-back block keeps its start after the first class has ended', () {
    CalendarEntry lesson(int fromHour, int toHour) => CalendarEntry.fromModern(
        startEpoch: DateTime(2026, 12, 23, fromHour).millisecondsSinceEpoch,
        endEpoch: DateTime(2026, 12, 23, toHour).millisecondsSinceEpoch,
        location: 'x',
        title: 'x',
        eventType: 0,
        subjectCode: '-',
        teacher: '-',
        classInstanceId: '',
        taskId: '');
    final entries = [lesson(8, 10), lesson(10, 12)];

    final windows = ClassSilence.computeWindows(entries,
        now: DateTime(2026, 12, 23, 11), isHidden: (_) => false, effectiveEndMs: (e) => e.endEpoch);

    expect(windows.single.startEpoch, DateTime(2026, 12, 23, 8).millisecondsSinceEpoch);
  });
}
