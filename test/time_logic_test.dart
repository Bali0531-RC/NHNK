import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/payments_timeline.dart';

void main() {
  test('summer time follows the year of the date, not the current one', () {
    for (final (date, summer) in [
      (DateTime(2026, 3, 28, 12), false),
      (DateTime(2026, 3, 30, 12), true),
      (DateTime(2027, 3, 29, 12), true),
      (DateTime(2027, 10, 30, 12), true),
      (DateTime(2027, 11, 1, 12), false),
    ]) {
      expect(Generic.isDaylightSavings(date), summer, reason: '$date');
    }
  });

  test('a fee without a deadline gets no deadline-day reminder', () {
    final now = DateTime(2026, 12, 23, 7);
    final item = TimelineItem.fromCashin(
        id: '1', ammount: 5000, dueDateMs: 0, comment: 'x', completed: false, cancelled: false, now: now)!;
    expect(item.hasDeadline, isFalse);
    expect(planReminders([item], now), isEmpty);
  });
}
