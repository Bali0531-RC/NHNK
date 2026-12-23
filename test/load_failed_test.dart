import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/home/home_lists.dart';

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();
    AppStrings.initialize();
  });

  String only(List<Object> widgets) => (widgets.single as EmptyListMessage).text;

  // A failed load must never read as "nothing there": "All paid" with fees due.
  test('a tab that failed to load says so instead of claiming it is empty', () {
    final now = DateTime(2026, 9, 1);
    final filter = MailFilter(matches: (_) => true);
    expect(only(buildPaymentsList([], now, failed: true).widgets), loadFailedText);
    expect(only(buildPeriodsList([], now, failed: true).widgets), loadFailedText);
    expect(only(buildMarkbookList([], {}, (_, __) {}, failed: true).widgets), loadFailedText);
    expect(only(buildMailList([], filter, now, (_, __) {}, failed: true)), loadFailedText);

    expect(only(buildPaymentsList([], now).widgets), isNot(loadFailedText));
    expect(only(buildPeriodsList([], now).widgets), isNot(loadFailedText));
    expect(only(buildMarkbookList([], {}, (_, __) {}).widgets), isNot(loadFailedText));
    expect(only(buildMailList([], filter, now, (_, __) {})), isNot(loadFailedText));
  });
}
