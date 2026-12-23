import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/subject_match.dart';

void main() {
  // The shape GetSubjectsCourses answers with: one signed course, one not.
  final slots = SubjectSlots.signed([
    {
      'code': 'HNV_06',
      'isSigned': true,
      'classInstanceTimeTableList': [
        {'fromTime': '2026-09-07T11:00:00', 'toTime': '2026-09-07T12:00:00'},
      ],
    },
    {
      'code': 'HNV_02',
      'isSigned': false,
      'classInstanceTimeTableList': [
        {'fromTime': '2026-09-08T09:00:00', 'toTime': '2026-09-08T10:00:00'},
      ],
    },
  ]);

  api.CalendarEntry entry(String code, DateTime start, {int type = 0}) => api.CalendarEntry.fromModern(
        startEpoch: start.millisecondsSinceEpoch,
        endEpoch: start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        location: 'x',
        title: 'Az informatika logikai és algebrai alapjai',
        eventType: type,
        subjectCode: code,
        teacher: 'x',
        classInstanceId: '',
        taskId: '',
      );

  test('a signed course is found by code, weekday and start time', () {
    expect(SubjectSlots.holds(slots, entry('HNV_06', DateTime(2026, 11, 30, 11))), isTrue);
  });

  test('another day, hour, code or an unsigned course is not', () {
    expect(SubjectSlots.holds(slots, entry('HNV_06', DateTime(2026, 12, 1, 11))), isFalse);
    expect(SubjectSlots.holds(slots, entry('HNV_06', DateTime(2026, 11, 30, 12))), isFalse);
    expect(SubjectSlots.holds(slots, entry('HNV_01', DateTime(2026, 11, 30, 11))), isFalse);
    expect(SubjectSlots.holds(slots, entry('HNV_02', DateTime(2026, 12, 1, 9))), isFalse);
  });
}
