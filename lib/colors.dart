import 'dart:async';
import 'dart:convert' as conv;
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/storage.dart';
import 'package:provider/provider.dart';
import 'Pages/startup_page.dart';
import 'main.dart';
import 'material_you.dart';

/// One radius scale, because the UI had grown fifteen different corner values and
/// cards sitting next to each other did not match.
class AppRadius{
  static const double small = 8;
  static const double medium = 12;
  static const double large = 20;
  static const double xlarge = 30;
  static const double pill = 90;
}

class AppColors{
  static bool _hasInit = false;
  static List<AppPalette> _appColors = [];
  static List<AppPalette> _downloadedAppColors = [];
  static int _themeBatchSelectedIdx = 0;

  static List<VoidCallback> _onThemeChangeCallbacks = [];
  static void clearThemeChangeCallbacks(){_onThemeChangeCallbacks.clear();}
  static void subThemeChangeCallback(VoidCallback callback){_onThemeChangeCallbacks.add(callback);}

  static bool _isDark = false;

  static bool isDarktheme(){
    if(_themeBatchSelectedIdx == -1){
      return _isDark;
    }
    return getAllThemes()[_themeBatchSelectedIdx].basedOnDark;
  }

  /// Light and Dark track the system brightness. Anything else was chosen on
  /// purpose, so a day/night flip must not quietly replace it.
  static bool followsSystemBrightness(String? themeName) =>
      themeName == null || themeName == 'Dark' || themeName == 'Light';

  /// Dimmed body text, clamped to stay legible.
  ///
  /// Measured against each theme background, white text stops meeting WCAG AA below
  /// alpha 0.5 and black text below 0.6, so anything fainter is raised to the floor.
  static Color mutedText(double alpha){
    final theme = getTheme();
    final floor = theme.basedOnDark ? 0.5 : 0.6;
    return theme.textColor.withValues(alpha: alpha < floor ? floor : alpha);
  }

  static void initialize() {
    if (_hasInit) {
      return;
    }
    _appColors.add(AppPalette('Light',
        primary: Color.fromRGBO(0x6C, 0x8F, 0x96, 1.0),
        onPrimary: Color.fromRGBO(0x00, 0x00, 0x00, 1.0),
        // Contrast measured against rootBackground. secondary was 1.43:1 as link and
        // label text, which is barely visible; these all sit at 4.5:1 or better now.
        onPrimaryContainer: Color.fromRGBO(0x44, 0x6B, 0x74, 1.0),
        secondary: Color.fromRGBO(0x46, 0x6B, 0x71, 1.0),
        onSecondary: Color.fromRGBO(0x1B, 0x1B, 0x1B, 1.0),
        onSecondaryContainer: Color.fromRGBO(0x6C, 0x8F, 0x96, 1.0),
        grade1: Color.fromRGBO(0xBD, 0x2E, 0x2E, 1.0),
        grade2: Color.fromRGBO(0x95, 0x51, 0x51, 1.0),
        grade3: Color.fromRGBO(0x6B, 0x66, 0x39, 1.0),
        grade4: Color.fromRGBO(0x59, 0x6A, 0x46, 1.0),
        grade5: Color.fromRGBO(0x4C, 0x6C, 0x4D, 1.0),
        navbarStatusBarColor: Color.fromRGBO(0xF0, 0xF0, 0xF0, 1.0),
        navbarNavibarColor: Color.fromRGBO(0xE0, 0xE0, 0xE0, 1.0),
        rootBackground: Color.fromRGBO(0xE2, 0xE2, 0xE2, 1.0),
        textColor: Color.fromRGBO(0x00, 0x00, 0x00, 1.0),
        buttonEnabled: Color.fromRGBO(0xA7, 0xC4, 0xC8, 1.0),
        buttonDisabled: Color.fromRGBO(0xD3, 0xDD, 0xDD, 1.0),
        errorRed: Color.fromRGBO(0xCD, 0x00, 0x00, 1.0),
        currentClassGreen: Color.fromRGBO(0x35, 0x72, 0x26, 1.0),
        basedOnDark: false
    ));

    _appColors.add(AppPalette('Dark',
        primary: Color.fromRGBO(0x6C, 0x8F, 0x96, 1.0),
        onPrimary: Color.fromRGBO(0xFF, 0xFF, 0xFF, 1.0),
        onPrimaryContainer: Color.fromRGBO(0x8A, 0xB6, 0xBF, 1.0),
        // Was 2.71:1 against rootBackground, and it is used for link and label text.
        secondary: Color.fromRGBO(0x6C, 0x8E, 0x95, 1.0),
        onSecondary: Color.fromRGBO(0xB6, 0xB6, 0xB6, 1.0),
        onSecondaryContainer: Color.fromRGBO(0x6C, 0x8F, 0x96, 1.0),
        grade1: Color.fromRGBO(0xFF, 0x52, 0x52, 1.0),
        grade2: Color.fromRGBO(0xEF, 0x9A, 0x9A, 1.0),
        grade3: Color.fromRGBO(0xFF, 0xF5, 0x9D, 1.0),
        grade4: Color.fromRGBO(0xC5, 0xE1, 0xA5, 1.0),
        grade5: Color.fromRGBO(0xA5, 0xD6, 0xA7, 1.0),
        navbarStatusBarColor: Color.fromRGBO(0x0C, 0x0C, 0x0C, 1.0),
        navbarNavibarColor: Color.fromRGBO(0x1A, 0x1A, 0x1A, 1.0),
        rootBackground: Color.fromRGBO(0x22, 0x22, 0x22, 1.0),
        textColor: Color.fromRGBO(0xFF, 0xFF, 0xFF, 1.0),
        buttonEnabled: Color.fromRGBO(0x31, 0x42, 0x42, 1.0),
        buttonDisabled: Color.fromRGBO(0x22, 0x2B, 0x2B, 1.0),
        errorRed: Color.fromRGBO(0xFF, 0xB0, 0xB0, 1.0),
        currentClassGreen: Color.fromRGBO(0x8B, 0xD4, 0x81, 1.0),
        basedOnDark: true
    ));

    // True black so OLED panels can switch the pixels off. The accents are lifted
    // from the Dark palette, which was tuned against #222222 and loses contrast here.
    _appColors.add(AppPalette('OLED',
        primary: Color.fromRGBO(0x7E, 0xA6, 0xAE, 1.0),
        onPrimary: Color.fromRGBO(0xFF, 0xFF, 0xFF, 1.0),
        onPrimaryContainer: Color.fromRGBO(0x9C, 0xC7, 0xD0, 1.0),
        secondary: Color.fromRGBO(0x8C, 0xB4, 0xBC, 1.0),
        onSecondary: Color.fromRGBO(0xC8, 0xC8, 0xC8, 1.0),
        onSecondaryContainer: Color.fromRGBO(0x8C, 0xB4, 0xBC, 1.0),
        grade1: Color.fromRGBO(0xFF, 0x6B, 0x6B, 1.0),
        grade2: Color.fromRGBO(0xEF, 0x9A, 0x9A, 1.0),
        grade3: Color.fromRGBO(0xFF, 0xF5, 0x9D, 1.0),
        grade4: Color.fromRGBO(0xC5, 0xE1, 0xA5, 1.0),
        grade5: Color.fromRGBO(0xA5, 0xD6, 0xA7, 1.0),
        navbarStatusBarColor: Color.fromRGBO(0x00, 0x00, 0x00, 1.0),
        navbarNavibarColor: Color.fromRGBO(0x00, 0x00, 0x00, 1.0),
        rootBackground: Color.fromRGBO(0x00, 0x00, 0x00, 1.0),
        textColor: Color.fromRGBO(0xFF, 0xFF, 0xFF, 1.0),
        buttonEnabled: Color.fromRGBO(0x2A, 0x3A, 0x3A, 1.0),
        buttonDisabled: Color.fromRGBO(0x16, 0x1C, 0x1C, 1.0),
        errorRed: Color.fromRGBO(0xFF, 0xB0, 0xB0, 1.0),
        currentClassGreen: Color.fromRGBO(0x8B, 0xD4, 0x81, 1.0),
        basedOnDark: true
    ));

    // Built-in custom styles pairing curated color palettes with distinct fonts.
    _appColors.add(AppPalette('Midnight Serif',
        primary: Color.fromRGBO(0x7B, 0x8C, 0xDE, 1.0),
        onPrimary: Color.fromRGBO(0x0D, 0x11, 0x1E, 1.0),
        onPrimaryContainer: Color.fromRGBO(0xB4, 0xC0, 0xF5, 1.0),
        secondary: Color.fromRGBO(0x98, 0xA6, 0xEC, 1.0),
        onSecondary: Color.fromRGBO(0x0D, 0x11, 0x1E, 1.0),
        onSecondaryContainer: Color.fromRGBO(0x98, 0xA6, 0xEC, 1.0),
        grade1: Color.fromRGBO(0xFF, 0x6B, 0x81, 1.0),
        grade2: Color.fromRGBO(0xF5, 0x9E, 0xAB, 1.0),
        grade3: Color.fromRGBO(0xFF, 0xE0, 0x82, 1.0),
        grade4: Color.fromRGBO(0xB9, 0xE3, 0xC6, 1.0),
        grade5: Color.fromRGBO(0x7E, 0xE0, 0xA8, 1.0),
        navbarStatusBarColor: Color.fromRGBO(0x0A, 0x0E, 0x1A, 1.0),
        navbarNavibarColor: Color.fromRGBO(0x0F, 0x14, 0x24, 1.0),
        rootBackground: Color.fromRGBO(0x11, 0x16, 0x25, 1.0),
        textColor: Color.fromRGBO(0xF2, 0xF4, 0xF8, 1.0),
        buttonEnabled: Color.fromRGBO(0x25, 0x2F, 0x4D, 1.0),
        buttonDisabled: Color.fromRGBO(0x18, 0x1F, 0x33, 1.0),
        errorRed: Color.fromRGBO(0xFF, 0x8A, 0x9A, 1.0),
        currentClassGreen: Color.fromRGBO(0x7E, 0xE0, 0xA8, 1.0),
        basedOnDark: true,
        fontFamily: 'serif',
        fontFamilyFallback: const ['Georgia', 'Noto Serif', 'Times New Roman'],
    ));

    _appColors.add(AppPalette('Terminal Mono',
        primary: Color.fromRGBO(0x34, 0xD3, 0x99, 1.0),
        onPrimary: Color.fromRGBO(0x06, 0x1A, 0x12, 1.0),
        onPrimaryContainer: Color.fromRGBO(0x6E, 0xE7, 0xB7, 1.0),
        secondary: Color.fromRGBO(0x5C, 0xE1, 0xA8, 1.0),
        onSecondary: Color.fromRGBO(0x06, 0x1A, 0x12, 1.0),
        onSecondaryContainer: Color.fromRGBO(0x5C, 0xE1, 0xA8, 1.0),
        grade1: Color.fromRGBO(0xFF, 0x6E, 0x6E, 1.0),
        grade2: Color.fromRGBO(0xF6, 0xA5, 0x99, 1.0),
        grade3: Color.fromRGBO(0xFF, 0xE5, 0x7F, 1.0),
        grade4: Color.fromRGBO(0xA7, 0xF3, 0xD0, 1.0),
        grade5: Color.fromRGBO(0x69, 0xF0, 0xAE, 1.0),
        navbarStatusBarColor: Color.fromRGBO(0x08, 0x0C, 0x0A, 1.0),
        navbarNavibarColor: Color.fromRGBO(0x0C, 0x12, 0x10, 1.0),
        rootBackground: Color.fromRGBO(0x0E, 0x14, 0x12, 1.0),
        textColor: Color.fromRGBO(0xE6, 0xF4, 0xEC, 1.0),
        buttonEnabled: Color.fromRGBO(0x1B, 0x33, 0x2B, 1.0),
        buttonDisabled: Color.fromRGBO(0x12, 0x21, 0x1C, 1.0),
        errorRed: Color.fromRGBO(0xFF, 0x8A, 0x80, 1.0),
        currentClassGreen: Color.fromRGBO(0x69, 0xF0, 0xAE, 1.0),
        basedOnDark: true,
        fontFamily: 'monospace',
        fontFamilyFallback: const ['Roboto Mono', 'DejaVu Sans Mono', 'Courier New'],
    ));

    _appColors.add(AppPalette('Warm Paper',
        primary: Color.fromRGBO(0x8C, 0x4A, 0x2F, 1.0),
        onPrimary: Color.fromRGBO(0xFF, 0xFF, 0xFF, 1.0),
        onPrimaryContainer: Color.fromRGBO(0x7A, 0x3B, 0x22, 1.0),
        secondary: Color.fromRGBO(0x7A, 0x3B, 0x22, 1.0),
        onSecondary: Color.fromRGBO(0xFF, 0xFF, 0xFF, 1.0),
        onSecondaryContainer: Color.fromRGBO(0x7A, 0x3B, 0x22, 1.0),
        grade1: Color.fromRGBO(0xB7, 0x1C, 0x1C, 1.0),
        grade2: Color.fromRGBO(0x9C, 0x42, 0x36, 1.0),
        grade3: Color.fromRGBO(0x6D, 0x58, 0x17, 1.0),
        grade4: Color.fromRGBO(0x47, 0x66, 0x34, 1.0),
        grade5: Color.fromRGBO(0x2E, 0x6B, 0x30, 1.0),
        navbarStatusBarColor: Color.fromRGBO(0xEC, 0xE5, 0xD8, 1.0),
        navbarNavibarColor: Color.fromRGBO(0xE8, 0xDF, 0xD1, 1.0),
        rootBackground: Color.fromRGBO(0xF4, 0xEF, 0xE6, 1.0),
        textColor: Color.fromRGBO(0x22, 0x1B, 0x15, 1.0),
        buttonEnabled: Color.fromRGBO(0xDF, 0xD1, 0xBE, 1.0),
        buttonDisabled: Color.fromRGBO(0xEB, 0xE3, 0xD5, 1.0),
        errorRed: Color.fromRGBO(0xB7, 0x1C, 0x1C, 1.0),
        currentClassGreen: Color.fromRGBO(0x2E, 0x6B, 0x30, 1.0),
        basedOnDark: false,
        fontFamily: 'serif',
        fontFamilyFallback: const ['Georgia', 'Noto Serif', 'Times New Roman'],
    ));

    _appColors.add(AppPalette('Rose Quartz',
        primary: Color.fromRGBO(0xE0, 0x8B, 0xB0, 1.0),
        onPrimary: Color.fromRGBO(0x21, 0x0F, 0x18, 1.0),
        onPrimaryContainer: Color.fromRGBO(0xF3, 0xB3, 0xCE, 1.0),
        secondary: Color.fromRGBO(0xEA, 0x9E, 0xC0, 1.0),
        onSecondary: Color.fromRGBO(0x21, 0x0F, 0x18, 1.0),
        onSecondaryContainer: Color.fromRGBO(0xEA, 0x9E, 0xC0, 1.0),
        grade1: Color.fromRGBO(0xFF, 0x7A, 0x85, 1.0),
        grade2: Color.fromRGBO(0xF4, 0xA3, 0xB0, 1.0),
        grade3: Color.fromRGBO(0xFF, 0xE2, 0x9A, 1.0),
        grade4: Color.fromRGBO(0xB8, 0xE6, 0xB8, 1.0),
        grade5: Color.fromRGBO(0x8C, 0xE0, 0xA5, 1.0),
        navbarStatusBarColor: Color.fromRGBO(0x14, 0x0E, 0x13, 1.0),
        navbarNavibarColor: Color.fromRGBO(0x18, 0x11, 0x17, 1.0),
        rootBackground: Color.fromRGBO(0x1C, 0x15, 0x1B, 1.0),
        textColor: Color.fromRGBO(0xF8, 0xEE, 0xF4, 1.0),
        buttonEnabled: Color.fromRGBO(0x3A, 0x26, 0x36, 1.0),
        buttonDisabled: Color.fromRGBO(0x28, 0x1B, 0x25, 1.0),
        errorRed: Color.fromRGBO(0xFF, 0x94, 0x94, 1.0),
        currentClassGreen: Color.fromRGBO(0x8C, 0xE0, 0xA5, 1.0),
        basedOnDark: true,
        fontFamily: 'sans-serif-light',
        fontFamilyFallback: const ['Roboto', 'Helvetica Neue', 'sans-serif'],
    ));

    // Appended last among the built-ins, and only where the OS has dynamic colour.
    syncMaterialYou();

    final preferred = DataCache.getPreferredAppTheme()!;
    final systemIsDark = PlatformDispatcher.instance.platformBrightness == Brightness.dark;
    final target = fallbackForUnavailable(preferred, systemIsDark) ?? preferred;
    for(var item in getAllThemes()){
      if(item.paletteName == target){
        _themeBatchSelectedIdx = getAllThemes().indexOf(item);
        break;
      }
    }
    _hasInit = true;
  }

  /// Puts the Material You palette at the end of the built-ins for the current
  /// system brightness, replacing an older copy, or takes it out when the device has
  /// no dynamic colour (any more). The indices of Light, Dark and OLED never move.
  static void syncMaterialYou(){
    _appColors.removeWhere((p) => p.paletteName == MaterialYou.paletteName);
    final palette = MaterialYou.currentPalette();
    if(palette != null){
      _appColors.add(palette);
    }
    _cachedPalette = null;
  }

  /// The theme to switch to when [preferred] names a theme this device cannot show.
  /// Only Material You can disappear like that (restored backup, OS downgrade, web).
  static String? fallbackForUnavailable(String? preferred, bool systemIsDark){
    if(preferred == MaterialYou.paletteName && !MaterialYou.isAvailable){
      return systemIsDark ? 'Dark' : 'Light';
    }
    return null;
  }

  static AppPalette? _cachedPalette;
  static AppPalette getTheme(){
    if(_themeBatchSelectedIdx == -1){
      if(_isDark){
        return _appColors[1];
      }
      else{
        return _appColors[0];
      }
    }
    if(_cachedPalette == null){
      _cachedPalette = getAllThemes()[_themeBatchSelectedIdx];
    }
    return _cachedPalette!;
  }

  static void setCurrentSystemTheme(bool isDark) {
    // Notifies even when unchanged: at a cold start in the light theme the first
    // call is the only signal that repaints the home page in the loaded palette
    // (skipping it left the body dark). The callbacks only re-render now; they
    // no longer refetch, which is what made this costly.
    _isDark = isDark;
    for(var item in _onThemeChangeCallbacks){
      Future.delayed(Duration.zero,(){
        item();
      });
    }
  }

  static bool hasThemeDownloaded(String name){
    for(var item in getAllThemes()){
      if(item.paletteName == name){
        return true;
      }
    }
    return false;
  }

  static void setUserTheme(BuildContext context){
    _cachedPalette = null;
    refreshThemeIndexing();
    Provider.of<ThemeNotifier>(context, listen: false).createNewThemeData();
  }

  static void setUserThemeByName(String name, BuildContext context){
    _cachedPalette = null;
    refreshThemeIndexingWithPrefered(name);
    Provider.of<ThemeNotifier>(context, listen: false).createNewThemeData();
  }

  static List<AppPalette> getAllThemes(){
    final List<AppPalette> list = [];
    list.addAll(_appColors);
    list.addAll(_downloadedAppColors);
    return list;
  }

  static int appThemeToIdx(String name){
    for(var item in getAllThemes()){
      if(item.paletteName == name){
        return getAllThemes().indexOf(item);
      }
    }
    return -1;
  }

  static void refreshThemeIndexing(){
    final List<AppPalette> batch = getAllThemes();
    final userPreference = DataCache.getPreferredAppTheme();
    var idx = -1;
    for(var item in batch){
      if(item.paletteName == userPreference){
        idx = batch.indexOf(item);
        break;
      }
    }
    _themeBatchSelectedIdx = idx;
    _cachedPalette = null;
    for(var item in _onThemeChangeCallbacks){
      Future.delayed(Duration.zero,(){
        item();
      });
    }
  }

  static void refreshThemeIndexingWithPrefered(String prefered){
    final List<AppPalette> batch = getAllThemes();
    final userPreference = prefered;
    var idx = -1;
    for(var item in batch){
      if(item.paletteName == userPreference){
        idx = batch.indexOf(item);
        break;
      }
    }
    _themeBatchSelectedIdx = idx;
    _cachedPalette = null;
    for(var item in _onThemeChangeCallbacks){
      Future.delayed(Duration.zero,(){
        item();
      });
    }
  }

  static void saveDownloadedPaletteData(){
    List<String> saveList = [];
    for(var item in _downloadedAppColors){
      saveList.add(AppPalette.toJson(item));
    }
    DataCache.setAllDownloadedAppThemes(saveList);
  }

  static Timer _loadDownloadColorTimer = Timer(Duration.zero, () {});

  static Future<void> loadDownloadedPaletteData(BuildContext context)async{
    final downloadedPalattesJson = DataCache.getAllDownloadedAppThemes();
    for(var item in downloadedPalattesJson){
      await Future.delayed(Duration.zero, (){
        AppPalette.fromJson(item, ()async{
          if(!DataCache.getHasNetwork()){
            return;
          }
          //await Language.getLanguagePackById(await Language.getAllLanguages(), downloadedSupportedLanguages[i]); // redownload language
          _loadDownloadColorTimer.cancel();
          _loadDownloadColorTimer = Timer(const Duration(seconds: 3), (){
            saveDownloadedPaletteData(); // save after all colors have been fetched
          });
          Navigator.popUntil(context, (route) => route.willHandlePopInternally);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const Splitter()),
          );
        });
      });
    }
    refreshThemeIndexing();
  }

  static List<String> getThemesOnline(){
    final List<String> list = [];
    final List<ThemePackMap>? themes = Coloring.getAllThemesCache();
    final obtainedList = getAllThemes();
    for(var item in obtainedList){
      list.add(item.paletteName);
    }
    if(themes == null){
      return list;
    }
    for(var item in themes){
      if(list.contains(item.themeName)){
        continue;
      }
      list.add(item.themeName);
    }
    return list;
  }
  
  static Color getThemePopupAccentByName(String name){
    if(name == _appColors[0].paletteName){
      return Colors.white;
    }
    if(name == _appColors[1].paletteName || (_appColors.length > 2 && name == _appColors[2].paletteName)){
      return Colors.black;
    }
    for (final builtIn in _appColors) {
      if (builtIn.paletteName == name) {
        return builtIn.primary;
      }
    }
    final onlineThemes = Coloring.getAllThemesCache();
    if(onlineThemes == null){
      return Colors.transparent;
    }
    for(var item in onlineThemes){
      if(item.themeName == name){
        return item.themepackAccent;
      }
    }
    return Colors.transparent;
  }
}

class AppPalette{
  final String paletteName;
  final bool basedOnDark;

  final Color primary;
  final Color onPrimary;
  final Color onPrimaryContainer;
  final Color secondary;
  final Color onSecondary;
  final Color onSecondaryContainer;
  final Color grade1;
  final Color grade2;
  final Color grade3;
  final Color grade4;
  final Color grade5;

  final Color navbarNavibarColor;
  final Color navbarStatusBarColor;

  final Color rootBackground;
  final Color textColor;

  final Color buttonEnabled;
  final Color buttonDisabled;

  final Color errorRed;

  final Color currentClassGreen;

  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  const AppPalette(this.paletteName, {required this.basedOnDark, required this.currentClassGreen, required this.errorRed, required this.buttonDisabled, required this.buttonEnabled, required this.textColor, required this.rootBackground, required this.navbarNavibarColor, required this.navbarStatusBarColor, required this.primary, required this.onPrimary, required this.onPrimaryContainer, required this.secondary, required this.onSecondary, required this.onSecondaryContainer, required this.grade1, required this.grade2, required this.grade3, required this.grade4, required this.grade5, this.fontFamily, this.fontFamilyFallback});

  static AppPalette fromJson(String json, VoidCallback onColorOutdated){
    AppPalette decodedColorPack;
    try{
      final color = conv.json.decode(json);
      decodedColorPack = AppPalette(
        color['paletteName'],
        primary: Color(color['primary']),
        onPrimary: Color(color['onPrimary']),
        onPrimaryContainer: Color(color['onPrimaryContainer']),
        secondary: Color(color['secondary']),
        onSecondary: Color(color['onSecondary'] ?? color['secondary']),
        onSecondaryContainer: Color(color['onSecondaryContainer']),
        grade1: Color(color['grade1']),
        grade2: Color(color['grade2']),
        grade3: Color(color['grade3']),
        grade4: Color(color['grade4']),
        grade5: Color(color['grade5']),
        navbarNavibarColor: Color(color['navbarNavibarColor']),
        navbarStatusBarColor: Color(color['navbarStatusBarColor']),
        rootBackground: Color(color['rootBackground']),
        textColor:Color(color['textColor']),
        buttonDisabled: Color(color['buttonDisabled']),
        buttonEnabled: Color(color['buttonEnabled']),
        errorRed: Color(color['errorRed']),
        currentClassGreen: Color(color['currentClassGreen']),
        basedOnDark: color['basedOnDark'],
        fontFamily: color['fontFamily'] as String?,
      );
      for(var item in AppColors._downloadedAppColors){
        if(item.paletteName == decodedColorPack.paletteName){
          AppColors._downloadedAppColors.removeAt(AppColors._downloadedAppColors.indexOf(item)); // remove duplicate
          break;
        }
      }
      AppColors._downloadedAppColors.add(decodedColorPack);
    }
    catch(error){
      Future.delayed(Duration.zero,(){
        onColorOutdated();
      });
      return AppColors.getTheme();
    }
    return decodedColorPack;
  }

  static String toJson(AppPalette palette){
    final json = conv.json.encode({
      'paletteName':palette.paletteName,
      'primary':palette.primary.toARGB32(),
      'onPrimary':palette.onPrimary.toARGB32(),
      'onPrimaryContainer':palette.onPrimaryContainer.toARGB32(),
      'secondary':palette.secondary.toARGB32(),
      'onSecondary':palette.onSecondary.toARGB32(),
      'onSecondaryContainer':palette.onSecondaryContainer.toARGB32(),
      'grade1':palette.grade1.toARGB32(),
      'grade2':palette.grade2.toARGB32(),
      'grade3':palette.grade3.toARGB32(),
      'grade4':palette.grade4.toARGB32(),
      'grade5':palette.grade5.toARGB32(),
      'navbarNavibarColor':palette.navbarNavibarColor.toARGB32(),
      'navbarStatusBarColor':palette.navbarStatusBarColor.toARGB32(),
      'rootBackground':palette.rootBackground.toARGB32(),
      'textColor':palette.textColor.toARGB32(),
      'buttonEnabled':palette.buttonEnabled.toARGB32(),
      'buttonDisabled':palette.buttonDisabled.toARGB32(),
      'errorRed':palette.errorRed.toARGB32(),
      'currentClassGreen':palette.currentClassGreen.toARGB32(),
      'basedOnDark':palette.basedOnDark,
      if (palette.fontFamily != null) 'fontFamily': palette.fontFamily,
    });
    return json;
  }
}