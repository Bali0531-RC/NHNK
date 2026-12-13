import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/home_widgets.dart';

void main() {
  final now = DateTime(2026, 12, 13, 10, 0);
  int ms(DateTime d) => d.millisecondsSinceEpoch;

  group('formatAverage', () {
    test('two decimals, null when there is nothing to show', () {
      expect(HomeWidgets.formatAverage(4.3456), '4.35');
      expect(HomeWidgets.formatAverage(5), '5.00');
      expect(HomeWidgets.formatAverage(double.nan), isNull);
      expect(HomeWidgets.formatAverage(0), isNull);
    });
  });

  group('countdownText', () {
    test('Hungarian', () {
      String t(DateTime d) => HomeWidgets.countdownText(d, now, hu: true);
      expect(t(DateTime(2026, 12, 16, 8)), '3 nap');
      expect(t(DateTime(2026, 12, 14, 8)), 'holnap');
      expect(t(DateTime(2026, 12, 13, 15, 30)), '5 óra');
      expect(t(DateTime(2026, 12, 13, 10, 25)), '25 perc');
      expect(t(DateTime(2026, 12, 13, 9)), 'most');
    });

    test('English', () {
      String t(DateTime d) => HomeWidgets.countdownText(d, now, hu: false);
      expect(t(DateTime(2026, 12, 16, 8)), '3 days');
      expect(t(DateTime(2026, 12, 14, 8)), 'tomorrow');
      expect(t(DateTime(2026, 12, 13, 15, 30)), '5 h');
      expect(t(DateTime(2026, 12, 13, 10, 25)), '25 min');
    });

    test('counts calendar days across a clock change', () {
      final before = DateTime(2026, 3, 28, 22);
      final after = DateTime(2026, 3, 30, 8);
      expect(HomeWidgets.countdownText(after, before, hu: false), '2 days');
    });
  });

  group('selectUpcoming', () {
    test('drops past items and duplicates, sorts and limits', () {
      final items = [
        WidgetUpcomingItem(ms(DateTime(2026, 12, 30)), 'G', '', 'exam'),
        WidgetUpcomingItem(ms(DateTime(2026, 12, 12)), 'past', '', 'exam'),
        WidgetUpcomingItem(ms(DateTime(2026, 12, 15)), 'A', '', 'exam'),
        WidgetUpcomingItem(ms(DateTime(2026, 12, 15)), 'A', '', 'task'),
        WidgetUpcomingItem(ms(DateTime(2026, 12, 16)), 'B', '', 'manual'),
        WidgetUpcomingItem(ms(DateTime(2026, 12, 17)), 'C', '', 'exam'),
        WidgetUpcomingItem(ms(DateTime(2026, 12, 18)), 'D', '', 'exam'),
        WidgetUpcomingItem(ms(DateTime(2026, 12, 19)), 'E', '', 'exam'),
      ];
      final out = HomeWidgets.selectUpcoming(items, now);
      expect(out.map((e) => e.title), ['A', 'B', 'C', 'D', 'E']);
      expect(HomeWidgets.selectUpcoming(items, now, limit: 3).length, 3);
    });
  });

  group('payloads', () {
    final envelope = {'account': 'abc', 'institution': 'x', 'writtenAt': 1};

    test('averages', () {
      final payload = HomeWidgets.averagesPayload(
        subjects: [
          (credit: 5, grade: 5, completed: true, ghostGrade: -1),
          (credit: 3, grade: 4, completed: true, ghostGrade: -1),
          (credit: 2, grade: 0, completed: false, ghostGrade: -1),
        ],
        cumulativeCredits: 92,
        now: now,
        language: 'en',
        envelope: envelope,
      );
      expect(payload['average'], '4.63');
      expect(payload['creditIndex'], '1.23');
      expect(payload['gradedCredits'], 8);
      expect(payload['cumulativeCredits'], 92);
      expect(payload['language'], 'en');
      expect(payload['account'], 'abc');
    });

    test('averages with no grades are empty, not NaN', () {
      final payload = HomeWidgets.averagesPayload(
        subjects: const [],
        cumulativeCredits: null,
        now: now,
        language: 'hu',
        envelope: envelope,
      );
      expect(payload['average'], isNull);
      expect(payload['creditIndex'], isNull);
      expect(payload['cumulativeCredits'], isNull);
    });

    test('upcoming carries the localized countdown', () {
      final payload = HomeWidgets.upcomingPayload(
        items: [
          WidgetUpcomingItem(ms(DateTime(2026, 12, 16, 8)), 'Analízis ZH', 'A1', 'manual'),
        ],
        now: now,
        language: 'hu',
        envelope: envelope,
      );
      final items = payload['items'] as List;
      expect(items.length, 1);
      expect(items.first['countdown'], '3 nap');
      expect(items.first['kind'], 'manual');
      expect(items.first['title'], 'Analízis ZH');
    });

    test('upcoming empty state is an empty list', () {
      final payload = HomeWidgets.upcomingPayload(
          items: const [], now: now, language: 'en', envelope: envelope);
      expect(payload['items'], isEmpty);
    });
  });
}
