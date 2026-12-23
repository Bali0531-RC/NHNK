import '../Misc/two_factor_prompt.dart' show usableTotpSecret;
import 'package:nhnk/platform_support.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:nhnk/Pages/main_page.dart';
import 'package:open_filex/open_filex.dart';
import '../API/api_coms.dart';
import '../API/neptun_extras_api.dart';
import '../API/totp.dart';
import '../background_worker.dart';
import '../biometric_lock.dart';
import '../manual_exams.dart';
import '../class_silence.dart';
import '../API/neptun_feed.dart';
import '../colors.dart';
import '../exam_center.dart';
import '../haptics.dart';
import '../hidden_classes.dart';
import '../language.dart';
import '../live_class.dart';
import '../main.dart' show ThemeNotifier;
import '../material_you.dart';
import '../Widgets/glass_surface.dart';
import '../local_backup.dart';
import '../local_file_actions.dart';
import '../native_calendar_sync.dart';
import '../notifications.dart';
import '../offered_grades.dart';
import '../power_settings.dart';
import '../storage.dart';
import '../timetable_sync.dart';
import '../Misc/emojirich_text.dart';
import '../Pages/startup_page.dart';
import 'authenticator_page.dart';
import 'hidden_classes_page.dart';
import 'timetable_share_page.dart';


class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with WidgetsBindingObserver {
  /// Section headers were hardcoded Hungarian, so they stayed Hungarian in every
  /// other language. Compiled in rather than taken from a downloadable pack.
  String _t(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

  late String _languageCurrSelect;
  late String _themesCurrSelect;
  late double _currentFontScale;
  bool _hasTotpSecret = false;
  bool _batteryExempt = true;
  bool _hasOemPowerScreen = false;
  bool _hasWidgets = false;
  bool _hasExamWatches = false;
  bool _exactAlarmsAllowed = false;
  bool _hasDndPolicyAccess = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppNotifications.exactAlarmsAllowed().then((value){
      if(mounted) setState(() => _exactAlarmsAllowed = value);
    });

    // loading defaults
    _currentFontScale = DataCache.getFontScale();
    _themesCurrSelect = AppColors.getTheme().paletteName;
    _hasTotpSecret = DataCache.hasTotpSecret();

    PowerSettings.isExempt().then((v){
      if(!mounted) return;
      setState(() => _batteryExempt = v);
    });

    PowerSettings.hasOemSettings().then((v){
      if(!mounted) return;
      setState(() => _hasOemPowerScreen = v);
    });

    TimetableSync.hasWidgets().then((value){
      if(mounted) setState(() => _hasWidgets = value);
    });

    ExamWatches.hasAny().then((value){
      if(mounted) setState(() => _hasExamWatches = value);
    });

    ClassSilence.hasPolicyAccess().then((value) {
      if (mounted) setState(() => _hasDndPolicyAccess = value);
    });

    final names = AppStrings.getLanguageNamesWithFlag();
    final codes = AppStrings.getAllLangCodes();
    final lIdx = DataCache.getUserSelectedLanguage() ?? -1;
    if (lIdx <= -1) {
      final deviceLang = AppPlatform.localeName.split('_')[0].toLowerCase();
      var langCodeIdx = codes.indexOf(deviceLang);
      if (langCodeIdx < 0) langCodeIdx = codes.indexOf('en');
      if (langCodeIdx < 0) langCodeIdx = 0;
      _languageCurrSelect = names[langCodeIdx];
    } else {
      _languageCurrSelect = names[lIdx.clamp(0, names.length - 1)];
    }
  }

  /// The background job serves both alert types, so it stays relevant while either is on.
  bool get _wantsAnyAlert =>
      (DataCache.getNeedGradeNotifications() ?? true) || (DataCache.getNeedOfferedGradeNotifications() ?? true) || (DataCache.getNeedMailNotifications() ?? true)
      || (DataCache.getExamSeatWatch() && _hasExamWatches);

    bool get _needsBackgroundWork => _hasWidgets
      || (DataCache.getNeedClassNotifications() ?? true)
      || (DataCache.getBackgroundGradeCheckMinutes() > 0 && _wantsAnyAlert);

  @override
  void dispose(){
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state == AppLifecycleState.resumed) _refreshBackgroundPermissions();
  }

  Future<void> _refreshBackgroundPermissions() async{
    final exact = await AppNotifications.exactAlarmsAllowed();
    final exempt = await PowerSettings.isExempt();
    final policyAccess = await ClassSilence.hasPolicyAccess();
    if(!mounted) return;
    final newlyAllowed = exact && !_exactAlarmsAllowed;
    setState((){
      _exactAlarmsAllowed = exact;
      _batteryExempt = exempt;
      _hasDndPolicyAccess = policyAccess;
    });
    if(newlyAllowed){
      if(DataCache.getNeedClassNotifications() ?? false) HomePageState.setupClassesNotifications();
      if(DataCache.getNeedExamNotifications() ?? false) HomePageState.setupExamNotifications();
      if(DataCache.getNeedPaymentsNotifications() ?? false) HomePageState.setupPaymentsNotifications();
      if(DataCache.getNeedPeriodsNotifications() ?? false) HomePageState.setupPeriodsNotifications();
    }
  }

  /// The exact alarm permission sends the user to a system settings screen, so it is
  /// only worth asking at the moment they actually switch an alert on.
  Future<void> _ensureExactAlarms(bool enabling) async{
    if(!enabling || !BackgroundWorker.isSupported) return;
    await AppNotifications.requestExactAlarms();
  }

  int _backgroundIntervalIndex(){
    final idx = BackgroundWorker.intervalSteps.indexOf(DataCache.getBackgroundGradeCheckMinutes());
    return idx < 0 ? BackgroundWorker.intervalSteps.indexOf(60) : idx;
  }

  String _backgroundIntervalLabel(int minutes){
    final lang = AppStrings.getLanguagePack();
    if(minutes <= 0) return lang.settings_BackgroundCheckOff;
    if(minutes < 60) return AppStrings.getStringWithParams(lang.settings_BackgroundCheckMinutes, [minutes]);
    if(minutes == 60) return _t("óránként", "every hour");
    return AppStrings.getStringWithParams(lang.settings_BackgroundCheckHours, [minutes ~/ 60]);
  }

  Future<void> _exportCalendar() async{
    final lang = AppStrings.getLanguagePack();
    List<dynamic>? entries;
    try{
      entries = await CalendarRequest.fetchFullTimetable();
    }
    catch(_){ }
    // Old-API and demo accounts have no export link: hand out the weeks on hand.
    if(entries == null && ((DataCache.getIsDemoAccount() ?? false) || !DataCache.getIsModernApi())){
      final saved = await TimetableSync.savedEntries();
      if(saved.isNotEmpty) entries = saved;
    }

    // Hidden classes stay out, as in reminders and the phone calendar sync.
    await HiddenClasses.load();
    entries = entries?.where((e) => e is! CalendarEntry || !HiddenClasses.isHidden(e)).toList();
    final path = entries == null ? null : await IcsExportHelper.writeExport(entries);
    if(path == null){
      Fluttertoast.showToast(msg: lang.settings_ExportCalendarFailed);
      return;
    }

    Fluttertoast.showToast(msg: lang.settings_ExportCalendarDone);
    // open_filex has no .ics case in its extension table and falls back to */*, which
    // OEM ROMs hand to a generic file previewer that cannot read it.
    var result = await OpenFilex.open(path, type: 'text/calendar');
    if (result.type != ResultType.done) {
      // A device with no calendar app registered has nothing to answer text/calendar,
      // so let the old wildcard behaviour have a go before giving up.
      result = await OpenFilex.open(path);
    }
    if (result.type != ResultType.done) {
      Fluttertoast.showToast(msg: lang.settings_ExportCalendarFailed);
    }
  }

  void _showTotpSecretDialog() {
    final controller = TextEditingController();
    String? parsed;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final preview = parsed == null ? null : Totp.generate(parsed!);
          return AlertDialog(
        scrollable: true,
            backgroundColor: AppColors.getTheme().rootBackground,
            title: Text(_t("2FA titkos kulcs", "Two-factor secret key"), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.bold)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t(
                    "Ez az a kulcs, amit a hitelesítő alkalmazás beállításakor kaptál a Neptuntól. Beillesztheted magát a kulcsot, vagy a teljes otpauth:// linket is.",
                    "This is the key Neptun gave you when you set up your authenticator app. Paste either the key itself or the full otpauth:// link.",
                  ),
                  style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: 0.7), fontSize: 12),
                ),
                const SizedBox(height: 10),
                Text(
                  _t(
                    "Ha elmented, a kétlépcsős védelem ezen a készüléken gyakorlatilag egylépcsőssé válik.",
                    "Saving it makes two-factor protection effectively single-factor on this device.",
                  ),
                  style: TextStyle(color: AppColors.getTheme().errorRed.withValues(alpha: 0.85), fontSize: 11, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: controller,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: TextStyle(color: AppColors.getTheme().textColor, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: _t("pl. JBSWY3DPEHPK3PXP", "e.g. JBSWY3DPEHPK3PXP"),
                    hintStyle: TextStyle(color: AppColors.mutedText(0.3), fontSize: 12),
                    filled: true,
                    fillColor: AppColors.getTheme().textColor.withValues(alpha: 0.05),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.medium), borderSide: BorderSide.none),
                  ),
                  onChanged: (val) => setDialogState(() => parsed = usableTotpSecret(val)),
                ),
                const SizedBox(height: 10),
                // Showing the live code lets the user check it against their authenticator before saving.
                if (controller.text.trim().isNotEmpty)
                  Text(
                    preview == null
                        ? _t("Érvénytelen kulcs", "Invalid key")
                        : _t("Jelenlegi kód: $preview", "Current code: $preview"),
                    style: TextStyle(
                      color: preview == null ? AppColors.getTheme().errorRed : AppColors.getTheme().secondary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
              ],
            ),
            actions: [
              if (_hasTotpSecret)
                TextButton(
                  onPressed: () async {
                    AppHaptics.lightImpact();
                    await DataCache.setTotpSecret(null);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    setState(() => _hasTotpSecret = false);
                  },
                  child: Text(_t("Törlés", "Delete"), style: TextStyle(color: AppColors.getTheme().errorRed)),
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(_t("Mégse", "Cancel"), style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: 0.7))),
              ),
              TextButton(
                onPressed: parsed == null
                    ? null
                    : () async {
                        AppHaptics.lightImpact();
                        await DataCache.setTotpSecret(parsed);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        setState(() => _hasTotpSecret = true);
                      },
                child: Text(
                  _t("Mentés", "Save"),
                  style: TextStyle(
                    color: parsed == null
                        ? AppColors.getTheme().textColor.withValues(alpha: 0.3)
                        : AppColors.getTheme().secondary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showBackupSheet() async {
    final theme = AppColors.getTheme();
    await showGlassAwareBottomSheet<void>(
      context: context,
      backgroundColor: theme.rootBackground,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.xlarge)),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t('Helyi adatok mentése (.nhnk)', 'Local Data Backup (.nhnk)'),
                style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 8),
              Text(
                _t(
                  'A mentés tartalmazza a saját ZH-idat (fotókkal), egyéni óravégeidet, elrejtett óráidat, letöltött témáidat és beállításaidat. Jelszavakat, tokeneket és 2FA-kulcsokat SOHA nem ment.',
                  'Includes manual ZHs (with photos), custom class end-times, hidden classes, downloaded themes, and settings. Passwords, tokens, and 2FA keys are NEVER included.',
                ),
                style: TextStyle(color: theme.textColor.withValues(alpha: 0.7), fontSize: 12.5),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        AppHaptics.lightImpact();
                        Navigator.pop(sheetCtx);
                        final ok = await LocalBackupService.exportToFile(
                          _t('NHNK mentés exportálása', 'Export NHNK backup'),
                        );
                        final skipped = LocalBackupService.lastSkippedPhotos;
                        Fluttertoast.showToast(
                          toastLength: skipped > 0 ? Toast.LENGTH_LONG : Toast.LENGTH_SHORT,
                          msg: ok
                              ? (skipped > 0
                                  ? _t('Mentés elkészült, de $skipped túl nagy fotó kimaradt!',
                                      'Backup exported, but $skipped photos were too large and are not in it!')
                                  : _t('Biztonsági mentés elkészült!', 'Backup exported!'))
                              : _t('Exportálás megszakítva.', 'Export cancelled.'),
                        );
                      },
                      icon: const Icon(Icons.upload_file_rounded, size: 18),
                      label: Text(_t('Exportálás', 'Export')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: theme.secondary),
                      onPressed: () async {
                        AppHaptics.lightImpact();
                        Navigator.pop(sheetCtx);
                        final payload = await LocalBackupService.pickBackupFile(
                          _t('NHNK mentés kiválasztása', 'Select NHNK backup'),
                        );
                        if (!mounted) return;
                        if (payload == null) {
                          Fluttertoast.showToast(
                            msg: _t('Érvénytelen vagy nem kiválasztott .nhnk fájl.',
                                'Invalid or cancelled .nhnk backup file.'),
                          );
                          return;
                        }
                        await ManualExams.load();
                        if (!mounted) return;
                        final currentExams = ManualExams.items.length;
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (dlgCtx) => AlertDialog(
                            backgroundColor: theme.rootBackground,
                            title: Text(
                              _t('Mentés visszaállítása?', 'Restore backup?'),
                              style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold),
                            ),
                            content: Text(
                              _t(
                                'Visszaállítandó adatok:\n• ${payload.manualExams.length} saját ZH (${payload.photoPayloads.length} fotó)\n• ${payload.classEndOverrides.length} egyéni óravég\n• ${payload.hiddenTitles.length} elrejtett óra\n• ${payload.preferences.length} beállítás\n\nA mostani saját ZH-id ($currentExams), óravégeid és elrejtett óráid lecserélődnek.',
                                'Data to restore:\n• ${payload.manualExams.length} manual ZHs (${payload.photoPayloads.length} photos)\n• ${payload.classEndOverrides.length} custom end times\n• ${payload.hiddenTitles.length} hidden classes\n• ${payload.preferences.length} settings\n\nYour current manual ZHs ($currentExams), end times and hidden classes will be replaced.',
                              ),
                              style: TextStyle(color: theme.textColor.withValues(alpha: 0.8), fontSize: 13),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dlgCtx, false),
                                child: Text(_t('Mégse', 'Cancel')),
                              ),
                              FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: theme.secondary),
                                onPressed: () => Navigator.pop(dlgCtx, true),
                                child: Text(_t('Visszaállítás', 'Restore')),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true) {
                          // Turning the app lock off needs the same proof as its switch.
                          if (DataCache.getBiometricLockEnabled() &&
                              payload.preferences['SETTING_BiometricLock'] == 0 &&
                              !await BiometricLock.authenticate()) {
                            payload.preferences.remove('SETTING_BiometricLock');
                          }
                          try {
                            await LocalBackupService.applyBackup(payload);
                          } catch (_) {
                            Fluttertoast.showToast(
                                msg: _t('A visszaállítás nem sikerült.', 'The restore failed.'));
                            return;
                          }
                          // The restored switches decide which reminders stay scheduled.
                          if (DataCache.getNeedExamNotifications() == true) {
                            HomePageState.setupExamNotifications();
                          } else {
                            HomePageState.cancelExamNotifications();
                          }
                          if (DataCache.getNeedPaymentsNotifications() != true) {
                            HomePageState.cancelPaymentsNotifications();
                          }
                          if (DataCache.getNeedPeriodsNotifications() != true) {
                            HomePageState.cancelPeriodsNotifications();
                          }
                          if (!mounted) return;
                          AppColors.setUserTheme(context);
                          HomePageState.refreshTabs();
                          setState(() {
                            _currentFontScale = DataCache.getFontScale();
                            _themesCurrSelect = AppColors.getTheme().paletteName;
                          });
                          Fluttertoast.showToast(
                            msg: _t('Helyi adatok visszaállítva!', 'Local data restored!'),
                          );
                        }
                      },
                      icon: const Icon(Icons.restore_rounded, size: 18),
                      label: Text(_t('Importálás', 'Import')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // header helpers
  Widget _buildSectionHeader(String title, IconData icon) {    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 25, 20, 10),
      child: Row(
        children: [
          Icon(icon, color: AppColors.getTheme().secondary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: TextStyle(
                  color: AppColors.getTheme().secondary,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  letterSpacing: 1.2
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.getTheme().rootBackground,
      appBar: AppBar(
        backgroundColor: AppColors.getTheme().rootBackground,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          tooltip: AppStrings.getCurrentLangCode() == 'hu' ? 'Vissza' : 'Back',
          icon: Icon(Icons.arrow_back_rounded, color: AppColors.getTheme().textColor),
          onPressed: () {
            AppHaptics.lightImpact();
            Navigator.pop(context);
          },
        ),
        title: EmojiRichText(
          text: AppStrings.getLanguagePack().topmenu_buttons_Settings,
          defaultStyle: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.bold, fontSize: 20),
          emojiStyle: TextStyle(color: AppColors.getTheme().textColor, fontSize: 20, fontFamily: "Noto Color Emoji"),
        ),
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        children: [
          // --- 1. appearance and language ---
          _buildSectionHeader(_t("Megjelenés és Nyelv", "Appearance and language"), Icons.palette_rounded),

          ListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption9_ThemeSwap, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            trailing: Container(
              width: 160,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                  color: AppColors.getTheme().textColor.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(AppRadius.medium)
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  // A theme can vanish from the list (Material You without dynamic
                  // colour); a value missing from the items would assert.
                  value: AppColors.getThemesOnline().contains(_themesCurrSelect) ? _themesCurrSelect : null,
                  dropdownColor: AppColors.getTheme().rootBackground,
                  icon: Icon(Icons.arrow_drop_down_rounded, color: AppColors.getTheme().textColor),
                  isExpanded: true,
                  style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
                  items: AppColors.getThemesOnline().map((String value) {
                    return DropdownMenuItem<String>(
                        value: value,
                        child: Row(
                          children: [
                            Icon(Icons.circle, color: AppColors.getThemePopupAccentByName(value), size: 16),
                            const SizedBox(width: 10),
                            Expanded(child: Text(
                              value == MaterialYou.paletteName
                                  ? _t('Dinamikus (Material You)', 'Material You')
                                  // Palette names are storage keys; only the label is translated.
                                  : switch (value) {
                                      'Dark' => _t('Sötét', 'Dark'),
                                      'Light' => _t('Világos', 'Light'),
                                      'OLED' => _t('OLED (fekete)', 'OLED (black)'),
                                      _ => value,
                                    },
                              overflow: TextOverflow.ellipsis,
                            )),
                          ],
                        )
                    );
                  }).toList(),
                  onChanged: (String? value) {
                    if (value == null) return;
                    AppHaptics.lightImpact();
                    if(!AppColors.hasThemeDownloaded(value)){
                      // download logic from old popup
                      Future.delayed(Duration.zero, ()async{
                        // The choice is stored only once the theme is here.
                        var downloaded = false;
                        try {
                          final pack = await Coloring.getAllThemes();
                          final val = await Coloring.getThemePackById(pack, value);
                          if (val != null) {
                            await DataCache.setPreferredAppTheme(value);
                            AppColors.saveDownloadedPaletteData();
                            if (!context.mounted) return;
                            AppColors.setUserThemeByName(val.paletteName, context);
                            AppColors.refreshThemeIndexing();
                            downloaded = true;
                            if (mounted) setState(() { _themesCurrSelect = value; });
                          }
                        } catch (_) {}
                        if (!downloaded) {
                          Fluttertoast.showToast(msg: AppStrings.getCurrentLangCode() == 'hu'
                              ? 'A téma letöltése sikertelen.'
                              : 'Could not download the theme.');
                        }
                      });
                    } else {
                      DataCache.setPreferredAppTheme(value);
                      setState(() {
                        _themesCurrSelect = value;
                        AppColors.setUserTheme(context);
                        AppColors.refreshThemeIndexing();
                      });
                    }
                  },
                ),
              ),
            ),
          ),

          ListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption8_LangaugeSelection, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            trailing: Container(
              width: 160,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                  color: AppColors.getTheme().textColor.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(AppRadius.medium)
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _languageCurrSelect,
                  dropdownColor: AppColors.getTheme().rootBackground,
                  icon: Icon(Icons.arrow_drop_down_rounded, color: AppColors.getTheme().textColor),
                  isExpanded: true,
                  items: AppStrings.getLanguageNamesWithFlag().map((String value) {
                    return DropdownMenuItem<String>(
                        value: value,
                        child: EmojiRichText(
                          text: value,
                          defaultStyle: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600, fontSize: 14),
                          emojiStyle: TextStyle(color: AppColors.getTheme().textColor, fontSize: 18, fontFamily: "Noto Color Emoji"),
                        )
                    );
                  }).toList(),
                  onChanged: (String? value) {
                    if (value == null) return;
                    AppHaptics.lightImpact();
                    // language logic from old popup
                    final flagWeLookFor = value.split(' ')[0];
                    final languageIdx = AppStrings.getAllLangFlags().indexOf(flagWeLookFor);
                    final resolvedIdx = languageIdx <= -1 ? AppStrings.getAllLangFlags().length : languageIdx;
                    DataCache.setUserSelectedLanguage(resolvedIdx);
                    AppStrings.refreshMaterialLocale();
                    final codes = AppStrings.getAllLangCodes();
                    if (languageIdx >= 0 && languageIdx < codes.length) {
                      NeptunExtrasApi.setServerLanguage(codes[languageIdx]);
                    }

                    Navigator.popUntil(context, (route) => route.isFirst);
                    Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const Splitter()));
                  },
                ),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_t("App betűméret skálázás", "App text size"), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600, fontSize: 16)),
                Slider(
                  value: _currentFontScale,
                  min: 0.8,
                  max: 1.4,
                  divisions: 6,
                  label: "${(_currentFontScale * 100).toInt()}%",
                  // Without this the slider is announced as a bare fraction with no
                  // hint that it is a percentage, or of what.
                  semanticFormatterCallback: (v) =>
                      '${_t("App betűméret", "App text size")} ${(v * 100).toInt()}%',
                  activeColor: AppColors.getTheme().secondary,
                  inactiveColor: AppColors.getTheme().textColor.withValues(alpha: 0.1),
                  onChanged: (val) {
                    setState(() { _currentFontScale = val; });
                  },
                  onChangeEnd: (val) {
                    AppHaptics.lightImpact();
                    DataCache.setFontScale(val);
                    // ui update!
                    setState((){});
                  },
                ),
              ],
            ),
          ),

          SwitchListTile(
            title: Text(_t('Liquid Glass (kísérleti)', 'Liquid Glass (experimental)'), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(
              _t('Áttetsző, elmosott üveghatás a sávokon, a menün és a felugró ablakokon. Kísérleti funkció: több akkumulátort fogyaszthat és lassíthatja a régebbi telefonokat.',
                 'Translucent, blurred glass on the bars, menu and popups. Experimental: it may use more battery and slow down older phones.'),
              style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 12),
            ),
            activeThumbColor: AppColors.getTheme().secondary,
            value: LiquidGlass.enabled.value,
            onChanged: (b) async {
              AppHaptics.lightImpact();
              LiquidGlass.enabled.value = b;
              setState(() {});
              ThemeNotifier.getInstance()?.createNewThemeData();
              await DataCache.setLiquidGlass(b);
            },
          ),

          // --- 2. notifications ---
          _buildSectionHeader(_t("Értesítések", "Notifications"), Icons.notifications_active_rounded),

          if(BackgroundWorker.isSupported)
            ListTile(
              title: Text(_t('Pontos emlékeztetők', 'Exact reminder timing')),
              subtitle: Text(_exactAlarmsAllowed
                  ? _t('Engedélyezve', 'Allowed')
                  : _t('Nincs engedélyezve; az emlékeztetők késhetnek.', 'Not allowed; reminders may arrive late.')),
              trailing: Icon(_exactAlarmsAllowed ? Icons.alarm_on_rounded : Icons.alarm_off_rounded,
                  color: _exactAlarmsAllowed ? AppColors.getTheme().secondary : AppColors.getTheme().errorRed),
              onTap: _exactAlarmsAllowed ? null : () async {
                await AppNotifications.requestExactAlarms();
                await _refreshBackgroundPermissions();
              },
            ),

          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption2_ExamNotifications, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedExamNotifications()!,
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setNeedExamNotifications(b ? 1 : 0);
              await _ensureExactAlarms(b);
              b ? HomePageState.setupExamNotifications() : HomePageState.cancelExamNotifications();
              if(mounted) setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption3_ClassNotifications, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedClassNotifications()!,
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setNeedClassNotifications(b ? 1 : 0);
              await _ensureExactAlarms(b);
              b ? HomePageState.setupClassesNotifications() : HomePageState.cancelClassesNotifications();
              await BackgroundWorker.sync();
              if(mounted) setState(() {});
            },
          ),
          if(DataCache.getNeedClassNotifications() ?? true)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_t('Mennyivel az óra előtt kapj emlékeztetőt', 'When to remind you before a class'),
                      style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for(final minutes in const [30, 15, 10, 5, 0])
                        FilterChip(
                          label: Text(minutes == 0 ? _t('Kezdéskor', 'At start') : _t('$minutes perc', '$minutes min')),
                          selected: DataCache.getClassReminderMinutes().contains(minutes),
                          onSelected: (on) async {
                            final current = DataCache.getClassReminderMinutes();
                            on ? current.add(minutes) : current.remove(minutes);
                            // With none selected the class alerts would silently stop; the switch above is for that.
                            if(current.isEmpty) return;
                            AppHaptics.lightImpact();
                            await DataCache.setClassReminderMinutes(current);
                            if(mounted) setState(() {});
                            await TimetableSync.reapply();
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption4_PaymentNotifications, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedPaymentsNotifications()!,
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setNeedPaymentsNotifications(b ? 1 : 0);
              await _ensureExactAlarms(b);
              b ? HomePageState.setupPaymentsNotifications() : HomePageState.cancelPaymentsNotifications();
              if(mounted) setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption5_PeriodsNotifications, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedPeriodsNotifications()!,
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setNeedPeriodsNotifications(b ? 1 : 0);
              await _ensureExactAlarms(b);
              b ? HomePageState.setupPeriodsNotifications() : HomePageState.cancelPeriodsNotifications();
              if(mounted) setState(() {});
            },
          ),

          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().settings_GradeNotifications, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(AppStrings.getLanguagePack().settings_GradeNotificationsDescription, style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedGradeNotifications()!,
            onChanged: (b) {
              AppHaptics.lightImpact();
              DataCache.setNeedGradeNotifications(b ? 1 : 0);
              BackgroundWorker.sync();
              setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(AppStrings.getCurrentLangCode() == 'hu' ? 'Megajánlott jegyek értesítése' : 'Offered grade alerts', style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(AppStrings.getCurrentLangCode() == 'hu' ? 'Értesítés, ha egy oktató jegyet ajánl meg, amit el kell fogadnod a Neptunban.' : 'Get notified when a teacher offers a grade you have to accept in Neptun.', style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedOfferedGradeNotifications() ?? true,
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setNeedOfferedGradeNotifications(b ? 1 : 0);
              if (b) await OfferedGrades.resetSeen();
              BackgroundWorker.sync();
              if (mounted) setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().settings_MailNotifications, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(AppStrings.getLanguagePack().settings_MailNotificationsDescription, style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedMailNotifications()!,
            onChanged: (b) {
              AppHaptics.lightImpact();
              DataCache.setNeedMailNotifications(b ? 1 : 0);
              BackgroundWorker.sync();
              setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(_t('Vizsgahely-figyelés', 'Exam seat watch'), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(
              _t('Értesít, ha egy figyelt betelt vizsgán hely szabadul fel, vagy egy tárgyhoz új időpont jelenik meg. Csak akkor fut, ha a Vizsgák oldalon beállítottál figyelést.',
                 'Notifies you when a seat frees up on a watched full exam, or a watched subject gets a new date. Only runs when you set up a watch on the Exams page.'),
              style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12),
            ),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getExamSeatWatch(),
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setExamSeatWatch(b);
              await BackgroundWorker.sync();
              if(mounted) setState(() {});
            },
          ),
          FutureBuilder<bool>(
            future: NeptunFeed.isEnabled(),
            builder: (context, snap) => SwitchListTile(
              title: Text(_t('Neptun hírek és feladatok a Közelgő oldalon', 'Neptun news & tasks in Upcoming'), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
              activeThumbColor: AppColors.getTheme().secondary,
              value: snap.data ?? true,
              onChanged: (b) async {
                AppHaptics.lightImpact();
                await NeptunFeed.setEnabled(b);
                if (mounted) setState(() {});
              },
            ),
          ),
          if(BackgroundWorker.isSupported)
            ListTile(
              enabled: _wantsAnyAlert,
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: Text(AppStrings.getLanguagePack().settings_BackgroundGradeCheck, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600))),
                  Text(
                    _backgroundIntervalLabel(DataCache.getBackgroundGradeCheckMinutes()),
                    style: TextStyle(color: AppColors.getTheme().secondary, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ],
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(AppStrings.getLanguagePack().settings_BackgroundGradeCheckDescription, style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12)),
                  Slider(
                    value: _backgroundIntervalIndex().toDouble(),
                    min: 0,
                    max: (BackgroundWorker.intervalSteps.length - 1).toDouble(),
                    divisions: BackgroundWorker.intervalSteps.length - 1,
                    activeColor: AppColors.getTheme().secondary,
                    label: _backgroundIntervalLabel(BackgroundWorker.intervalSteps[_backgroundIntervalIndex()]),
                    // The raw value is a step index, which means nothing spoken aloud.
                    semanticFormatterCallback: (v) =>
                        _backgroundIntervalLabel(BackgroundWorker.intervalSteps[v.round()]),
                    onChanged: !_wantsAnyAlert ? null : (v) {
                      setState(() {
                        DataCache.setBackgroundGradeCheckMinutes(BackgroundWorker.intervalSteps[v.round()]);
                      });
                    },
                    onChangeEnd: (_) {
                      AppHaptics.lightImpact();
                      BackgroundWorker.sync();
                    },
                  ),
                ],
              ),
            ),

          // Only worth showing when a background check is actually wanted.
          if(BackgroundWorker.isSupported && _needsBackgroundWork)
            ListTile(
              title: Text(AppStrings.getLanguagePack().settings_BatteryOptimisation, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
              subtitle: Text(
                _batteryExempt
                    ? AppStrings.getLanguagePack().settings_BatteryOptimisationOff
                    : AppStrings.getLanguagePack().settings_BatteryOptimisationOn,
                style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12),
              ),
              trailing: Icon(
                _batteryExempt ? Icons.battery_full_rounded : Icons.battery_alert_rounded,
                color: _batteryExempt ? AppColors.getTheme().secondary : AppColors.getTheme().errorRed,
              ),
              onTap: _batteryExempt ? null : () async {
                AppHaptics.lightImpact();
                await PowerSettings.openSettings();
                // Re-read on return, the user may have changed it.
                final now = await PowerSettings.isExempt();
                if(!mounted) return;
                setState(() => _batteryExempt = now);
              },
            ),

          // Vendor list is separate from Android's; being exempt above does not cover it.
          if(BackgroundWorker.isSupported && _hasOemPowerScreen && _needsBackgroundWork)
            ListTile(
              title: Text(AppStrings.getLanguagePack().settings_OemBackground, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
              subtitle: Text(
                AppStrings.getLanguagePack().settings_OemBackgroundDescription,
                style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: .6), fontSize: 12),
              ),
              trailing: Icon(Icons.open_in_new_rounded, color: AppColors.getTheme().textColor.withValues(alpha: .6)),
              onTap: () async {
                AppHaptics.lightImpact();
                await PowerSettings.openOemSettings();
              },
            ),

          // --- 3. operation and others ---
          _buildSectionHeader(_t("Működés és Egyéb", "Behaviour and other"), Icons.build_circle_rounded),

          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption1_FamilyFriendlyLoadingText, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedFamilyFriendlyComments()!,
            onChanged: (b) {
              AppHaptics.lightImpact();
              DataCache.setNeedFamilyFriendlyComments(b ? 1 : 0);
              setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption6_AppHaptics, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getNeedsHaptics()!,
            onChanged: (b) {
              AppHaptics.lightImpact();
              DataCache.setNeedsHaptics(b ? 1 : 0);
              setState(() {});
            },
          ),

          ListTile(
            title: Text(AppStrings.getLanguagePack().popup_case1_settingOption7_WeekOffset, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            trailing: Container(
              // Wider with a large system font, or the value between the buttons is unreadable.
              width: 120 * (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.4),
              decoration: BoxDecoration(color: AppColors.getTheme().textColor.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(AppRadius.medium)),
              child: Row(
                children: [
                  IconButton(
                    tooltip: AppStrings.getCurrentLangCode() == 'hu' ? 'Hét eltolás csökkentése' : 'Decrease week offset',
                    icon: Icon(Icons.remove, color: AppColors.getTheme().textColor, size: 18),
                    onPressed: () { AppHaptics.lightImpact(); HomePageState.settingsUserWeekOffsetAdd(-1); setState((){}); },
                  ),
                  Expanded(
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text(HomePageState.getUserWeekOffsetTextController().text.isEmpty ? _t("Autom.", "Auto") : HomePageState.getUserWeekOffsetTextController().text, maxLines: 1, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.bold))),
                  ),
                  IconButton(
                    tooltip: AppStrings.getCurrentLangCode() == 'hu' ? 'Hét eltolás növelése' : 'Increase week offset',
                    icon: Icon(Icons.add, color: AppColors.getTheme().textColor, size: 18),
                    onPressed: () { AppHaptics.lightImpact(); HomePageState.settingsUserWeekOffsetAdd(1); setState((){}); },
                  ),
                ],
              ),
            ),
          ),

          if(DataCache.isStateFunded())
            SwitchListTile(
              title: Text(_t('Fizetések fül megjelenítése', 'Show the payments tab'), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
              subtitle: Text(
                _t('Állami ösztöndíjasként alapból rejtve van, kivéve ha van befizetnivalód.',
                    'Hidden by default on a state scholarship, unless you have something to pay.'),
                style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
              ),
              activeThumbColor: AppColors.getTheme().secondary,
              value: DataCache.getAlwaysShowPayments(),
              onChanged: (b) async {
                AppHaptics.lightImpact();
                await DataCache.setAlwaysShowPayments(b);
                HomePageState.refreshTabs();
                if(mounted) setState(() {});
              },
            ),

          ListTile(
            title: Text(_t('Elrejtett órák', 'Hidden classes'), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(
              _t('Tárgyak óráinak elrejtése az órarendből, emlékeztetőkből és a widgetről.',
                  'Keep a subject\'s classes out of the timetable, reminders and widget.'),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            trailing: Icon(Icons.visibility_off_rounded, color: AppColors.getTheme().textColor.withValues(alpha: 0.6)),
            onTap: () {
              AppHaptics.lightImpact();
              Navigator.push(context, MaterialPageRoute(builder: (_) => const HiddenClassesPage()));
            },
          ),

          ListTile(
            title: Text(AppStrings.getLanguagePack().settings_ExportCalendar, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(
              AppStrings.getLanguagePack().settings_ExportCalendarDescription,
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            trailing: Icon(Icons.event_available_rounded, color: AppColors.getTheme().textColor.withValues(alpha: 0.6)),
            onTap: () {
              AppHaptics.lightImpact();
              _exportCalendar();
            },
          ),
          if (NativeCalendarSync.isSupported) ...[
            SwitchListTile(
              title: Text(
                _t('Automatikus Android naptár szinkron', 'Auto-sync to Android Calendar'),
                style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _t(
                  'Dedikált NHNK naptárban tartja az órákat, duplikálás nélkül cserélve a változásokat.',
                  'Maintains a dedicated NHNK calendar, updating changed or cancelled classes without duplicates.',
                ),
                style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
              ),
              activeThumbColor: AppColors.getTheme().secondary,
              value: DataCache.getNativeCalendarSyncEnabled(),
              onChanged: (b) async {
                AppHaptics.lightImpact();
                if (b) {
                  final granted = await NativeCalendarSync.requestPermission();
                  if (!granted) {
                    Fluttertoast.showToast(
                      msg: _t('Naptár jogosultság nélkül nem szinkronizálható.',
                          'Calendar permission is required for auto-sync.'),
                    );
                    return;
                  }
                  await DataCache.setNativeCalendarSyncEnabled(true);
                  await BackgroundWorker.sync();
                  final entries = await TimetableSync.savedEntries();
                  final stats = await NativeCalendarSync.sync(entries);
                  if (stats != null) {
                    Fluttertoast.showToast(
                      msg: _t(
                        'Szinkronizálva (+${stats.inserted}, ~${stats.updated}, -${stats.deleted})',
                        'Synced (+${stats.inserted}, ~${stats.updated}, -${stats.deleted})',
                      ),
                    );
                  }
                } else {
                  await DataCache.setNativeCalendarSyncEnabled(false);
                  await NativeCalendarSync.clear();
                  await BackgroundWorker.sync();
                }
                if (mounted) setState(() {});
              },
            ),
            if (DataCache.getNativeCalendarSyncEnabled())
              ListTile(
                title: Text(
                  _t('Szinkronizálás most', 'Sync calendar now'),
                  style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600, fontSize: 14),
                ),
                subtitle: Text(
                  DataCache.getNativeCalendarLastSyncAt() > 0
                      ? _t(
                          'Utolsó szinkron: ${DateTime.fromMillisecondsSinceEpoch(DataCache.getNativeCalendarLastSyncAt()).toLocal().toString().substring(0, 16)}',
                          'Last sync: ${DateTime.fromMillisecondsSinceEpoch(DataCache.getNativeCalendarLastSyncAt()).toLocal().toString().substring(0, 16)}',
                        )
                      : _t('Még nem szinkronizálva.', 'Not synced yet.'),
                  style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
                ),
                trailing: Icon(Icons.sync_rounded, color: AppColors.getTheme().secondary),
                onTap: () async {
                  AppHaptics.lightImpact();
                  final entries = await TimetableSync.savedEntries();
                  final stats = await NativeCalendarSync.sync(entries);
                  if (!mounted) return;
                  setState(() {});
                  if (stats != null) {
                    Fluttertoast.showToast(
                      msg: _t(
                        'Szinkron kész (+${stats.inserted}, ~${stats.updated}, -${stats.deleted})',
                        'Sync complete (+${stats.inserted}, ~${stats.updated}, -${stats.deleted})',
                      ),
                    );
                  }
                },
              ),
          ],
          SwitchListTile(
            title: Text(
              _t('Órarend megosztás gomb', 'Timetable share button'),
              style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _t(
                'PNG-export és közös lyukasóra QR-gomb megjelenítése az órarend tetején.',
                'Show the PNG export and common free-slot QR button on the timetable header.',
              ),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getShowTimetableShareButton(),
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setShowTimetableShareButton(b);
              HomePageState.refreshTabs();
              if (mounted) setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(
              _t('Félév tervező', 'Semester planner'),
              style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _t(
                'Tervező gomb a Tárgygráf fejlécében: tárgyválasztás és ütközésmentes órarend-változatok a következő félévre.',
                'Planner button on the Subject Graph header: pick subjects and get clash-free timetables for next term.',
              ),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getShowSemesterPlanner(),
            onChanged: (b) async {
              AppHaptics.lightImpact();
              await DataCache.setShowSemesterPlanner(b);
              if (mounted) setState(() {});
            },
          ),
          ListTile(
            title: Text(
              _t('Órarend megosztása / Közös lyukasóra', 'Share timetable / Common free slots'),
              style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _t(
                'Kép mentése vagy ütközés-összehasonlítás ismerősök kódjával.',
                'Export a clean weekly PNG card or compare free gaps offline.',
              ),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            trailing: Icon(Icons.qr_code_2_rounded, color: AppColors.getTheme().textColor.withValues(alpha: 0.6)),
            onTap: () async {
              AppHaptics.lightImpact();
              final nav = Navigator.of(context);
              // Offline, the saved "current week" can be an older one.
              final from = CalendarRequest.weekStartFor(1).millisecondsSinceEpoch;
              final to = CalendarRequest.weekEndFor(1).millisecondsSinceEpoch;
              final entries = [
                for (final e in await TimetableSync.savedEntries())
                  if (e.startEpoch >= from && e.startEpoch <= to) e,
              ];
              if (!mounted) return;
              if (entries.isEmpty) {
                Fluttertoast.showToast(
                    msg: _t('Nincs mentett óra erre a hétre.', 'No saved classes for this week.'));
                return;
              }
              nav.push(
                MaterialPageRoute(
                  builder: (_) => TimetableSharePage(
                    entries: entries,
                    weekStart: CalendarRequest.weekStartFor(1),
                  ),
                ),
              );
            },
          ),

          if (ClassSilence.isSupported) ...[
            SwitchListTile(
              title: Text(
                _t('Automatikus némítás órák alatt', 'Auto-silence during classes'),
                style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _t(
                  'Óra elején rezgésre vagy Ne zavarjanak módba vált, az óra végén visszaállítja az eredeti állapotot.',
                  'Switches to vibrate or Do Not Disturb during classes and restores your ringer afterwards.',
                ),
                style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
              ),
              activeThumbColor: AppColors.getTheme().secondary,
              value: DataCache.getClassSilenceEnabled(),
              onChanged: (b) async {
                AppHaptics.lightImpact();
                await DataCache.setClassSilenceEnabled(b);
                await _ensureExactAlarms(b);
                await ClassSilence.sync(await TimetableSync.savedEntries());
                await BackgroundWorker.sync();
                if (mounted) setState(() {});
              },
            ),
            if (DataCache.getClassSilenceEnabled())
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(_t('Rezgés', 'Vibrate')),
                      selected: DataCache.getClassSilenceMode() == 'vibrate',
                      onSelected: (_) async {
                        AppHaptics.lightImpact();
                        await DataCache.setClassSilenceMode('vibrate');
                        await ClassSilence.sync(await TimetableSync.savedEntries());
                        if (mounted) setState(() {});
                      },
                    ),
                    ChoiceChip(
                      label: Text(_t('Ne zavarjanak (DND)', 'Do Not Disturb')),
                      selected: DataCache.getClassSilenceMode() == 'dnd',
                      onSelected: (_) async {
                        AppHaptics.lightImpact();
                        await DataCache.setClassSilenceMode('dnd');
                        final hasAccess = await ClassSilence.hasPolicyAccess();
                        if (hasAccess) {
                          await ClassSilence.sync(await TimetableSync.savedEntries());
                        }
                        if (mounted) {
                          setState(() => _hasDndPolicyAccess = hasAccess);
                        }
                      },
                    ),
                  ],
                ),
              ),
            if (DataCache.getClassSilenceEnabled() &&
                DataCache.getClassSilenceMode() == 'dnd' &&
                !_hasDndPolicyAccess)
              ListTile(
                title: Text(
                  _t('Ne zavarjanak jogosultság szükséges', 'Do Not Disturb access needed'),
                  style: TextStyle(color: AppColors.getTheme().errorRed, fontWeight: FontWeight.w600, fontSize: 14),
                ),
                subtitle: Text(
                  _t(
                    'Koppints ide a Ne zavarjanak hozzáférés engedélyezéséhez, különben rezgésre vált.',
                    'Tap to grant Notification Policy access (falls back to vibrate without it).',
                  ),
                  style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 12),
                ),
                trailing: Icon(Icons.open_in_new_rounded, color: AppColors.getTheme().errorRed),
                onTap: () {
                  AppHaptics.lightImpact();
                  ClassSilence.openPolicyAccessSettings();
                },
              ),
          ],

          if (LiveClass.isSupported) ...[
            SwitchListTile(
              title: Text(
                _t('Aktuális óra értesítés', 'Live class notification'),
                style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _t(
                  'Néma, folyamatos értesítés az épp zajló óráról visszaszámlálással és a következő órával. Android 16-on élő frissítésként jelenik meg.',
                  'A silent ongoing notification for the class in progress, with a countdown and the next class. Shown as a Live Update on Android 16.',
                ),
                style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
              ),
              activeThumbColor: AppColors.getTheme().secondary,
              value: DataCache.getLiveClassNotificationEnabled(),
              onChanged: (b) async {
                AppHaptics.lightImpact();
                await DataCache.setLiveClassNotificationEnabled(b);
                await _ensureExactAlarms(b);
                if (b) AppNotifications.requestPermission();
                await LiveClass.sync(await TimetableSync.savedEntries());
                await BackgroundWorker.sync();
                if (mounted) setState(() {});
              },
            ),
            SwitchListTile(
              title: Text(
                _t('Következő óra csempe', 'Next class tile'),
                style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _t(
                  'Gyorsbeállítások csempe a következő órával. Koppintásra ki-be kapcsolja az órai némítást, ha az be van kapcsolva, különben megnyitja az appot.',
                  'A Quick Settings tile with your next class. Tapping it toggles class silence when that is on, otherwise it opens the app.',
                ),
                style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
              ),
              activeThumbColor: AppColors.getTheme().secondary,
              value: DataCache.getNextClassTileEnabled(),
              onChanged: (b) async {
                AppHaptics.lightImpact();
                await DataCache.setNextClassTileEnabled(b);
                await LiveClass.sync(await TimetableSync.savedEntries());
                await BackgroundWorker.sync();
                if (mounted) setState(() {});
              },
            ),
          ],

          ListTile(
            title: Text(
              _t('Helyi adatok mentése és visszaállítása', 'Backup & restore local data'),
              style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _t(
                'Saját ZH-k, fotók, egyéni óravégek, elrejtett órák és beállítások (.nhnk).',
                'Export or import manual ZHs, photos, custom end-times, hidden classes, and settings (.nhnk).',
              ),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            trailing: Icon(Icons.save_alt_rounded, color: AppColors.getTheme().textColor.withValues(alpha: 0.6)),
            onTap: () {
              AppHaptics.lightImpact();
              _showBackupSheet();
            },
          ),

          // --- 4. security ---
          _buildSectionHeader(_t("Biztonság", "Security"), Icons.lock_rounded),
          SwitchListTile(
            title: Text(
              _t("Biometrikus / PIN zárolás", "Biometric / PIN lock"),
              style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _t(
                "Ujjlenyomat, arcfelismerés vagy képernyőzár kérése az alkalmazás megnyitásakor",
                "Require fingerprint, face unlock or screen lock when opening the app",
              ),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            activeThumbColor: AppColors.getTheme().secondary,
            value: DataCache.getBiometricLockEnabled(),
            onChanged: (b) async {
              AppHaptics.lightImpact();
              if (!b) {
                final ok = await BiometricLock.authenticate();
                if (!ok) return;
              } else {
                BiometricLock.markSessionUnlocked();
              }
              await DataCache.setBiometricLockEnabled(b);
              if (mounted) setState(() {});
            },
          ),
          ListTile(
            title: Text(_t("2FA titkos kulcs", "Two-factor secret key"), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
            subtitle: Text(
              _hasTotpSecret
                  ? _t("Mentve - az app magától lép be, ha lejár a munkamenet",
                       "Saved - the app signs in by itself when the session expires")
                  : _t("Nincs mentve - újra belépéskor kézzel kell kódot megadni",
                       "Not saved - you will have to type a code when signing in again"),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            trailing: Icon(
              _hasTotpSecret ? Icons.verified_user_rounded : Icons.key_off_rounded,
              color: _hasTotpSecret ? AppColors.getTheme().secondary : AppColors.getTheme().textColor.withValues(alpha: 0.4),
            ),
            onTap: () {
              AppHaptics.lightImpact();
              _showTotpSecretDialog();
            },
          ),
          ListTile(
            title: Text(
              _t("2FA kódgenerátor", "2FA code generator"),
              style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _t(
                "Élő 6 jegyű kódok és QR-export webes Neptun belépéshez",
                "Live 6-digit codes and QR export for web Neptun sign-in",
              ),
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
            ),
            trailing: Icon(
              Icons.shield_outlined,
              color: AppColors.getTheme().secondary,
            ),
            onTap: () {
              AppHaptics.lightImpact();
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AuthenticatorPage()),
              ).then((_) {
                if (mounted) {
                  setState(() => _hasTotpSecret = DataCache.hasTotpSecret());
                }
              });
            },
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }
}