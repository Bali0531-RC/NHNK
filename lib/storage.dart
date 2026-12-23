import 'dart:io';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'mail_alert_ledger.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:home_widget/home_widget.dart';
import 'home_widgets.dart';
import 'platform_support.dart';
import 'startup_trace.dart';
import 'prefs.dart';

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
  /// Complete nuclear wipe of all SharedPreferences, FlutterSecureStorage, and Android
  /// KeyStore aliases, returning the app to a fresh first-launch OOBE state.
  /// Device preferences (theme, language, notification choices) are kept.
  static Future<void> fullCleanReset() async {
    _accountGeneration++;
    // The imported timetable lives in app storage now, which nothing else clears.
    final ics = getICSFileLocation();
    if (ics != null && ics.isNotEmpty && !AppPlatform.isWeb) {
      try { await File(ics).delete(); } catch (_) {}
    }
    // The hard reset deletes the Keystore keys under the running plugin, and what
    // is written next (the saved accounts, the account switched to) is then lost
    // at the next start. Only for a store that cannot even be emptied; a broken
    // one is also caught by the health check at startup and by a failing write.
    try {
      await _secureStorage.deleteAll();
    } catch (_) {
      if (AppPlatform.isAndroid) {
        try {
          await _legacySecureChannel.invokeMethod<bool>('hardResetSecureStorage');
        } catch (_) {}
      }
    }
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
    for (final pref in _p.all) {
      await pref.afterClear();
    }
  }

  static final DataCache _instance = DataCache();

  static int _accountGeneration = 0;

  /// Goes up with every wipe (logout, account switch). Work started for one
  /// account checks it before writing, so a late reply cannot land in the next one.
  static int get accountGeneration => _accountGeneration;
  static final _Prefs _p = _Prefs();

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

  static Future<void> loadData() async{return _instance._loadData();}

  /// [loadData] for an isolate that outlives one action. The plugin keeps the one
  /// behind notification buttons alive, so without this it goes on with the account,
  /// password and tokens of its first run.
  static Future<void> reloadData() async{
    await (await SharedPreferences.getInstance()).reload();
    _secureRead = null;
    await _instance._loadData();
    // Waited for, so that no old token is used meanwhile.
    await secureValues();
  }

  Future<void> _loadData() async{
    _username = await getString('Username');
    _instituteUrl = await getString('URL');
    _instituteFallbackUrls = await getStringList('URL_Fallbacks') ?? [];

    // The secure values are deliberately not awaited here. Reading them costs a
    // KeyStore init that used to be 128 ms of a 251 ms cold start, and nothing on
    // the way to a cached timetable needs a credential. prewarmSecureStorage() has
    // already started it from main(); the async getters wait on it.
    prewarmSecureStorage();
    _totpSecretPresent = (await getInt('SECURE_HasTotpSecret') ?? 0) != 0;

    // checkConnectivity returns a List since connectivity_plus 4; comparing the list
    // itself to ConnectivityResult.none is always true, which left the app permanently
    // believing it was online.
    _hasNetwork = _isOnline(await Connectivity().checkConnectivity());
    Connectivity().onConnectivityChanged.listen((event) {
      _hasNetwork = _isOnline(event);
    });

    final prefs = await SharedPreferences.getInstance();
    for (final pref in _p.all) {
      pref.load(prefs);
    }
    if (_p.firstUsedEpoch.value <= 0) {
      await _p.firstUsedEpoch.set(DateTime.now().millisecondsSinceEpoch);
    }
  }

  static Future<void> loadThemeOnly()async{
    final prefs = await SharedPreferences.getInstance();
    _p.theme.load(prefs);
    _p.themes.load(prefs);
    _p.liquidGlass.load(prefs);
    _p.fontScale.load(prefs);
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

  /// The background isolate renews the session on its own and writes it to secure
  /// storage, which this isolate read only once. True when a newer session was
  /// found there and taken over.
  static Future<bool> adoptStoredSession() async{
    try{
      await secureValues();
      final token = await _secureStorage.read(key: 'neptun_jwt_token');
      if(token == null || token.isEmpty || token == _instance._accessToken) return false;
      if(await _secureStorage.read(key: 'neptun_session_owner') != _sessionOwner) return false;
      _instance._sessionCookie = await _secureStorage.read(key: 'neptun_session_cookie');
      _instance._refreshToken = await _secureStorage.read(key: 'neptun_refresh_token');
      _instance._accessToken = token;
      return true;
    }
    catch(_){
      return false;
    }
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
    await _safeWriteSecure('neptun_session_owner', token == null ? null : _sessionOwner);
  }

  /// Whose session this isolate is writing, from its own copy of the login: a
  /// background task may still be on the account that was switched away from.
  static String get _sessionOwner => '${_instance._instituteUrl}|${_instance._username}';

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
    await clearTotpRefusals();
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

  static bool isOnline(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  static bool _isOnline(List<ConnectivityResult> results) => isOnline(results);

  // Account state.
  static bool getIsModernApi() => _p.modernApi.value;
  static Future<void> setIsModernApi(bool value) => _p.modernApi.set(value);
  static bool getHasAcceptedTerms() => _p.acceptedTerms.value;
  static Future<void> setHasAcceptedTerms(int? value) => _p.acceptedTerms.setInt(value);
  static bool? getHasLogin() => _p.hasLogin.value;
  static Future<void> setHasLogin(int? value) => _p.hasLogin.setInt(value);
  /// Neptun refused the stored password (changed on the web, say). Automatic
  /// logins stop until the user signs in again: repeating a refused login is
  /// what gets a Neptun account suspended.
  static bool getCredentialsRejected() => _p.credentialsRejected.value;
  static Future<void> setCredentialsRejected(bool value) => _p.credentialsRejected.set(value);
  /// Neptun throttled logins (captcha, too many attempts). Automatic logins wait
  /// until then: the app cannot solve a captcha, and each try extends the lockout.
  static bool loginBackoffActive() =>
      DateTime.now().millisecondsSinceEpoch < _p.loginBackoffUntil.value;
  static Future<void> startLoginBackoff(Duration d) =>
      _p.loginBackoffUntil.set(DateTime.now().add(d).millisecondsSinceEpoch);
  /// Codes generated from the stored key that Neptun turned down. After two the
  /// key (or the phone's clock) is wrong: answering with it again on every renewal
  /// is how an account gets suspended. Saving a key starts over.
  static bool totpSecretRefused() => _p.totpRefusals.value >= 2;
  static Future<void> countTotpRefusal() => _p.totpRefusals.set(_p.totpRefusals.value + 1);
  static Future<void> clearTotpRefusals() => _p.totpRefusals.set(0);
  static int getTotpRefusals() => _p.totpRefusals.value;
  static Future<void> setTotpRefusals(int value) => _p.totpRefusals.set(value);
  static int getLoginBackoffUntil() => _p.loginBackoffUntil.value;
  static Future<void> setLoginBackoffUntil(int epochMs) => _p.loginBackoffUntil.set(epochMs);
  static bool? getIsDemoAccount() => _p.demo.value;
  static Future<void> setIsDemoAccount(int? value) => _p.demo.setInt(value);
  static bool? getHasCachedCalendar() => _p.cachedCalendar.value;
  static Future<void> setHasCachedCalendar(int? value) => _p.cachedCalendar.setInt(value);
  static bool? getHasCachedMarkbook() => _p.cachedMarkbook.value;
  static Future<void> setHasCachedMarkbook(int? value) => _p.cachedMarkbook.setInt(value);
  static bool? getHasCachedPayments() => _p.cachedPayments.value;
  static Future<void> setHasCachedPayments(int? value) => _p.cachedPayments.setInt(value);
  static bool? getHasCachedPeriods() => _p.cachedPeriods.value;
  static Future<void> setHasCachedPeriods(int? value) => _p.cachedPeriods.setInt(value);
  static bool? getHasCachedMail() => _p.cachedMail.value;
  static Future<void> setHasCachedMail(int? value) => _p.cachedMail.setInt(value);
  static bool? getHasCachedFirstWeekEpoch() => _p.cachedFirstWeek.value;
  static Future<void> setHasCachedFirstWeekEpoch(int? value) => _p.cachedFirstWeek.setInt(value);
  static int? getFirstWeekEpoch() => _p.firstWeekEpoch.value;
  static Future<void> setFirstWeekEpoch(int? value) => _p.firstWeekEpoch.set(value ?? 0);
  static String? getICSFileLocation() => _p.icsPath.value;
  static Future<void> setICSFileLocation(String? value) => _p.icsPath.set(value ?? '');
  static bool? getHasICSFile() => _p.icsUploaded.value;
  static Future<void> setHasICSFile(bool? value) => _p.icsUploaded.set(value ?? false);

  static String getFinancialStatus() => _p.financialStatus.value;
  static Future<void> setFinancialStatus(String value) async{
    await _p.financialStatus.set(value);
    await saveInt('FinancialStatusTime', DateTime.now().millisecondsSinceEpoch);
  }

  /// Fully state-funded students pay no tuition, so only "Állami ösztöndíjas" counts;
  /// partial ("részösztöndíjas") and self-funded students still pay.
  static bool isStateFunded(){
    final status = _p.financialStatus.value.toLowerCase();
    return status.contains('állami') && status.contains('ösztöndíjas') && !status.contains('rész');
  }

  // Notifications.
  static bool? getNeedFamilyFriendlyComments() => _p.familyFriendly.value;
  static Future<void> setNeedFamilyFriendlyComments(int? value) => _p.familyFriendly.setInt(value);
  static bool? getNeedExamNotifications() => _p.examNotifications.value;
  static Future<void> setNeedExamNotifications(int? value) => _p.examNotifications.setInt(value);
  static bool? getNeedClassNotifications() => _p.classNotifications.value;
  static Future<void> setNeedClassNotifications(int? value) => _p.classNotifications.setInt(value);
  static bool? getNeedGradeNotifications() => _p.gradeNotifications.value;
  static Future<void> setNeedGradeNotifications(int? value) => _p.gradeNotifications.setInt(value);
  static bool? getNeedOfferedGradeNotifications() => _p.offeredGradeNotifications.value;
  static Future<void> setNeedOfferedGradeNotifications(int? value) => _p.offeredGradeNotifications.setInt(value);
  static bool? getNeedMailNotifications() => _p.mailNotifications.value;
  static Future<void> setNeedMailNotifications(int? value) => _p.mailNotifications.setInt(value);
  static bool? getNeedPaymentsNotifications() => _p.paymentNotifications.value;
  static Future<void> setNeedPaymentsNotifications(int? value) => _p.paymentNotifications.setInt(value);
  static bool? getNeedPeriodsNotifications() => _p.periodNotifications.value;
  static Future<void> setNeedPeriodsNotifications(int? value) => _p.periodNotifications.setInt(value);
  static bool getExamSeatWatch() => _p.examSeatWatch.value;
  static Future<void> setExamSeatWatch(bool value) => _p.examSeatWatch.set(value);
  static int getBackgroundGradeCheckMinutes() => _p.backgroundCheckMinutes.value;
  static Future<void> setBackgroundGradeCheckMinutes(int value) => _p.backgroundCheckMinutes.set(value);

  static List<int> getClassReminderMinutes() =>
      _p.classReminders.value.split(',').map(int.tryParse).whereType<int>().toList();
  static Future<void> setClassReminderMinutes(List<int> value) {
    final sorted = value.toSet().toList()..sort((a, b) => b.compareTo(a));
    return _p.classReminders.set(sorted.join(','));
  }

  // Features.
  static bool getAlwaysShowPayments() => _p.alwaysShowPayments.value;
  static Future<void> setAlwaysShowPayments(bool value) => _p.alwaysShowPayments.set(value);
  static bool getBiometricLockEnabled() => _p.biometricLock.value;
  static Future<void> setBiometricLockEnabled(bool value) => _p.biometricLock.set(value);
  static bool getShowTimetableShareButton() => _p.shareButton.value;
  static Future<void> setShowTimetableShareButton(bool value) => _p.shareButton.set(value);
  static bool getShowSemesterPlanner() => _p.semesterPlanner.value;
  static Future<void> setShowSemesterPlanner(bool value) => _p.semesterPlanner.set(value);
  static bool getClassSilenceEnabled() => _p.classSilence.value;
  static Future<void> setClassSilenceEnabled(bool value) => _p.classSilence.set(value);
  static String getClassSilenceMode() => _p.classSilenceMode.value;
  static Future<void> setClassSilenceMode(String value) => _p.classSilenceMode.set(value == 'dnd' ? 'dnd' : 'vibrate');
  static bool getNativeCalendarSyncEnabled() => _p.nativeCalendarSync.value;
  static Future<void> setNativeCalendarSyncEnabled(bool value) => _p.nativeCalendarSync.set(value);
  static int getNativeCalendarLastSyncAt() => _p.nativeCalendarLastSync.value;
  static Future<void> setNativeCalendarLastSyncAt(int epochMs) => _p.nativeCalendarLastSync.set(epochMs);
  static bool getLiveClassNotificationEnabled() => _p.liveClass.value;
  static Future<void> setLiveClassNotificationEnabled(bool value) => _p.liveClass.set(value);
  static bool getNextClassTileEnabled() => _p.nextClassTile.value;
  static Future<void> setNextClassTileEnabled(bool value) => _p.nextClassTile.set(value);

  static bool? getDisplayClasses() => _p.displayClasses.value;
  static Future<void> setDisplayClasses(bool? value) => _p.displayClasses.set(value ?? true);
  static bool? getDisplayExams() => _p.displayExams.value;
  static Future<void> setDisplayExams(bool? value) => _p.displayExams.set(value ?? true);
  static bool? getDisplayPeriods() => _p.displayPeriods.value;
  static Future<void> setDisplayPeriods(bool? value) => _p.displayPeriods.set(value ?? true);

  static int? getUserWeekOffset() => _p.weekOffset.value;
  static Future<void> setUserWeekOffset(int? value) => _p.weekOffset.set(value ?? 0);
  static int? getUserSelectedLanguage() => _p.language.value;
  static Future<void> setUserSelectedLanguage(int? value) => _p.language.set(value ?? -1);
  static bool? getNeedsHaptics() => _p.haptics.value;
  static Future<void> setNeedsHaptics(int? value) => _p.haptics.setInt(value);

  static double getFontScale() => _p.fontScale.value;
  static Future<void> setFontScale(double scale) => _p.fontScale.set(scale);

  /// 0 means the student has not told us how long their programme is.
  static int getDegreeCreditTarget() => _p.degreeCreditTarget.value;
  static Future<void> setDegreeCreditTarget(int credits) => _p.degreeCreditTarget.set(credits);

  /// The requirement as Neptun reports it, kept so the ring still draws offline.
  /// 0 means we have never had an answer from the server.
  static int getServerDegreeCreditTarget() => _p.serverDegreeCreditTarget.value;
  static Future<void> setServerDegreeCreditTarget(int credits) => _p.serverDegreeCreditTarget.set(credits);

  // Install facts.
  static int? getIsInstalledFromGPlay({bool excludeDefaultState = true}) =>
      _p.installedFromGPlay.value - (excludeDefaultState ? 1 : 0);
  static Future<void> setIsInstalledFromGPlay(int? value) => _p.installedFromGPlay.set(value ?? 0);
  static int getFirstUsedEpoch() => _p.firstUsedEpoch.value;
  static Future<void> setFirstUsedEpoch(int value) => _p.firstUsedEpoch.set(value);
  static bool getHasShownRatePrompt() => _p.ratePromptShown.value;
  static Future<void> setHasShownRatePrompt(bool value) => _p.ratePromptShown.set(value);

  // Downloaded languages and themes.
  static List<String> getDownloadedSupportedLanguages() => _p.languages.value;
  static Future<void> setDownloadedSupportedLanguages(List<String>? value) => _p.languages.set(value ?? []);
  static List<String> getDownloadedSupportedLanguagesData() => _p.languageData.value;
  static Future<void> setDownloadedSupportedLanguagesData(List<String>? value) => _p.languageData.set(value ?? []);
  static String? getPreferredAppTheme() => _p.theme.value;
  static Future<void> setPreferredAppTheme(String? value) => _p.theme.set(value ?? 'Dark');
  /// Experimental "Liquid Glass" look. Off unless the user turns it on.
  static bool getLiquidGlass() => _p.liquidGlass.value;
  static Future<void> setLiquidGlass(bool value) => _p.liquidGlass.set(value);
  static List<String> getAllDownloadedAppThemes() => _p.themes.value;
  static Future<void> setAllDownloadedAppThemes(List<String>? value) => _p.themes.set(value ?? []);
}

/// Every plain preference: its key, its default, and whether it outlives a
/// logout. The keys are the ones the app has always written.
class _Prefs {
  // Data of the signed-in account: forgotten on logout.
  final modernApi = FlagPref('IsModernApi', false);
  final acceptedTerms = FlagPref('HasAcceptedTerms', false);
  final hasLogin = FlagPref('HasLogin', false);
  final demo = FlagPref('IsDemoAccount', false);
  final cachedCalendar = FlagPref('HasCachedCalendar', false);
  final cachedMarkbook = FlagPref('HasCachedMarkbook', false);
  final cachedPayments = FlagPref('HasCachedPayments', false);
  final cachedPeriods = FlagPref('HasCachedPeriods', false);
  final cachedMail = FlagPref('HasCachedMail', false);
  final cachedFirstWeek = FlagPref('HasCachedFirstWeekEpoch', false);
  final firstWeekEpoch = IntPref('FirstWeekOfSemesterEpoch', 0);
  final financialStatus = StringPref('FinancialStatus', '');
  final icsPath = StringPref('ICS_FileLocation', '');
  final icsUploaded = FlagPref('ICS_HasIcsUpload', false);
  final nativeCalendarLastSync = IntPref('NativeCalendarLastSyncAt', 0);
  final credentialsRejected = FlagPref('CredentialsRejected', false);
  final loginBackoffUntil = IntPref('LoginBackoffUntil', 0);
  final totpRefusals = IntPref('TotpRefusals', 0);
  final degreeCreditTarget = IntPref('DegreeCreditTarget', 0);
  final serverDegreeCreditTarget = IntPref('DegreeCreditTargetServer', 0);

  // Device preferences: kept.
  final familyFriendly = FlagPref('SETTING_IsFamilyFriendlyLoading', false, keepOnLogout: true);
  final examNotifications = FlagPref('SETTING_IsNeedExamNotifications', true, keepOnLogout: true);
  final classNotifications = FlagPref('SETTING_IsNeedClassNotifications', true, keepOnLogout: true);
  final gradeNotifications = FlagPref('SETTING_IsNeedGradeNotifications', true, keepOnLogout: true);
  final offeredGradeNotifications = FlagPref('SETTING_IsNeedOfferedGradeNotifications', true, keepOnLogout: true);
  final mailNotifications = FlagPref('SETTING_IsNeedMailNotifications', true, keepOnLogout: true);
  final paymentNotifications = FlagPref('SETTING_IsNeedPaymentsNotifications', true, keepOnLogout: true);
  final periodNotifications = FlagPref('SETTING_IsNeedPeriodsNotifications', true, keepOnLogout: true);
  final examSeatWatch = FlagPref('SETTING_ExamSeatWatch', true, keepOnLogout: true);
  final backgroundCheckMinutes = IntPref('SETTING_BackgroundGradeCheckMinutes', 60, keepOnLogout: true);
  final classReminders = StringPref('SETTING_ClassReminderMinutes', '10,0', keepOnLogout: true);
  final alwaysShowPayments = FlagPref('SETTING_AlwaysShowPayments', false, keepOnLogout: true);
  final biometricLock = FlagPref('SETTING_BiometricLock', true, keepOnLogout: true);
  final shareButton = FlagPref('SETTING_ShowTimetableShareButton', true, keepOnLogout: true);
  final semesterPlanner = FlagPref('SETTING_ShowSemesterPlanner', true, keepOnLogout: true);
  final classSilence = FlagPref('SETTING_ClassSilenceEnabled', false, keepOnLogout: true);
  final classSilenceMode = StringPref('SETTING_ClassSilenceMode', 'vibrate', keepOnLogout: true);
  final nativeCalendarSync = FlagPref('SETTING_NativeCalendarSyncEnabled', false, keepOnLogout: true);
  final liveClass = FlagPref('SETTING_LiveClassNotification', false, keepOnLogout: true);
  final nextClassTile = FlagPref('SETTING_NextClassTile', false, keepOnLogout: true);
  final displayClasses = BoolPref('CALENDAR_DisplayClasses', true, keepOnLogout: true);
  final displayExams = BoolPref('CALENDAR_DisplayExams', true, keepOnLogout: true);
  final displayPeriods = BoolPref('CALENDAR_DisplayPeriods', true, keepOnLogout: true);
  final weekOffset = IntPref('SETTING_UserWeekOffset', 0, keepOnLogout: true);
  final language = IntPref('SETTING_UserSelectedLanguage', -1, keepOnLogout: true);
  final haptics = FlagPref('SETTING_NeedHaptics', true, keepOnLogout: true);
  final installedFromGPlay = IntPref('CONFIG_IsInstalledFromGPlay', 0, keepOnLogout: true);
  final firstUsedEpoch = IntPref('CONFIG_FirstUsedEpoch', 0, keepOnLogout: true);
  final ratePromptShown = FlagPref('CONFIG_HasShownRatePrompt', false, keepOnLogout: true);
  final languages = StringListPref('LANGUAGE_DownloadedSupportedLangs', keepOnLogout: true);
  final languageData = StringListPref('LANGUAGE_DownloadedLanguagesJsonBatch', keepOnLogout: true);
  final theme = StringPref('THEME_AppTheme', 'Dark', keepOnLogout: true);
  final themes = StringListPref('THEME_ThemesJsonBatch', keepOnLogout: true);
  final liquidGlass = BoolPref('THEME_LiquidGlass', false, keepOnLogout: true);
  final fontScale = DoublePref('FontScale', 1.0, keepOnLogout: true);

  late final List<Pref<Object>> all = [
    modernApi, acceptedTerms, hasLogin, demo, cachedCalendar, cachedMarkbook, cachedPayments,
    cachedPeriods, cachedMail, cachedFirstWeek, firstWeekEpoch, financialStatus, icsPath,
    icsUploaded, nativeCalendarLastSync, credentialsRejected, loginBackoffUntil, totpRefusals, degreeCreditTarget, serverDegreeCreditTarget,
    familyFriendly, examNotifications, classNotifications, gradeNotifications,
    offeredGradeNotifications, mailNotifications, paymentNotifications, periodNotifications,
    examSeatWatch, backgroundCheckMinutes, classReminders, alwaysShowPayments, biometricLock,
    shareButton, semesterPlanner, classSilence, classSilenceMode, nativeCalendarSync, liveClass,
    nextClassTile, displayClasses, displayExams, displayPeriods, weekOffset, language, haptics,
    installedFromGPlay, firstUsedEpoch, ratePromptShown, languages, languageData, theme, themes,
    liquidGlass, fontScale,
  ];
}
