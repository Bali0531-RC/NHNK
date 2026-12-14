import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'mail_alert_ledger.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:home_widget/home_widget.dart';
import 'home_widgets.dart';
import 'platform_support.dart';
import 'startup_trace.dart';

Future<void> saveString(String key, String value) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setString(key, value);
}

Future<void> saveInt(String key, int value) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setInt(key, value);
}

Future<void> saveFloat(String key, double value) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setDouble(key, value);
}

Future<void> saveStringList(String key, List<String> value) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(key, value);
}

Future<String?> getString(String key) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return prefs.getString(key);
}

Future<int?> getInt(String key) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return prefs.getInt(key);
}

Future<double?> getFloat(String key) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return prefs.getDouble(key);
}

Future<List<String>?> getStringList(String key) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return prefs.getStringList(key);
}

class DataCache{
  static Future<void> dataWipe() async{
    try {
      await clearSecureData();
    } catch (_) {}
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.reload();
    await _instance._localWipe();
    await _clearWidget();
  }

  static Future<void> dataWipeNoKeep()async{
    try {
      await clearSecureData();
    } catch (_) {}
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.reload();
    await _clearWidget();
  }

  /// Complete nuclear wipe of all SharedPreferences, FlutterSecureStorage, and Android
  /// KeyStore aliases, returning the app to a fresh first-launch OOBE state.
  static Future<void> fullCleanReset() async {
    if (AppPlatform.isAndroid) {
      try {
        await _legacySecureChannel.invokeMethod<bool>('hardResetSecureStorage');
      } catch (_) {}
    }
    try {
      await _secureStorage.deleteAll();
    } catch (_) {}
    _instance._password = null;
    _instance._accessToken = null;
    _instance._refreshToken = null;
    _instance._sessionCookie = null;
    _instance._icsExportUrl = null;
    _instance._totpSecret = null;
    _totpSecretPresent = false;
    _secureRead = null;
    await MailAlertLedger.deleteAll();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.reload();
    await _instance._localWipe();
    _instance._hasLogin = false;
    _instance._hasAcceptedTerms = false;
    await _clearWidget();
  }

  /// True when SharedPreferences claims the user is logged in, but the secure
  /// credentials could not be decoded (e.g. after an unmigrated keystore or OEM
  /// cloud backup restore on reinstall).
  static Future<bool> isSessionCorrupted() async {
    if (!(getHasLogin() ?? false)) return false;
    if (getIsDemoAccount() ?? false) return false;
    if (getHasICSFile() ?? false) return false;
    await secureValues();
    final user = (getUsername() ?? '').trim();
    final pass = (_instance._password ?? '').trim();
    final url = (getInstituteUrl() ?? '').trim();
    if (user.isEmpty || url.isEmpty || pass.isEmpty) return true;
    return false;
  }

  static Future<void> _clearWidget() async{
    if(!AppPlatform.isAndroid) return;
    try {
      await HomeWidget.saveWidgetData<String>('calendar_snapshot', null);
      await HomeWidget.updateWidget(qualifiedAndroidName: 'hu.bali0531.nhnk.app.TodayWidgetProvider');
    } catch (_) {
      // A missing widget channel must not abort a logout.
    }
    await HomeWidgets.clear();
    // The live class payload went with the wipe; this makes the receiver drop the
    // notification, its alarms and the tile.
    try {
      await HomeWidget.updateWidget(qualifiedAndroidName: 'hu.bali0531.nhnk.app.LiveClassReceiver');
    } catch (_) {}
  }

  Future<void> _localWipe() async{
    _username = '';
    _password = '';
    _instituteUrl = '';
    _instituteFallbackUrls = [];
    _accessToken = '';
    _refreshToken = '';
    _sessionCookie = '';
    _icsExportUrl = '';
    _totpSecret = '';
    _hasNetwork = false;
    _hasLogin = false;
    _hasCachedCalendar = false;
    _hasCachedMarkbook = false;
    _hasCachedPayments = false;
    _hasCachedFirstWeekEpoch = false;
    _hasCachedPeriods = false;
    _hasCachedMail = false;
    _isModernApi = false;
    _firstweekOfSemesterEpoch = 0;
    _isDemoAccount = false;
    _icsLocationPath = '';
    _icsIsUploaded = false;
    await setNeedFamilyFriendlyComments(_persistentSetting_familyFriendlyLoadingComments! ? 1 : 0);
    await setNeedExamNotifications(_persistentSetting_showExamNotifications! ? 1 : 0);
    await setNeedClassNotifications(_persistentSetting_showClassNotifications! ? 1 : 0);
    await setNeedPaymentsNotifications(_persistentSetting_showPaymentsNotifications! ? 1 : 0);
    await setNeedPeriodsNotifications(_persistentSetting_showPeriodsNotifications! ? 1 : 0);
    await setClassReminderMinutes(_persistentSetting_classReminderMinutes);
    await setAlwaysShowPayments(_persistentSetting_alwaysShowPayments);
    await setBiometricLockEnabled(_persistentSetting_biometricLock);
    await setShowTimetableShareButton(_persistentSetting_showTimetableShareButton);
    await setShowSemesterPlanner(_persistentSetting_showSemesterPlanner);
    await setClassSilenceEnabled(_persistentSetting_classSilenceEnabled);
    await setClassSilenceMode(_persistentSetting_classSilenceMode);
    await setNativeCalendarSyncEnabled(_persistentSetting_nativeCalendarSyncEnabled);
    await setNativeCalendarLastSyncAt(0);
    await setLiveClassNotificationEnabled(_persistentSetting_liveClassNotificationEnabled);
    await setNextClassTileEnabled(_persistentSetting_nextClassTileEnabled);
    _financialStatus = '';
    await setUserWeekOffset(_persistentSetting_weekOffset!);
    await setUserSelectedLanguage(_persistentSetting_userSelectedLanguage!);
    await setNeedsHaptics(_persistentSetting_needBetterHaptics! ? 1 : 0);
    await setIsInstalledFromGPlay(_permanentConfiguration_isInstalledFromGooglePlay!);
    await setFirstUsedEpoch(_permanentConfiguration_firstUsedEpoch);
    await setHasShownRatePrompt(_permanentConfiguration_hasShownRatePrompt);
    await setDownloadedSupportedLanguages(_languageJsonSupportedLangs);
    await setDownloadedSupportedLanguagesData(_languageJsonBatch);
    await setPreferredAppTheme(_themePreference!);
    await setAllDownloadedAppThemes(_themesJsonBatch);
    await setLiquidGlass(_liquidGlass);
  }

  static final DataCache _instance = DataCache();

  late String? _username = '';
  late String? _password = '';
  late String? _instituteUrl = '';
  List<String> _instituteFallbackUrls = [];
  late String? _accessToken = ''; //new systems token query
  late String? _refreshToken = '';
  late String? _sessionCookie = '';
  late String? _icsExportUrl = '';
  late String? _totpSecret = '';
  late bool _hasNetwork = false;
  late bool? _hasLogin = false;
  late bool? _hasCachedCalendar = false;
  late bool? _hasCachedMarkbook = false;
  late bool? _hasCachedPayments = false;
  late bool? _hasCachedPeriods = false;
  late bool? _hasCachedMail = false;
  late bool? _hasCachedFirstWeekEpoch = false;
  late int? _firstweekOfSemesterEpoch = 0;
  late bool? _isDemoAccount = false;

  bool _isModernApi = false;

  static bool getIsModernApi() {
    return _instance._isModernApi;
  }

  static Future<void> setIsModernApi(bool value) async {
    _instance._isModernApi = value;
    await saveInt('IsModernApi', value ? 1 : 0);
  }

  Future<void> saveBool(String key, bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<bool?> getBool(String key) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getBool(key);
  }
  static double getFontScale() {
    return _prefs?.getDouble('FontScale') ?? 1.0;
  }

  static Future<void> setFontScale(double scale) async {
    await _prefs?.setDouble('FontScale', scale);
  }

  /// 0 means the student has not told us how long their programme is.
  static int getDegreeCreditTarget() {
    return _prefs?.getInt('DegreeCreditTarget') ?? 0;
  }

  static Future<void> setDegreeCreditTarget(int credits) async {
    await _prefs?.setInt('DegreeCreditTarget', credits);
  }

  /// The requirement as Neptun reports it, kept so the ring still draws offline.
  /// 0 means we have never had an answer from the server.
  static int getServerDegreeCreditTarget() {
    return _prefs?.getInt('DegreeCreditTargetServer') ?? 0;
  }

  static Future<void> setServerDegreeCreditTarget(int credits) async {
    await _prefs?.setInt('DegreeCreditTargetServer', credits);
  }

  late bool? _persistentSetting_familyFriendlyLoadingComments = false;
  late bool? _persistentSetting_showExamNotifications = true;
  late bool? _persistentSetting_showClassNotifications = true;
  late bool? _persistentSetting_showGradeNotifications = true;
  late bool? _persistentSetting_showMailNotifications = true;
  /// Background check of watched exam dates (seat freed / new date); only works when a watch exists.
  late bool _persistentSetting_examSeatWatch = true;
  late bool? _persistentSetting_showOfferedGradeNotifications = true;
  late bool _hasAcceptedTerms = false;
  /// Minutes between background grade checks; 0 disables it.
  late int _persistentSetting_backgroundGradeCheckMinutes = 60;
  /// Funding form for the current term as Neptun words it, empty until fetched.
  late String _financialStatus = '';
  late bool _persistentSetting_alwaysShowPayments = false;
  late bool _persistentSetting_biometricLock = true;
  late bool _persistentSetting_showTimetableShareButton = true;
  late bool _persistentSetting_showSemesterPlanner = true;
  late bool _persistentSetting_classSilenceEnabled = false;
  late String _persistentSetting_classSilenceMode = 'vibrate';
  late bool _persistentSetting_nativeCalendarSyncEnabled = false;
  late bool _persistentSetting_liveClassNotificationEnabled = false;
  late bool _persistentSetting_nextClassTileEnabled = false;
  late int _nativeCalendarLastSyncAt = 0;
  /// Minutes before a class that get a reminder; 0 is the start itself.
  late List<int> _persistentSetting_classReminderMinutes = [10, 0];
  late bool? _persistentSetting_showPaymentsNotifications = true;
  late bool? _persistentSetting_showPeriodsNotifications = true;
  late int? _persistentSetting_weekOffset = 0;
  late bool? _persistentSetting_needBetterHaptics = true;
  late int? _persistentSetting_userSelectedLanguage = -1;

  late int? _permanentConfiguration_isInstalledFromGooglePlay = 0;
  late int _permanentConfiguration_firstUsedEpoch = 0;
  late bool _permanentConfiguration_hasShownRatePrompt = false;



  late List<String> _languageJsonSupportedLangs = [];
  late List<String> _languageJsonBatch = [];

  late String? _themePreference = '';
  bool _liquidGlass = false;
  late List<String> _themesJsonBatch = [];

  late String? _icsLocationPath = '';
  late bool? _icsIsUploaded = false;

  static Future<void> loadData() async{return _instance._loadData();}

  Future<void> _loadData() async{
    int? tmp;

    _username = await getString('Username');
    _instituteUrl = await getString('URL');
    _instituteFallbackUrls = await getStringList('URL_Fallbacks') ?? [];

    // The secure values are deliberately not awaited here. Reading them costs a
    // KeyStore init that used to be 128 ms of a 251 ms cold start, and nothing on
    // the way to a cached timetable needs a credential. prewarmSecureStorage() has
    // already started it from main(); the async getters wait on it.
    prewarmSecureStorage();
    _totpSecretPresent = (await getInt('SECURE_HasTotpSecret') ?? 0) != 0;

    tmp = await getInt('IsModernApi');
    _isModernApi = tmp != null && tmp != 0;

    tmp = await getInt('HasLogin');
    _hasLogin = tmp != null && tmp != 0;

    tmp = await getInt('HasAcceptedTerms');
    _hasAcceptedTerms = tmp != null && tmp != 0;

    tmp = await getInt('HasCachedCalendar');
    _hasCachedCalendar = tmp != null && tmp != 0;

    tmp = await getInt('HasCachedMarkbook');
    _hasCachedMarkbook = tmp != null && tmp != 0;

    tmp = await getInt('HasCachedPayments');
    _hasCachedPayments = tmp != null && tmp != 0;

    tmp = await getInt('HasCachedPeriods');
    _hasCachedPeriods = tmp != null && tmp != 0;

    tmp = await getInt('HasCachedMail');
    _hasCachedMail = tmp != null && tmp != 0;

    // checkConnectivity returns a List since connectivity_plus 4; comparing the list
    // itself to ConnectivityResult.none is always true, which left the app permanently
    // believing it was online.
    _hasNetwork = _isOnline(await Connectivity().checkConnectivity());
    Connectivity().onConnectivityChanged.listen((event) {
      _hasNetwork = _isOnline(event);
    });

    tmp = await getInt('HasCachedFirstWeekEpoch');
    _hasCachedFirstWeekEpoch = tmp != null && tmp != 0;

    tmp = await getInt('FirstWeekOfSemesterEpoch');
    _firstweekOfSemesterEpoch = tmp ?? 0;

    tmp = await getInt('IsDemoAccount');
    _isDemoAccount = tmp != null && tmp != 0;

    final prefs = await SharedPreferences.getInstance();
    // _prefs was declared but never assigned, so getFontScale() always answered 1.0
    // and setFontScale() wrote into a null. The font size slider did nothing at all.
    _prefs = prefs;
    _displayClasses = prefs.getBool('CALENDAR_DisplayClasses') ?? true;
    _displayExams = prefs.getBool('CALENDAR_DisplayExams') ?? true;
    _displayPeriods = prefs.getBool('CALENDAR_DisplayPeriods') ?? true;

    tmp = await getInt('SETTING_IsFamilyFriendlyLoading');
    _persistentSetting_familyFriendlyLoadingComments = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_familyFriendlyLoadingComments = false;  // this is the default value
    }

    tmp = await getInt('SETTING_IsNeedExamNotifications');
    _persistentSetting_showExamNotifications = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_showExamNotifications = true;  // this is the default value, not false
    }

    tmp = await getInt('SETTING_IsNeedClassNotifications');
    _persistentSetting_showClassNotifications = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_showClassNotifications = true;  // this is the default value, not false
    }

    tmp = await getInt('SETTING_IsNeedGradeNotifications');
    _persistentSetting_showGradeNotifications = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_showGradeNotifications = true;
    }

    tmp = await getInt('SETTING_IsNeedOfferedGradeNotifications');
    _persistentSetting_showOfferedGradeNotifications = tmp == null || tmp != 0;

    tmp = await getInt('SETTING_IsNeedMailNotifications');
    _persistentSetting_showMailNotifications = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_showMailNotifications = true;
    }

    _persistentSetting_examSeatWatch = (await getInt('SETTING_ExamSeatWatch') ?? 1) != 0;
    _persistentSetting_backgroundGradeCheckMinutes = await getInt('SETTING_BackgroundGradeCheckMinutes') ?? 60;
    _financialStatus = await getString('FinancialStatus') ?? '';
    _persistentSetting_alwaysShowPayments = (await getInt('SETTING_AlwaysShowPayments') ?? 0) != 0;
    _persistentSetting_biometricLock = (await getInt('SETTING_BiometricLock') ?? 1) != 0;
    _persistentSetting_showTimetableShareButton =
        (await getInt('SETTING_ShowTimetableShareButton') ?? 1) != 0;
    _persistentSetting_showSemesterPlanner =
        (await getInt('SETTING_ShowSemesterPlanner') ?? 1) != 0;
    _persistentSetting_classSilenceEnabled =
        (await getInt('SETTING_ClassSilenceEnabled') ?? 0) != 0;
    _persistentSetting_classSilenceMode =
        await getString('SETTING_ClassSilenceMode') ?? 'vibrate';
    _persistentSetting_nativeCalendarSyncEnabled =
        (await getInt('SETTING_NativeCalendarSyncEnabled') ?? 0) != 0;
    _nativeCalendarLastSyncAt = await getInt('NativeCalendarLastSyncAt') ?? 0;
    _persistentSetting_liveClassNotificationEnabled =
        (await getInt('SETTING_LiveClassNotification') ?? 0) != 0;
    _persistentSetting_nextClassTileEnabled =
        (await getInt('SETTING_NextClassTile') ?? 0) != 0;

    final reminders = await getString('SETTING_ClassReminderMinutes');
    if(reminders != null){
      _persistentSetting_classReminderMinutes = reminders.split(',').map(int.tryParse).whereType<int>().toList();
    }

    tmp = await getInt('SETTING_IsNeedPaymentsNotifications');
    _persistentSetting_showPaymentsNotifications = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_showPaymentsNotifications = true;  // this is the default value, not false
    }

    tmp = await getInt('SETTING_IsNeedPeriodsNotifications');
    _persistentSetting_showPeriodsNotifications = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_showPeriodsNotifications = true;  // this is the default value, not false
    }

    tmp = await getInt('SETTING_NeedHaptics');
    _persistentSetting_needBetterHaptics = tmp != null && tmp != 0;
    if(tmp == null){
      _persistentSetting_needBetterHaptics = true;
    }

    tmp = await getInt('SETTING_UserWeekOffset');
    _persistentSetting_weekOffset = tmp ?? 0;

    tmp = await getInt('SETTING_UserSelectedLanguage');
    _persistentSetting_userSelectedLanguage = tmp ?? -1;

    tmp = await getInt('CONFIG_IsInstalledFromGPlay');
    _permanentConfiguration_isInstalledFromGooglePlay = tmp ?? 0;

    tmp = await getInt('CONFIG_FirstUsedEpoch');
    if (tmp == null || tmp <= 0) {
      _permanentConfiguration_firstUsedEpoch = DateTime.now().millisecondsSinceEpoch;
      await saveInt('CONFIG_FirstUsedEpoch', _permanentConfiguration_firstUsedEpoch);
    } else {
      _permanentConfiguration_firstUsedEpoch = tmp;
    }

    tmp = await getInt('CONFIG_HasShownRatePrompt');
    _permanentConfiguration_hasShownRatePrompt = tmp != null && tmp != 0;


    _languageJsonSupportedLangs = await getStringList('LANGUAGE_DownloadedSupportedLangs') ?? [];
    _languageJsonBatch = await getStringList('LANGUAGE_DownloadedLanguagesJsonBatch') ?? [];

    _icsLocationPath = await getString('ICS_FileLocation') ?? '';

    tmp = await getInt('ICS_HasIcsUpload');
    _icsIsUploaded = tmp != null && tmp != 0;
  }

  static Future<void> loadThemeOnly()async{
    _instance._themePreference = await getString('THEME_AppTheme') ?? 'Dark';
    _instance._themesJsonBatch = await getStringList('THEME_ThemesJsonBatch') ?? [];
    final prefs = await SharedPreferences.getInstance();
    _instance._liquidGlass = prefs.getBool('THEME_LiquidGlass') ?? false;
  }

  static Future<Map<String, String>>? _secureRead;

  /// Starts the KeyStore work early.
  ///
  /// Startup deliberately does not wait for this. The timetable is drawn from the
  /// SharedPreferences cache, which needs no credentials, and everything that does
  /// need one goes through an async getter that awaits this future.
  static void prewarmSecureStorage(){
    _secureRead ??= _loadSecure();
  }

  static Future<Map<String, String>> secureValues(){
    return _secureRead ??= _loadSecure();
  }

  static Future<Map<String, String>> _loadSecure() async{
    final values = await _readAllSecure();

    _instance._password = values['neptun_password'];
    _instance._accessToken = values['neptun_jwt_token'];
    _instance._refreshToken = values['neptun_refresh_token'];
    _instance._sessionCookie = values['neptun_session_cookie'];
    _instance._icsExportUrl = values['neptun_ics_url'];
    _instance._totpSecret = values['neptun_totp_secret'];

    // Installs older than the secure storage migration kept these in plain prefs.
    if(_instance._password == null){
      final legacy = await getString('Password');
      if(legacy != null && legacy.isNotEmpty){
        _instance._password = legacy;
        await _secureStorage.write(key: 'neptun_password', value: legacy);
      }
      if (legacy != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('Password');
      }
    }
    if(_instance._accessToken == null){
      final legacy = await getString('AccessToken');
      if(legacy != null && legacy.isNotEmpty){
        _instance._accessToken = legacy;
        await _secureStorage.write(key: 'neptun_jwt_token', value: legacy);
      }
      if (legacy != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('AccessToken');
      }
    }

    await _rememberTotpPresence((_instance._totpSecret ?? '').isNotEmpty);
    StartupTrace.mark('secure storage ready');
    return values;
  }

  static const MethodChannel _legacySecureChannel =
      MethodChannel('hu.bali0531.nhnk/biometrics');

  /// Migrates credentials written by flutter_secure_storage v9 (RSA/ECB/PKCS1Padding +
  /// AES/CBC/PKCS7Padding) into v11 (RSA_OAEP + AES_GCM). v11 removed the v9 cipher
  /// classes, so MainActivity decrypts any leftover v9 entries and hands them back to
  /// be re-encrypted with v11.
  static Future<Map<String, String>> _migrateLegacyV9SecureStorage() async {
    if (!AppPlatform.isAndroid) return const {};
    try {
      final raw = await _legacySecureChannel
          .invokeMethod<Map<Object?, Object?>>('readLegacySecureStorage');
      if (raw == null || raw.isEmpty) return const {};
      final migrated = <String, String>{};
      for (final entry in raw.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k is String && v is String && k.isNotEmpty) {
          migrated[k] = v;
          try {
            await _secureStorage.write(key: k, value: v);
          } catch (_) {}
        }
      }
      if (migrated.isNotEmpty) {
        await _legacySecureChannel.invokeMethod<bool>('clearLegacySecureStorage');
      }
      return migrated;
    } catch (_) {
      return const {};
    }
  }

  static Future<Map<String, String>> _readAllSecure() async{
    final migrated = await _migrateLegacyV9SecureStorage();
    try{
      final all = await _secureStorage.readAll();
      return {...migrated, ...all};
    }
    catch(_){
      // A single undecryptable entry makes readAll throw, which would sign everyone
      // out. Fall back to per-key reads so the survivors still load.
      const keys = [
        'neptun_password',
        'neptun_jwt_token',
        'neptun_refresh_token',
        'neptun_session_cookie',
        'neptun_ics_url',
        'neptun_totp_secret',
      ];
      final out = <String, String>{...migrated};
      for(final key in keys){
        try{
          final value = await _secureStorage.read(key: key);
          if(value != null) out[key] = value;
        }
        catch(_){ }
      }
      if (out.isEmpty && AppPlatform.isAndroid) {
        try {
          await _legacySecureChannel.invokeMethod<bool>('hardResetSecureStorage');
        } catch (_) {}
      }
      return out;
    }
  }

  static Future<void> _safeWriteSecure(String key, String? value) async {
    try {
      if (value == null) {
        await _secureStorage.delete(key: key);
      } else {
        await _secureStorage.write(key: key, value: value);
      }
    } catch (_) {
      if (AppPlatform.isAndroid) {
        try {
          await _legacySecureChannel.invokeMethod<bool>('hardResetSecureStorage');
          if (value != null) {
            await _secureStorage.write(key: key, value: value);
          }
        } catch (_) {}
      }
    }
  }

  /// For lib/accounts.dart: saved accounts live in the same encrypted store as the
  /// active login, and go with it on logout.
  static Future<String?> readSecure(String key) => _safeReadSecure(key);
  static Future<void> writeSecure(String key, String? value) => _safeWriteSecure(key, value);

  static Future<String?> _safeReadSecure(String key) async {
    try {
      return await _secureStorage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  static bool _totpSecretPresent = false;

  /// Whether a 2FA secret is stored, without reading the secret itself.
  ///
  /// The login popup and the settings row only need to know one exists. Asking for
  /// the value would put a KeyStore read on the widget build path, and the secret
  /// has no business being in a widget tree in the first place.
  static bool hasTotpSecret() => _totpSecretPresent;

  static Future<void> _rememberTotpPresence(bool present) async{
    _totpSecretPresent = present;
    await saveInt('SECURE_HasTotpSecret', present ? 1 : 0);
  }

  static String? getUsername(){return _instance._username;}
  static Future<void> setUsername(String? value) async{
    _instance._username = value;
    await saveString('Username', value.toString());
  }

  // A sima dolgoknak (pl. beállítások, isModernApi, stb.) marad a SharedPreferences
  static SharedPreferences? _prefs;

  // A kritikus dolgoknak (jelszó, token) létrehozzuk a Secure Storage-ot
  static const _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      resetOnError: true,
      migrateOnAlgorithmChange: false,
      migrateWithBackup: false,
    ),
  );
  // PASSWORD HANDLING:



// SZINKRON GETTER! Így a többi fájl nem fog pirosodni,
  // mert azonnal a memóriából kapják meg az adatot.
  /// Awaits the KeyStore read rather than returning a null that would silently
  /// authenticate as nobody.
  static Future<String?> getPassword() async {
    await secureValues();
    return _instance._password;
  }

  // ASZINKRON SETTER (Ide mentjük el biztonságosan)
  static Future<void> setPassword(String? password) async {
    await secureValues(); // so a late-resolving read cannot clobber this
    _instance._password = password; // Frissítjük a memóriában is
    await _safeWriteSecure('neptun_password', password);
  }

  static String? getInstituteUrl(){return _instance._instituteUrl;}

  static Future<void> setInstituteUrl(String? value) async{
    _instance._instituteUrl = value;
    await saveString('URL', value.toString());
  }

  /// Alternate hosts for the same institute, used when the primary stops responding.
  static List<String> getInstituteFallbackUrls(){return _instance._instituteFallbackUrls;}

  static Future<void> setInstituteFallbackUrls(List<String>? value) async{
    _instance._instituteFallbackUrls = value ?? [];
    await saveStringList('URL_Fallbacks', _instance._instituteFallbackUrls);
  }


// ASZINKRON SETTER
  static Future<void> setAccessToken(String? token) async {
    await secureValues();
    _instance._accessToken = token; // Frissítjük a memóriában
    await _safeWriteSecure('neptun_jwt_token', token);
  }

  static Future<String?> getAccessToken() async {
    await secureValues();
    return _instance._accessToken;
  }

  static Future<String?> getRefreshToken() async {
    await secureValues();
    return _instance._refreshToken;
  }

  static Future<void> setRefreshToken(String? token) async {
    await secureValues();
    _instance._refreshToken = token;
    await _safeWriteSecure('neptun_refresh_token', token);
  }

  /// Full "name=value" pair; GetNewTokens rejects the request without it.
  static Future<String?> getSessionCookie() async {
    await secureValues();
    return _instance._sessionCookie;
  }

  static Future<void> setSessionCookie(String? cookie) async {
    await secureValues();
    _instance._sessionCookie = cookie;
    await _safeWriteSecure('neptun_session_cookie', cookie);
  }

  /// Self-authenticating timetable export link, so the calendar survives session loss.
  static Future<String?> getIcsExportUrl() async {
    await secureValues();
    return _instance._icsExportUrl;
  }

  static Future<void> setIcsExportUrl(String? url) async {
    await secureValues();
    _instance._icsExportUrl = url;
    await _safeWriteSecure('neptun_ics_url', url);
  }

  /// Opt-in: lets the app answer the 2FA prompt itself instead of asking on every re-login.
  static Future<String?> getTotpSecret() async {
    await secureValues();
    return _instance._totpSecret;
  }

  static Future<void> setTotpSecret(String? secret) async {
    await secureValues();
    _instance._totpSecret = secret;
    await _safeWriteSecure('neptun_totp_secret', secret);
    await _rememberTotpPresence((secret ?? '').isNotEmpty);
  }

  static Future<String?> getDeviceCookie(String username) async {
    return await _safeReadSecure('devicecookie_${username.toUpperCase()}');
  }
  static Future<void> setDeviceCookie(String username, String? cookieValue) async {
    await _safeWriteSecure('devicecookie_${username.toUpperCase()}', cookieValue);
  }

// --- SECURE DATA clear ---
  static Future<void> clearSecureData() async {
    await secureValues(); // otherwise an in-flight read repopulates what we just wiped
    _instance._password = null;
    _instance._accessToken = null;
    _instance._refreshToken = null;
    _instance._sessionCookie = null;
    _instance._icsExportUrl = null;
    _instance._totpSecret = null;
    if (AppPlatform.isAndroid) {
      try {
        await _legacySecureChannel.invokeMethod<bool>('hardResetSecureStorage');
      } catch (_) {}
    }
    try {
      await _secureStorage.deleteAll();
    } catch (_) {}
    await _rememberTotpPresence(false);
  }

  static bool getHasNetwork(){return _instance._hasNetwork;}

  static bool getHasAcceptedTerms(){return _instance._hasAcceptedTerms;}
  static Future<void> setHasAcceptedTerms(int? value) async{
    _instance._hasAcceptedTerms = value != null && value != 0;
    await saveInt('HasAcceptedTerms', value ?? 0);
  }

  static bool isOnline(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  static bool _isOnline(List<ConnectivityResult> results) => isOnline(results);

  static bool? getHasLogin(){return _instance._hasLogin;}
  static Future<void> setHasLogin(int? value) async {
    _instance._hasLogin = value != null && value != 0;
    await saveInt('HasLogin', value ?? 0);
  }

  static bool? getHasCachedCalendar(){return _instance._hasCachedCalendar;}
  static Future<void> setHasCachedCalendar(int? value) async {
    _instance._hasCachedCalendar = value != null && value != 0;
    await saveInt('HasCachedCalendar', value ?? 0);
  }

  static bool? getHasCachedMarkbook(){return _instance._hasCachedMarkbook;}
  static Future<void> setHasCachedMarkbook(int? value) async {
    _instance._hasCachedMarkbook = value != null && value != 0;
    await saveInt('HasCachedMarkbook', value ?? 0);
  }

  static bool? getHasCachedPayments(){return _instance._hasCachedPayments;}
  static Future<void> setHasCachedPayments(int? value) async{
    _instance._hasCachedPayments = value != null && value != 0;
    await saveInt('HasCachedPayments', value ?? 0);
  }

  static bool? getHasCachedPeriods(){return _instance._hasCachedPeriods;}
  static Future<void> setHasCachedPeriods(int? value) async{
    _instance._hasCachedPeriods = value != null && value != 0;
    await saveInt('HasCachedPeriods', value ?? 0);
  }

  static bool? getHasCachedMail(){return _instance._hasCachedMail;}
  static Future<void> setHasCachedMail(int? value) async{
    _instance._hasCachedMail = value != null && value != 0;
    await saveInt('HasCachedMail', value ?? 0);
  }

  static bool? getHasCachedFirstWeekEpoch(){return _instance._hasCachedFirstWeekEpoch;}
  static Future<void> setHasCachedFirstWeekEpoch(int? value) async{
    _instance._hasCachedFirstWeekEpoch = value != null && value != 0;
    await saveInt('HasCachedFirstWeekEpoch', value ?? 0);
  }

  static int? getFirstWeekEpoch(){return _instance._firstweekOfSemesterEpoch;}
  static Future<void> setFirstWeekEpoch(int? value) async{
    _instance._firstweekOfSemesterEpoch = value ?? 0;
    await saveInt('FirstWeekOfSemesterEpoch', value ?? 0);
  }

  static bool? getIsDemoAccount(){return _instance._isDemoAccount;}
  static Future<void> setIsDemoAccount(int? value) async{
    _instance._isDemoAccount = value != null && value != 0;
    await saveInt('IsDemoAccount', value ?? 0);
  }

  static bool? getNeedFamilyFriendlyComments(){return _instance._persistentSetting_familyFriendlyLoadingComments;}
  static Future<void> setNeedFamilyFriendlyComments(int? value) async{
    _instance._persistentSetting_familyFriendlyLoadingComments = value != null && value != 0;
    await saveInt('SETTING_IsFamilyFriendlyLoading', value ?? 0);
  }

  static bool? getNeedExamNotifications(){return _instance._persistentSetting_showExamNotifications;}
  static Future<void> setNeedExamNotifications(int? value) async{
    _instance._persistentSetting_showExamNotifications = value != null && value != 0;
    await saveInt('SETTING_IsNeedExamNotifications', value ?? 1);
  }

  static bool? getNeedClassNotifications(){return _instance._persistentSetting_showClassNotifications;}
  static Future<void> setNeedClassNotifications(int? value) async{
    _instance._persistentSetting_showClassNotifications = value != null && value != 0;
    await saveInt('SETTING_IsNeedClassNotifications', value ?? 1);
  }

  static bool? getNeedGradeNotifications(){return _instance._persistentSetting_showGradeNotifications;}
  static Future<void> setNeedGradeNotifications(int? value) async{
    _instance._persistentSetting_showGradeNotifications = value != null && value != 0;
    await saveInt('SETTING_IsNeedGradeNotifications', value ?? 1);
  }

  static bool? getNeedOfferedGradeNotifications(){return _instance._persistentSetting_showOfferedGradeNotifications;}
  static Future<void> setNeedOfferedGradeNotifications(int? value) async{
    _instance._persistentSetting_showOfferedGradeNotifications = value != null && value != 0;
    await saveInt('SETTING_IsNeedOfferedGradeNotifications', value ?? 1);
  }

  static bool? getNeedMailNotifications(){return _instance._persistentSetting_showMailNotifications;}
  static Future<void> setNeedMailNotifications(int? value) async{
    _instance._persistentSetting_showMailNotifications = value != null && value != 0;
    await saveInt('SETTING_IsNeedMailNotifications', value ?? 1);
  }

  static bool getExamSeatWatch(){return _instance._persistentSetting_examSeatWatch;}
  static Future<void> setExamSeatWatch(bool value) async{
    _instance._persistentSetting_examSeatWatch = value;
    await saveInt('SETTING_ExamSeatWatch', value ? 1 : 0);
  }

  static int getBackgroundGradeCheckMinutes(){return _instance._persistentSetting_backgroundGradeCheckMinutes;}
  static Future<void> setBackgroundGradeCheckMinutes(int value) async{
    _instance._persistentSetting_backgroundGradeCheckMinutes = value;
    await saveInt('SETTING_BackgroundGradeCheckMinutes', value);
  }

  static String getFinancialStatus(){return _instance._financialStatus;}
  static Future<void> setFinancialStatus(String value) async{
    _instance._financialStatus = value;
    await saveString('FinancialStatus', value);
    await saveInt('FinancialStatusTime', DateTime.now().millisecondsSinceEpoch);
  }

  /// Fully state-funded students pay no tuition, so only "Állami ösztöndíjas" counts;
  /// partial ("részösztöndíjas") and self-funded students still pay.
  static bool isStateFunded(){
    final status = _instance._financialStatus.toLowerCase();
    return status.contains('állami') && status.contains('ösztöndíjas') && !status.contains('rész');
  }

  static bool getAlwaysShowPayments(){return _instance._persistentSetting_alwaysShowPayments;}
  static Future<void> setAlwaysShowPayments(bool value) async{
    _instance._persistentSetting_alwaysShowPayments = value;
    await saveInt('SETTING_AlwaysShowPayments', value ? 1 : 0);
  }

  static bool getBiometricLockEnabled(){return _instance._persistentSetting_biometricLock;}
  static Future<void> setBiometricLockEnabled(bool value) async{
    _instance._persistentSetting_biometricLock = value;
    await saveInt('SETTING_BiometricLock', value ? 1 : 0);
  }

  static bool getShowTimetableShareButton(){return _instance._persistentSetting_showTimetableShareButton;}
  static Future<void> setShowTimetableShareButton(bool value) async{
    _instance._persistentSetting_showTimetableShareButton = value;
    await saveInt('SETTING_ShowTimetableShareButton', value ? 1 : 0);
  }

  static bool getShowSemesterPlanner(){return _instance._persistentSetting_showSemesterPlanner;}
  static Future<void> setShowSemesterPlanner(bool value) async{
    _instance._persistentSetting_showSemesterPlanner = value;
    await saveInt('SETTING_ShowSemesterPlanner', value ? 1 : 0);
  }

  static bool getClassSilenceEnabled(){return _instance._persistentSetting_classSilenceEnabled;}
  static Future<void> setClassSilenceEnabled(bool value) async{
    _instance._persistentSetting_classSilenceEnabled = value;
    await saveInt('SETTING_ClassSilenceEnabled', value ? 1 : 0);
  }

  static String getClassSilenceMode(){return _instance._persistentSetting_classSilenceMode;}
  static Future<void> setClassSilenceMode(String value) async{
    final normalized = value == 'dnd' ? 'dnd' : 'vibrate';
    _instance._persistentSetting_classSilenceMode = normalized;
    await saveString('SETTING_ClassSilenceMode', normalized);
  }

  static bool getNativeCalendarSyncEnabled(){return _instance._persistentSetting_nativeCalendarSyncEnabled;}
  static Future<void> setNativeCalendarSyncEnabled(bool value) async{
    _instance._persistentSetting_nativeCalendarSyncEnabled = value;
    await saveInt('SETTING_NativeCalendarSyncEnabled', value ? 1 : 0);
  }

  static bool getLiveClassNotificationEnabled(){return _instance._persistentSetting_liveClassNotificationEnabled;}
  static Future<void> setLiveClassNotificationEnabled(bool value) async{
    _instance._persistentSetting_liveClassNotificationEnabled = value;
    await saveInt('SETTING_LiveClassNotification', value ? 1 : 0);
  }

  static bool getNextClassTileEnabled(){return _instance._persistentSetting_nextClassTileEnabled;}
  static Future<void> setNextClassTileEnabled(bool value) async{
    _instance._persistentSetting_nextClassTileEnabled = value;
    await saveInt('SETTING_NextClassTile', value ? 1 : 0);
  }

  static int getNativeCalendarLastSyncAt(){return _instance._nativeCalendarLastSyncAt;}
  static Future<void> setNativeCalendarLastSyncAt(int epochMs) async{
    _instance._nativeCalendarLastSyncAt = epochMs;
    await saveInt('NativeCalendarLastSyncAt', epochMs);
  }

  static List<int> getClassReminderMinutes(){return List.of(_instance._persistentSetting_classReminderMinutes);}
  static Future<void> setClassReminderMinutes(List<int> value) async{
    final sorted = value.toSet().toList()..sort((a, b) => b.compareTo(a));
    _instance._persistentSetting_classReminderMinutes = sorted;
    await saveString('SETTING_ClassReminderMinutes', sorted.join(','));
  }

  static bool? getNeedPaymentsNotifications(){return _instance._persistentSetting_showPaymentsNotifications;}
  static Future<void> setNeedPaymentsNotifications(int? value) async{
    _instance._persistentSetting_showPaymentsNotifications = value != null && value != 0;
    await saveInt('SETTING_IsNeedPaymentsNotifications', value ?? 1);
  }

  static bool? getNeedPeriodsNotifications(){return _instance._persistentSetting_showPeriodsNotifications;}
  static Future<void> setNeedPeriodsNotifications(int? value) async{
    _instance._persistentSetting_showPeriodsNotifications = value != null && value != 0;
    await saveInt('SETTING_IsNeedPeriodsNotifications', value ?? 1);
  }

  static int? getUserWeekOffset(){return _instance._persistentSetting_weekOffset;}
  static Future<void> setUserWeekOffset(int? value)async{
    _instance._persistentSetting_weekOffset = value ?? 0;
    await saveInt('SETTING_UserWeekOffset', value ?? 0);
  }

  static int? getUserSelectedLanguage(){return _instance._persistentSetting_userSelectedLanguage;}
  static Future<void> setUserSelectedLanguage(int? value)async{
    _instance._persistentSetting_userSelectedLanguage = value ?? -1;
    await saveInt('SETTING_UserSelectedLanguage', value ?? -1);
  }

  static bool? getNeedsHaptics(){return _instance._persistentSetting_needBetterHaptics;}
  static Future<void> setNeedsHaptics(int? value)async{
    _instance._persistentSetting_needBetterHaptics =  value != null && value != 0;
    await saveInt('SETTING_NeedHaptics', value ?? 1);
  }

  static int? getIsInstalledFromGPlay({bool excludeDefaultState = true}){return _instance._permanentConfiguration_isInstalledFromGooglePlay! - (excludeDefaultState ? 1 : 0);}
  static Future<void> setIsInstalledFromGPlay(int? value)async{
    _instance._permanentConfiguration_isInstalledFromGooglePlay = value ?? 0;
    await saveInt('CONFIG_IsInstalledFromGPlay', value ?? 0);
  }

  static int getFirstUsedEpoch() => _instance._permanentConfiguration_firstUsedEpoch;
  static Future<void> setFirstUsedEpoch(int value) async {
    _instance._permanentConfiguration_firstUsedEpoch = value;
    await saveInt('CONFIG_FirstUsedEpoch', value);
  }

  static bool getHasShownRatePrompt() => _instance._permanentConfiguration_hasShownRatePrompt;
  static Future<void> setHasShownRatePrompt(bool value) async {
    _instance._permanentConfiguration_hasShownRatePrompt = value;
    await saveInt('CONFIG_HasShownRatePrompt', value ? 1 : 0);
  }

  static List<String> getDownloadedSupportedLanguages(){return _instance._languageJsonSupportedLangs;}
  static Future<void> setDownloadedSupportedLanguages(List<String>? value)async{
    _instance._languageJsonSupportedLangs = value ?? [];
    await saveStringList('LANGUAGE_DownloadedSupportedLangs', value ?? []);
  }

  static List<String> getDownloadedSupportedLanguagesData(){return _instance._languageJsonBatch;}
  static Future<void> setDownloadedSupportedLanguagesData(List<String>? value)async{
    _instance._languageJsonBatch = value ?? [];
    await saveStringList('LANGUAGE_DownloadedLanguagesJsonBatch', value ?? []);
  }

  static String? getPreferredAppTheme(){return _instance._themePreference;}
  static Future<void> setPreferredAppTheme(String? value)async{
    _instance._themePreference = value ?? 'Dark';
    await saveString('THEME_AppTheme', value ?? 'Dark');
  }

  /// Experimental "Liquid Glass" look. Off unless the user turns it on.
  static bool getLiquidGlass() => _instance._liquidGlass;
  static Future<void> setLiquidGlass(bool value) async {
    _instance._liquidGlass = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('THEME_LiquidGlass', value);
  }

  static List<String> getAllDownloadedAppThemes(){return _instance._themesJsonBatch;}
  static Future<void> setAllDownloadedAppThemes(List<String>? value)async{
    _instance._themesJsonBatch = value ?? [];
    await saveStringList('THEME_ThemesJsonBatch', value ?? []);
  }

  static String? getICSFileLocation(){return _instance._icsLocationPath;}
  static Future<void> setICSFileLocation(String? value)async{
    _instance._icsLocationPath = value ?? '';
    await saveString('ICS_FileLocation', value ?? '');
  }

  static bool? getHasICSFile(){return _instance._icsIsUploaded;}
  static Future<void> setHasICSFile(bool? value)async{
    _instance._icsIsUploaded = value ?? false;
    await saveInt('ICS_HasIcsUpload', (value ?? false) ? 1 : 0);
  }
  // Saját memóriaváltozók, hogy ne kelljen a _prefs-re támaszkodni
  static bool? _displayClasses = true;
  static bool? _displayExams = true;
  static bool? _displayPeriods = true;

  static bool? getDisplayClasses() => _displayClasses;
  static Future<void> setDisplayClasses(bool? value) async {
    _displayClasses = value ?? true;
    // Saját mentés közvetlenül a SharedPreferences-be (nem kell hozzá saveBool)
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('CALENDAR_DisplayClasses', _displayClasses!);
  }

  static bool? getDisplayExams() => _displayExams;
  static Future<void> setDisplayExams(bool? value) async {
    _displayExams = value ?? true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('CALENDAR_DisplayExams', _displayExams!);
  }

  static bool? getDisplayPeriods() => _displayPeriods;
  static Future<void> setDisplayPeriods(bool? value) async {
    _displayPeriods = value ?? true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('CALENDAR_DisplayPeriods', _displayPeriods!);
  }

}
