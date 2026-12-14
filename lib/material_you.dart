import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'colors.dart';

/// The "Material You" built-in theme: colours taken from the wallpaper on Android 12+.
///
/// The OS hands over a core palette, which is turned into a light and a dark
/// [ColorScheme] once and kept. The [AppPalette] is then rebuilt from whichever of the
/// two matches the system brightness. Elsewhere (web, desktop, Android 11 and older)
/// nothing is loaded and the theme is simply not offered.
class MaterialYou {
  static const String paletteName = 'Material You';

  static ColorScheme? _light;
  static ColorScheme? _dark;

  static bool get isAvailable => _light != null && _dark != null;

  /// Asks the OS for its dynamic colours. Returns true when they changed since the
  /// last call, so a resume after a wallpaper change knows it has to rebuild.
  static Future<bool> load() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    ColorScheme? light;
    ColorScheme? dark;
    try {
      final core = await DynamicColorPlugin.getCorePalette();
      if (core != null) {
        light = core.toColorScheme(brightness: Brightness.light);
        dark = core.toColorScheme(brightness: Brightness.dark);
      }
    } catch (_) {
      // No plugin or an OEM build that throws: behave as if there were no dynamic colour.
    }
    final changed = light != _light || dark != _dark;
    _light = light;
    _dark = dark;
    return changed;
  }

  @visibleForTesting
  static void debugSetSchemes(ColorScheme? light, ColorScheme? dark) {
    _light = light;
    _dark = dark;
  }

  static bool get systemIsDark =>
      PlatformDispatcher.instance.platformBrightness == Brightness.dark;

  /// The palette for the current system brightness, or null when unavailable.
  static AppPalette? currentPalette() {
    if (!isAvailable) return null;
    return paletteFromScheme(systemIsDark ? _dark! : _light!);
  }

  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  /// Moves [fg] towards black or white (whichever is further from [bg]) until it
  /// reaches [minRatio] against [bg]. When [alpha] is below 1 the check is done on the
  /// colour as it lands when drawn at that alpha, which is how dimmed text is painted.
  static Color ensureContrast(Color fg, Color bg, {double minRatio = 4.5, double alpha = 1.0}) {
    final target = bg.computeLuminance() > 0.18 ? Colors.black : Colors.white;
    double ratio(Color c) => contrastRatio(Color.alphaBlend(c.withValues(alpha: alpha), bg), bg);
    if (ratio(fg) >= minRatio) return fg;
    var lo = 0.0, hi = 1.0;
    // Binary search for the smallest shift that is enough, so the hue survives.
    for (var i = 0; i < 16; i++) {
      final mid = (lo + hi) / 2;
      if (ratio(Color.lerp(fg, target, mid)!) >= minRatio) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return Color.lerp(fg, target, hi)!.withValues(alpha: 1.0);
  }

  /// Builds the app palette from a dynamic [ColorScheme].
  ///
  /// Surfaces and accents come from the scheme; the grade, error and "current class"
  /// colours keep their meaning (red is still a fail) and are only harmonised towards
  /// the wallpaper's primary. Everything that is drawn as text on the background is
  /// then pushed to at least 4.5:1.
  static AppPalette paletteFromScheme(ColorScheme s) {
    final dark = s.brightness == Brightness.dark;
    final bg = s.surface;
    // The same floors AppColors.mutedText() clamps to, so dimmed text stays legible.
    final mutedFloor = dark ? 0.5 : 0.6;
    final text = ensureContrast(s.onSurface, bg, alpha: mutedFloor);

    Color semantic(Color c) => ensureContrast(c.harmonizeWith(s.primary), bg);

    return AppPalette(
      paletteName,
      basedOnDark: dark,
      primary: s.primary,
      onPrimary: ensureContrast(s.onPrimary, s.primary),
      onPrimaryContainer: ensureContrast(s.primary, bg),
      secondary: ensureContrast(s.secondary, bg),
      onSecondary: ensureContrast(s.onSurfaceVariant, bg),
      onSecondaryContainer: ensureContrast(s.tertiary, bg),
      grade1: semantic(dark ? const Color(0xFFFF5252) : const Color(0xFFBD2E2E)),
      grade2: semantic(dark ? const Color(0xFFEF9A9A) : const Color(0xFF955151)),
      grade3: semantic(dark ? const Color(0xFFFFF59D) : const Color(0xFF6B6639)),
      grade4: semantic(dark ? const Color(0xFFC5E1A5) : const Color(0xFF596A46)),
      grade5: semantic(dark ? const Color(0xFFA5D6A7) : const Color(0xFF4C6C4D)),
      navbarStatusBarColor: s.surfaceContainerLow,
      navbarNavibarColor: s.surfaceContainer,
      rootBackground: bg,
      textColor: text,
      buttonEnabled: s.secondaryContainer,
      buttonDisabled: s.surfaceContainerHighest,
      errorRed: semantic(dark ? const Color(0xFFFFB0B0) : const Color(0xFFCD0000)),
      currentClassGreen: semantic(dark ? const Color(0xFF8BD481) : const Color(0xFF357226)),
    );
  }
}
