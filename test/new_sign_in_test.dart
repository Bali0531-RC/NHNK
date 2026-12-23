import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/exam_center.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/semester_planner.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Neptun's GUIDs change with every sign-in; what is saved must not depend on them.
void main() {
  List<ExamSubject> offered(String session, {required int taken}) => ExamCenterParser.subjects([
        {
          'subjectId': '$session-subject',
          'subjectCode': 'VEMIMAB144IN',
          'subjectName': 'X',
          'examList': [
            {
              'examId': '$session-exam',
              'fromDate': '2027-01-12T10:00:00',
              'toDate': '2027-01-12T12:00:00',
              'strength': taken,
              'maxStrength': 10,
              'courseCode': 'HNV_01',
            },
          ],
        },
      ]);

  test('a seat watch still fires after signing in again', () {
    final full = offered('first', taken: 10).single;
    final watch = ExamWatches.seatWatchFor('first-term', full, full.exams.single);
    final result = ExamWatches.evaluate(
        [watch], 'second-term', offered('second', taken: 9), DateTime(2026, 12, 23));
    expect(result.events, hasLength(1));
  });

  test('a new-date watch does not report the same date again after signing in', () {
    final before = offered('first', taken: 1).single;
    final watch = ExamWatches.newDateWatchFor('first-term', before);
    final result = ExamWatches.evaluate(
        [watch], 'second-term', offered('second', taken: 1), DateTime(2026, 12, 23));
    expect(result.events, isEmpty);
  });

  test('the background check asks for the term by its current id', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    AppStrings.initialize();
    final subject = offered('first', taken: 10).single;
    await ExamWatches.save([
      ExamWatches.seatWatchFor('first-term', subject, subject.exams.single, termName: '2026/27/1'),
    ]);
    final asked = <String>[];
    ExamCenterApi.getData = (path) async {
      asked.add(path);
      return path == 'Exam/GetTerms' ? [{'value': 'second-term', 'text': '2026/27/1'}] : [];
    };

    await ExamWatches.runBackgroundCheck(now: DateTime(2026, 12, 23), notify: (_, __) async {});

    expect(asked.where((p) => p.contains('termId=first-term')), isEmpty);
    expect(asked.where((p) => p.contains('termId=second-term')), isNotEmpty);
  });

  test('planner courses keep their id across sign-ins', () {
    List<PlannerCourse> courses(String guid) => PlannerCourse.keyedByCode(
        'VEMIMAB144IN', PlannerCourse.parseList([{'id': guid, 'code': 'HNV_06'}]));
    expect(courses('first').single.id, courses('second').single.id);
  });
}
