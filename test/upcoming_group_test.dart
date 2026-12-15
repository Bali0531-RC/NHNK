import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/upcoming_page.dart';

void main() {
  test('upcoming items group by calendar week and month', () {
    final now = DateTime(2026, 12, 15, 10); // Tuesday
    expect(upcomingGroupFor(now, DateTime(2026, 12, 20, 9)), UpcomingGroup.thisWeek); // Sunday
    expect(upcomingGroupFor(now, DateTime(2026, 12, 21, 9)), UpcomingGroup.nextWeek); // Monday
    expect(upcomingGroupFor(now, DateTime(2026, 12, 29, 9)), UpcomingGroup.thisMonth);
    expect(upcomingGroupFor(now, DateTime(2027, 1, 8, 9)), UpcomingGroup.later);
  });
}
