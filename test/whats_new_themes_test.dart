import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/whats_new_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/main.dart';
import 'package:nhnk/whats_new.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

Color _over(Color fg, Color bg) => Color.alphaBlend(fg, bg);

final _entry = WhatsNewEntry(
  version: '2.2.0',
  headline: const LocalizedText({'en': 'Headline'}),
  slides: const [
    WhatsNewSlide(title: LocalizedText({'en': 'Slide title'}), body: LocalizedText({'en': 'Slide body'}), icon: 'bell'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'UserSelectedLanguage': 1});
  });

  const names = ['Light', 'Dark', 'OLED', 'Midnight Serif', 'Terminal Mono', 'Warm Paper', 'Rose Quartz'];

  for (final name in names) {
    testWidgets('follows the $name palette: colours, font and contrast', (tester) async {
      AppColors.initialize();
      AppStrings.initialize();

      final notifier = ThemeNotifier(ThemeNotifier.themeForCurrentPalette());
      await tester.pumpWidget(ChangeNotifierProvider.value(value: notifier, child: const SizedBox()));
      // Switched outside of build, the way the settings screen does it.
      AppColors.setUserThemeByName(name, tester.element(find.byType(SizedBox)));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeNotifier.themeForCurrentPalette(),
        home: WhatsNewPage(entry: _entry, replay: false),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final palette = AppColors.getTheme();
      expect(palette.paletteName, name);

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.backgroundColor, palette.rootBackground);

      RichText rich(String text) =>
          tester.widget<RichText>(find.descendant(of: find.text(text), matching: find.byType(RichText)));

      final title = rich('Slide title').text.style!;
      expect(title.color, palette.textColor);
      if (palette.fontFamily != null) {
        expect(title.fontFamily, palette.fontFamily, reason: '$name font should reach the popup text');
      }

      final bg = palette.rootBackground;
      expect(_contrast(palette.textColor, bg), greaterThanOrEqualTo(4.5), reason: 'title on background');
      expect(_contrast(_over(AppColors.mutedText(0.8), bg), bg), greaterThanOrEqualTo(4.5), reason: 'body on background');
      expect(_contrast(_over(AppColors.mutedText(0.75), bg), bg), greaterThanOrEqualTo(4.5), reason: 'skip button on background');
      final label = readableOn(palette.primary, palette.onPrimary);
      expect(_contrast(label, palette.primary), greaterThanOrEqualTo(4.5), reason: 'button label on button');
      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.style!.foregroundColor!.resolve({}), label, reason: 'the button actually uses it');
    });
  }
}
