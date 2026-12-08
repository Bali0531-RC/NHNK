import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/study_week.dart';

void main() {
  group('firstStudyMonday', () {
    test('uses the study period start Monday', () {
      final periods = [
        StudyPeriod('Bejelentkezési időszak', DateTime(2026, 8, 24), DateTime(2026, 9, 4)),
        StudyPeriod('Végleges tárgyjelentkezés', DateTime(2026, 8, 31), DateTime(2026, 9, 18)),
        StudyPeriod('Szorgalmi időszak', DateTime(2026, 9, 7), DateTime(2026, 12, 12)),
      ];
      expect(StudyWeek.firstStudyMonday(periods, DateTime(2026, 12, 8)), DateTime(2026, 9, 7));
    });

    test('a study period starting on a weekend begins the week after', () {
      final periods = [StudyPeriod('Szorgalmi időszak', DateTime(2026, 9, 5), DateTime(2026, 12, 12))];
      expect(StudyWeek.firstStudyMonday(periods, DateTime(2026, 10, 1)), DateTime(2026, 9, 7));
    });

    test('English period names work too', () {
      final periods = [StudyPeriod('Study period', DateTime(2027, 2, 10), DateTime(2027, 5, 21))];
      expect(StudyWeek.firstStudyMonday(periods, DateTime(2027, 3, 1)), DateTime(2027, 2, 8));
    });

    test('the latest study period that has started wins', () {
      final periods = [
        StudyPeriod('Szorgalmi időszak', DateTime(2026, 2, 9), DateTime(2026, 5, 16)),
        StudyPeriod('Szorgalmi időszak', DateTime(2026, 9, 7), DateTime(2026, 12, 12)),
        StudyPeriod('Szorgalmi időszak', DateTime(2027, 2, 8), DateTime(2027, 5, 15)),
      ];
      expect(StudyWeek.firstStudyMonday(periods, DateTime(2026, 11, 1)), DateTime(2026, 9, 7));
    });

    test('an implausible study period falls back to registration periods', () {
      final periods = [
        StudyPeriod('Szorgalmi időszak', DateTime(2026, 9, 7), DateTime(2026, 9, 20)),
        StudyPeriod('Végleges tárgyjelentkezés', DateTime(2026, 8, 31), DateTime(2026, 9, 9)),
      ];
      expect(StudyWeek.firstStudyMonday(periods, DateTime(2026, 10, 1)), DateTime(2026, 9, 7));
    });

    test('registration period fallback is the week after it ends', () {
      final periods = [StudyPeriod('Bejelentkezési időszak', DateTime(2026, 8, 24), DateTime(2026, 9, 4))];
      expect(StudyWeek.firstStudyMonday(periods, DateTime(2026, 10, 1)), DateTime(2026, 9, 7));
    });

    test('nothing to go on gives null', () {
      expect(StudyWeek.firstStudyMonday(const [], DateTime(2026, 10, 1)), isNull);
    });
  });

  group('weekNumber', () {
    final first = DateTime(2026, 9, 7);

    test('every day of a week has the same number, weekend included', () {
      for (var d = 14; d <= 20; d++) {
        expect(StudyWeek.weekNumber(first, DateTime(2026, 9, d, 23, 30)), 2, reason: 'Sep $d');
      }
      expect(StudyWeek.weekNumber(first, DateTime(2026, 9, 21, 0, 5)), 3);
    });

    test('Monday after the autumn DST change is not shifted', () {
      // Europe/Budapest goes back an hour on 25 Oct 2026.
      expect(StudyWeek.weekNumber(first, DateTime(2026, 10, 26)), 8);
      expect(StudyWeek.weekNumber(first, DateTime(2026, 10, 25, 23)), 7);
    });

    test('Monday after the spring DST change is not shifted', () {
      final spring = DateTime(2027, 2, 8);
      // Clocks go forward on 28 Mar 2027.
      expect(StudyWeek.weekNumber(spring, DateTime(2027, 3, 29)), 8);
      expect(StudyWeek.weekNumber(spring, DateTime(2027, 3, 28, 22)), 7);
    });

    test('week 1 is the first Monday itself', () {
      expect(StudyWeek.weekNumber(first, first), 1);
    });

    test('weeks before the semester wrap into 1..52', () {
      expect(StudyWeek.weekNumber(first, DateTime(2026, 8, 31)), 52);
    });
  });
}
