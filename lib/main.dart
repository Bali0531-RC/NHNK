import 'biometric_lock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/material_you.dart';
import 'package:nhnk/platform_support.dart';
import 'package:nhnk/storage.dart';
import 'package:provider/provider.dart';
import 'Pages/startup_page.dart';
import 'Widgets/glass_surface.dart';
import 'dev/dev_mode.dart';
import 'dev/proc_stats.dart';
import 'language.dart';
import 'startup_trace.dart';
import 'tls_certs.dart';

void main() {
  StartupTrace.begin();
  ProcStats.markLaunch();
  // Installed before anything else so the developer log does not start halfway
  // through the story it is meant to tell.
  DevLog.install();
  WidgetsBinding widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  widgetsBinding.addObserver(LockBackBlocker());
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/OFL-NotoColorEmoji.txt');
    yield LicenseEntryWithLineBreaks(['Noto Color Emoji'], license);
  });
  StartupTrace.mark('binding ready');
  FrameStats.install();
  NetTraceBridge.onClear = NetTrace.clear;
  NetTrace.onNotable = DevLog.record;
  DevMode.load();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  DataCache.prewarmSecureStorage();
  Future.wait([
    DataCache.loadThemeOnly(),
    installBundledIntermediateCerts(),
    // One method-channel call, run alongside the prefs read; a no-op off Android.
    MaterialYou.load(),
  ]).whenComplete((){
    StartupTrace.mark('loadThemeOnly');
    LiquidGlass.enabled.value = DataCache.getLiquidGlass();
    AppColors.initialize();
    AppStrings.initialize();
    StartupTrace.mark('colors + strings');
    final app = const NhnkApp();
    final themeNotifier = ThemeNotifier(ThemeNotifier._initialTheme(AppColors.getTheme().basedOnDark));
    runApp(
      ChangeNotifierProvider(
        create: (_) => themeNotifier,
        child: app,
      ),
    );
    StartupTrace.mark('runApp');
    WidgetsBinding.instance.addObserver(app);
  });
}

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
class NhnkApp extends StatelessWidget with WidgetsBindingObserver {
  const NhnkApp({super.key});

  @override
  void didChangePlatformBrightness(){
    final ctx = navigatorKey.currentContext;
    if (ctx == null) {
      super.didChangePlatformBrightness();
      return;
    }
    final isDark = MediaQuery.of(ctx).platformBrightness == Brightness.dark;
    AppColors.setCurrentSystemTheme(isDark);
    if(DataCache.getPreferredAppTheme() == MaterialYou.paletteName){
      // Material You keeps its wallpaper colours and only swaps light for dark.
      AppColors.syncMaterialYou();
      _applyMaterialYouOrFallback(ctx, isDark);
      super.didChangePlatformBrightness();
      return;
    }
    if(!AppColors.followsSystemBrightness(DataCache.getPreferredAppTheme())){
      super.didChangePlatformBrightness();
      return;
    }
    final preferedTheme = isDark ? 'Dark' : 'Light';
    AppColors.setUserThemeByName(preferedTheme, ctx);
    DataCache.setPreferredAppTheme(preferedTheme);
    super.didChangePlatformBrightness();
  }

  /// Re-applies Material You after its palette was rebuilt, or moves a preference
  /// that points at it to Dark/Light when the device no longer offers it.
  static void _applyMaterialYouOrFallback(BuildContext ctx, bool systemIsDark){
    final fallback = AppColors.fallbackForUnavailable(DataCache.getPreferredAppTheme(), systemIsDark);
    if(fallback != null){
      DataCache.setPreferredAppTheme(fallback);
      AppColors.setUserThemeByName(fallback, ctx);
      return;
    }
    if(DataCache.getPreferredAppTheme() == MaterialYou.paletteName){
      AppColors.setUserThemeByName(MaterialYou.paletteName, ctx);
    }
  }

  /// Android has no "wallpaper colours changed" callback for Flutter, so the dynamic
  /// colours are re-read whenever the app comes back to the foreground.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    super.didChangeAppLifecycleState(state);
    if(state != AppLifecycleState.resumed) return;
    final wasAvailable = MaterialYou.isAvailable;
    MaterialYou.load().then((changed){
      if(!changed && wasAvailable == MaterialYou.isAvailable) return;
      final ctx = navigatorKey.currentContext;
      if(ctx == null || !ctx.mounted) return;
      AppColors.syncMaterialYou();
      _applyMaterialYouOrFallback(ctx, MaterialYou.systemIsDark);
      AppColors.refreshThemeIndexing();
    });
  }

  static bool _themeSetup = false;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.getTheme().basedOnDark;
    AppColors.setCurrentSystemTheme(isDark);
    final themeNotifier = Provider.of<ThemeNotifier>(context);
    if(!_themeSetup){
      _themeSetup = true;
      WidgetsBinding.instance.addPostFrameCallback((_)async{
        await AppColors.loadDownloadedPaletteData(context);
        final ctx = navigatorKey.currentContext;
        if (ctx == null || !ctx.mounted) return;
        final sysDark = MediaQuery.of(ctx).platformBrightness == Brightness.dark;
        AppColors.setCurrentSystemTheme(sysDark);
        final userTheme = DataCache.getPreferredAppTheme();
        if(AppColors.fallbackForUnavailable(userTheme, sysDark) != null){
          _applyMaterialYouOrFallback(ctx, sysDark);
        } else if(AppColors.followsSystemBrightness(userTheme)){
          AppColors.setUserThemeByName(sysDark ? 'Dark' : 'Light', ctx);
        } else if (userTheme != null) {
          AppColors.setUserThemeByName(userTheme, ctx);
        }
        AppColors.refreshThemeIndexing();
        // refreshThemeIndexing selects the saved palette again, after the branch
        // above may have built the theme for the system brightness instead. With
        // "Világos" saved on a phone in dark mode, the pages were drawn on the dark
        // theme's background under light-palette headers. Build from what is used.
        ThemeNotifier.getInstance()?.createNewThemeData();
      });
    }
    return ValueListenableBuilder<Locale>(
      valueListenable: AppStrings.materialLocale,
      builder: (context, locale, _) => MaterialApp(
        navigatorObservers: [_DropFocusOnPush()],
      navigatorKey: navigatorKey,
      title: 'NHNK',
      theme: themeNotifier._themeData,
      locale: locale,
      supportedLocales: kMaterialSupportedLanguages.map(Locale.new),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // A browser reports no safe area, so SafeArea insets nothing and headers sit
      // hard against the top edge. The web build is shown inside a phone frame on
      // the site, so it stands in for the status bar the layout expects.
      builder: (context, child) {
        // Lets glass surfaces rebuild when the Liquid Glass switch is flipped.
        final scoped = LiquidGlassScope(child: BiometricRelock(child: child!));
        if (!AppPlatform.isWeb) return scoped;
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(padding: media.padding.copyWith(top: 28)),
          child: scoped,
        );
      },
      home: const Splitter(),
    ),
    );
  }
}

class ThemeNotifier extends ChangeNotifier {

  static ThemeNotifier? _instance;

  ThemeData _themeData;
  ThemeNotifier(this._themeData){
    _instance = this;
  }

  static ThemeNotifier? getInstance(){
    return _instance;
  }

  void createNewThemeData(){
    _themeData = _buildTheme(AppColors.isDarktheme());
    notifyListeners();
  }

  ThemeData _buildTheme(bool isDark) => _themeFor(isDark);

  static ThemeData _initialTheme(bool isDark) => _themeFor(isDark);

  static ThemeData themeForCurrentPalette() => _themeFor(AppColors.isDarktheme());

  /// Without an explicit surface, Scaffold falls back to Material's own grey and the
  /// palette's background never reaches the biggest area on screen. That is what
  /// stopped the OLED theme from actually being black.
  static ThemeData _themeFor(bool isDark) {
    final palette = AppColors.getTheme();
    final scheme = isDark
        ? ColorScheme.dark(
            primary: palette.primary,
            onPrimary: palette.onPrimary,
            onPrimaryContainer: palette.onSecondaryContainer,
            secondary: palette.secondary,
            onSecondary: palette.onSecondary,
            onSecondaryContainer: palette.onSecondaryContainer,
            surface: palette.rootBackground,
            onSurface: palette.textColor,
            surfaceTint: Colors.transparent,
          )
        : ColorScheme.light(
            primary: palette.primary,
            onPrimary: palette.onPrimary,
            onPrimaryContainer: palette.onSecondaryContainer,
            secondary: palette.secondary,
            onSecondary: palette.onSecondary,
            onSecondaryContainer: palette.onSecondaryContainer,
            surface: palette.rootBackground,
            onSurface: palette.textColor,
            surfaceTint: Colors.transparent,
          );
    return ThemeData(
      colorScheme: scheme,
      fontFamily: palette.fontFamily,
      fontFamilyFallback: palette.fontFamilyFallback,
      scaffoldBackgroundColor: palette.rootBackground,
      canvasColor: palette.rootBackground,
      timePickerTheme: TimePickerThemeData(
        backgroundColor: palette.rootBackground,
        dialBackgroundColor: palette.textColor.withValues(alpha: 0.08),
        dialHandColor: palette.primary,
        dialTextColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.onPrimary;
          }
          return palette.textColor;
        }),
        hourMinuteColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.primary;
          }
          return palette.textColor.withValues(alpha: 0.08);
        }),
        hourMinuteTextColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.onPrimary;
          }
          return palette.textColor;
        }),
        dayPeriodColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.primary;
          }
          return Colors.transparent;
        }),
        dayPeriodTextColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.onPrimary;
          }
          return palette.textColor;
        }),
        entryModeIconColor: palette.textColor,
      ),
      // Every plain dialog and sheet gets the outlined card look of the home screen.
      dialogTheme: DialogThemeData(
        backgroundColor: palette.rootBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large + 8)),
          side: BorderSide(color: palette.onPrimaryContainer.withValues(alpha: 0.8), width: 1.5),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.rootBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.large + 8)),
          side: BorderSide(color: palette.textColor.withValues(alpha: 0.16), width: 1.2),
        ),
      ),
      // Material 3's defaults drew the selected chip and the ON switch in grey and
      // the unselected/OFF ones with bright outlines, so the active choice looked
      // disabled. The accent marks what is on; everything else stays muted.
      // Resolved when drawn, from the palette in effect then: values captured from
      // `palette` here kept the previous theme's colours after a theme switch
      // (white labels on the light theme).
      chipTheme: ChipThemeData(
        color: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected)
            ? AppColors.getTheme().onPrimaryContainer.withValues(alpha: 0.2)
            : Colors.transparent),
        side: WidgetStateBorderSide.resolveWith((states) => BorderSide(
              color: states.contains(WidgetState.selected)
                  ? AppColors.getTheme().onPrimaryContainer.withValues(alpha: 0.85)
                  : AppColors.getTheme().textColor.withValues(alpha: 0.2),
              width: states.contains(WidgetState.selected) ? 1.4 : 1,
            )),
        // A state colour, which the chip resolves itself; a WidgetStateTextStyle
        // only took effect for some states (white labels on unselected chips).
        labelStyle: TextStyle(
          color: WidgetStateColor.resolveWith((states) => states.contains(WidgetState.selected)
              ? AppColors.getTheme().onPrimaryContainer
              : AppColors.getTheme().textColor.withValues(alpha: 0.75)),
          fontWeight: FontWeight.w600,
        ),
        checkmarkColor: palette.onPrimaryContainer,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected)
            ? AppColors.getTheme().onPrimaryContainer
            : AppColors.getTheme().textColor.withValues(alpha: 0.45)),
        trackColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected)
            ? AppColors.getTheme().onPrimaryContainer.withValues(alpha: 0.35)
            : Colors.transparent),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : AppColors.getTheme().textColor.withValues(alpha: 0.25)),
      ),
      useMaterial3: true,
    );
  }
}
/// A page opening over a text field takes the field's focus with it. Flutter
/// otherwise hands focus back when that page closes, which reopened the keyboard
/// over the messages search after every trip through the drawer.
class _DropFocusOnPush extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Runs during the push, before the new page takes focus: what is focused now
    // belongs to the page underneath.
    // Full pages only: a dropdown, menu or date picker opened from a form must hand
    // the focus back to its field when it closes.
    if (previousRoute != null && route is PageRoute) FocusManager.instance.primaryFocus?.unfocus();
  }
}
