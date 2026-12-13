import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/language.dart';

void main() {
  test('app languages map onto Flutter material locales, unknown ones fall back to English', () {
    expect(AppStrings.resolveMaterialLocale('hu'), const Locale('hu'));
    expect(AppStrings.resolveMaterialLocale('EN'), const Locale('en'));
    expect(AppStrings.resolveMaterialLocale('de'), const Locale('de'));
    expect(AppStrings.resolveMaterialLocale('tlh'), const Locale('en'));
  });

  testWidgets('system dialogs are translated when the app runs in Hungarian', (tester) async {
    late MaterialLocalizations labels;
    await tester.pumpWidget(MaterialApp(
      locale: AppStrings.resolveMaterialLocale('hu'),
      supportedLocales: kMaterialSupportedLanguages.map(Locale.new),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Builder(builder: (context) {
        labels = MaterialLocalizations.of(context);
        return const SizedBox();
      }),
    ));
    await tester.pumpAndSettle();
    expect(labels.cancelButtonLabel, isNot('Cancel'));
    expect(labels.timePickerDialHelpText.toLowerCase(), contains('idő'));
  });
}
