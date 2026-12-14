import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/material_you.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color a, Color b) => MaterialYou.contrastRatio(a, b);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Wallpapers that stress the mapping: saturated, pale, dark and near-grey seeds.
  const seeds = <Color>[
    Color(0xFF6750A4),
    Color(0xFFFFEB3B),
    Color(0xFFE53935),
    Color(0xFF00BFA5),
    Color(0xFF1B1B1B),
    Color(0xFF9E9E9E),
  ];

  for (final seed in seeds) {
    for (final brightness in Brightness.values) {
      test('palette from ${seed.toARGB32().toRadixString(16)} / ${brightness.name} stays readable', () {
        final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
        final p = MaterialYou.paletteFromScheme(scheme);
        final bg = p.rootBackground;

        expect(p.paletteName, MaterialYou.paletteName);
        expect(p.basedOnDark, brightness == Brightness.dark);
        expect(bg, scheme.surface);

        final asText = <String, Color>{
          'textColor': p.textColor,
          'onPrimaryContainer': p.onPrimaryContainer,
          'secondary': p.secondary,
          'onSecondary': p.onSecondary,
          'onSecondaryContainer': p.onSecondaryContainer,
          'grade1': p.grade1,
          'grade2': p.grade2,
          'grade3': p.grade3,
          'grade4': p.grade4,
          'grade5': p.grade5,
          'errorRed': p.errorRed,
          'currentClassGreen': p.currentClassGreen,
        };
        asText.forEach((name, c) {
          expect(_contrast(c, bg), greaterThanOrEqualTo(4.5), reason: '$name on background');
        });
        expect(_contrast(p.onPrimary, p.primary), greaterThanOrEqualTo(4.5), reason: 'label on primary');

        // Dimmed text is clamped to these alphas by AppColors.mutedText().
        final floor = p.basedOnDark ? 0.5 : 0.6;
        final muted = Color.alphaBlend(p.textColor.withValues(alpha: floor), bg);
        expect(_contrast(muted, bg), greaterThanOrEqualTo(4.5), reason: 'muted text at the floor alpha');

        // Grades keep their meaning: a fail is still red-ish, a 5 still green-ish.
        final fail = HSLColor.fromColor(p.grade1).hue;
        expect(fail < 40 || fail > 320, isTrue, reason: 'grade1 hue $fail should stay red');
        final top = HSLColor.fromColor(p.grade5).hue;
        expect(top > 70 && top < 170, isTrue, reason: 'grade5 hue $top should stay green');
      });
    }
  }

  test('ensureContrast leaves good colours alone and fixes bad ones', () {
    expect(MaterialYou.ensureContrast(Colors.black, Colors.white), Colors.black);
    final fixed = MaterialYou.ensureContrast(const Color(0xFFDDDDDD), Colors.white);
    expect(_contrast(fixed, Colors.white), greaterThanOrEqualTo(4.5));
  });

  group('availability', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });
    tearDown(() {
      MaterialYou.debugSetSchemes(null, null);
      AppColors.syncMaterialYou();
    });

    test('offered only with dynamic colour, appended after the built-ins', () {
      AppColors.initialize();
      MaterialYou.debugSetSchemes(null, null);
      AppColors.syncMaterialYou();
      expect(AppColors.getAllThemes().map((p) => p.paletteName), isNot(contains(MaterialYou.paletteName)));

      MaterialYou.debugSetSchemes(
        ColorScheme.fromSeed(seedColor: const Color(0xFF00BFA5)),
        ColorScheme.fromSeed(seedColor: const Color(0xFF00BFA5), brightness: Brightness.dark),
      );
      AppColors.syncMaterialYou();
      final names = AppColors.getAllThemes().map((p) => p.paletteName).toList();
      expect(names.take(3), ['Light', 'Dark', 'OLED'], reason: 'indices 0-2 are used elsewhere');
      expect(names.where((n) => n == MaterialYou.paletteName).length, 1);
      expect(names.indexOf(MaterialYou.paletteName), names.indexOf('Rose Quartz') + 1);

      // Syncing again (brightness change, resume) replaces rather than duplicates.
      AppColors.syncMaterialYou();
      expect(AppColors.getAllThemes().where((p) => p.paletteName == MaterialYou.paletteName).length, 1);
    });

    test('a saved Material You preference falls back when unavailable', () {
      MaterialYou.debugSetSchemes(null, null);
      expect(AppColors.fallbackForUnavailable(MaterialYou.paletteName, true), 'Dark');
      expect(AppColors.fallbackForUnavailable(MaterialYou.paletteName, false), 'Light');
      expect(AppColors.fallbackForUnavailable('OLED', true), isNull);

      MaterialYou.debugSetSchemes(ColorScheme.fromSeed(seedColor: Colors.blue),
          ColorScheme.fromSeed(seedColor: Colors.blue, brightness: Brightness.dark));
      expect(AppColors.fallbackForUnavailable(MaterialYou.paletteName, true), isNull);
    });

    test('Material You does not count as following the system theme', () {
      expect(AppColors.followsSystemBrightness(MaterialYou.paletteName), isFalse);
    });
  });
}
