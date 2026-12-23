import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'API/api_coms.dart' as api;
import 'API/training_switcher.dart';
import 'background_worker.dart';
import 'biometric_lock.dart';
import 'class_silence.dart';
import 'local_backup.dart';
import 'manual_exams.dart';
import 'native_calendar_sync.dart';
import 'neptun_outage_watch.dart';
import 'notifications.dart';
import 'platform_support.dart';
import 'startup_trace.dart';
import 'storage.dart' as storage;

/// A login kept on this phone besides the active one.
class SavedAccount {
  final String username;
  final String password;
  final String instituteUrl;
  final List<String> fallbackUrls;
  final bool isModernApi;
  final String? totpSecret;

  /// The session and the "trusted device" cookie, so switching back neither logs in
  /// from scratch nor asks for a 2FA code again.
  final String? accessToken;
  final String? refreshToken;
  final String? sessionCookie;
  final String? deviceCookie;

  /// What keeps the app from retrying a login Neptun refused. Parked with the
  /// account, or a switch away and back would clear it.
  final bool credentialsRejected;
  final int loginBackoffUntil;
  final int totpRefusals;

  const SavedAccount({
    required this.username,
    required this.password,
    required this.instituteUrl,
    this.fallbackUrls = const [],
    this.isModernApi = false,
    this.totpSecret,
    this.accessToken,
    this.refreshToken,
    this.sessionCookie,
    this.deviceCookie,
    this.credentialsRejected = false,
    this.loginBackoffUntil = 0,
    this.totpRefusals = 0,
  });

  /// One account per Neptun code and server.
  String get id => '${username.toUpperCase()}@${host.toLowerCase()}';

  String get host => Uri.tryParse(instituteUrl)?.host ?? instituteUrl;

  static String _hostOf(String url) => (Uri.tryParse(url)?.host ?? url).toLowerCase();

  /// "neptun-ws01.uni-pannon.hu" -> "uni-pannon.hu".
  static String _domainOf(String host) {
    final parts = host.split('.');
    return parts.length <= 2 ? host : parts.sublist(parts.length - 2).join('.');
  }

  /// The same student at the same institute. Failover moves the stored URL to
  /// another node (ws01 -> ws03), which changes [id]; matching on the id alone
  /// listed the account twice and logout left the old copy, password included.
  bool sameAs(SavedAccount other) {
    if (username.toUpperCase() != other.username.toUpperCase()) return false;
    // Host plus the institute's path: hosted institutes share one host and differ
    // only there (host.sdakft.hu/bhfhw, host.sdakft.hu/gfehw, ...).
    final mine = {_siteOf(instituteUrl), for (final f in fallbackUrls) _siteOf(f)};
    final theirs = {_siteOf(other.instituteUrl), for (final f in other.fallbackUrls) _siteOf(f)};
    if (mine.intersection(theirs).isNotEmpty) return true;
    // Failover nodes not recorded yet: same domain and same institute path.
    return _domainOf(_hostOf(instituteUrl)) == _domainOf(_hostOf(other.instituteUrl)) &&
        _pathOf(instituteUrl) == _pathOf(other.instituteUrl);
  }

  static String _pathOf(String url) {
    final segments = Uri.tryParse(url.trim())?.pathSegments ?? const <String>[];
    return segments.isEmpty ? '' : segments.first.toLowerCase();
  }

  static String _siteOf(String url) => '${_hostOf(url)}/${_pathOf(url)}';

  Map<String, dynamic> toJson() => {
        'username': username,
        'password': password,
        'instituteUrl': instituteUrl,
        'fallbackUrls': fallbackUrls,
        'isModernApi': isModernApi,
        if (credentialsRejected) 'credentialsRejected': true,
        if (loginBackoffUntil > 0) 'loginBackoffUntil': loginBackoffUntil,
        if (totpRefusals > 0) 'totpRefusals': totpRefusals,
        for (final e in {
          'totpSecret': totpSecret,
          'accessToken': accessToken,
          'refreshToken': refreshToken,
          'sessionCookie': sessionCookie,
          'deviceCookie': deviceCookie,
        }.entries)
          if (e.value != null && e.value!.isNotEmpty) e.key: e.value,
      };

  static SavedAccount? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final username = raw['username'];
    final password = raw['password'];
    final url = raw['instituteUrl'];
    if (username is! String || password is! String || url is! String) return null;
    if (username.isEmpty || password.isEmpty || url.isEmpty) return null;
    final fallbacks = raw['fallbackUrls'];
    String? optional(String key) => raw[key] is String && (raw[key] as String).isNotEmpty ? raw[key] as String : null;
    return SavedAccount(
      username: username,
      password: password,
      instituteUrl: url,
      fallbackUrls: fallbacks is List ? [for (final f in fallbacks) if (f is String) f] : const [],
      isModernApi: raw['isModernApi'] == true,
      totpSecret: optional('totpSecret'),
      accessToken: optional('accessToken'),
      refreshToken: optional('refreshToken'),
      sessionCookie: optional('sessionCookie'),
      deviceCookie: optional('deviceCookie'),
      credentialsRejected: raw['credentialsRejected'] == true,
      loginBackoffUntil: raw['loginBackoffUntil'] is int ? raw['loginBackoffUntil'] as int : 0,
      totpRefusals: raw['totpRefusals'] is int ? raw['totpRefusals'] as int : 0,
    );
  }
}

/// Several Neptun logins on one phone. Only one is active at a time: switching parks
/// the active account (credentials in the encrypted store, its own data such as manual
/// exams and hidden classes in a file) and brings the other one back. Settings are
/// shared, so they carry over unchanged.
class AccountStore {
  static const _secureKey = 'nhnk_saved_accounts_v1';

  /// Not on the web build, which has no encrypted store to keep a second password in.
  static bool get isSupported => !AppPlatform.isWeb;

  static Future<List<SavedAccount>> load() async {
    final raw = await storage.DataCache.readSecure(_secureKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.map(SavedAccount.fromJson).whereType<SavedAccount>().toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _write(List<SavedAccount> accounts) async {
    await storage.DataCache.writeSecure(
      _secureKey,
      accounts.isEmpty ? null : jsonEncode([for (final a in accounts) a.toJson()]),
    );
  }

  /// The active login, or null when there is none to park (demo, calendar file, broken).
  static Future<SavedAccount?> current() async {
    if (!(storage.DataCache.getHasLogin() ?? false)) return null;
    if (storage.DataCache.getIsDemoAccount() ?? false) return null;
    final username = (storage.DataCache.getUsername() ?? '').trim();
    final password = (await storage.DataCache.getPassword() ?? '').trim();
    final url = (storage.DataCache.getInstituteUrl() ?? '').trim();
    if (username.isEmpty || password.isEmpty || url.isEmpty) return null;
    return SavedAccount(
      username: username,
      password: password,
      instituteUrl: url,
      fallbackUrls: List.of(storage.DataCache.getInstituteFallbackUrls()),
      isModernApi: storage.DataCache.getIsModernApi(),
      totpSecret: await storage.DataCache.getTotpSecret(),
      accessToken: await storage.DataCache.getAccessToken(),
      refreshToken: await storage.DataCache.getRefreshToken(),
      sessionCookie: await storage.DataCache.getSessionCookie(),
      deviceCookie: await storage.DataCache.getDeviceCookie(username),
      credentialsRejected: storage.DataCache.getCredentialsRejected(),
      loginBackoffUntil: storage.DataCache.getLoginBackoffUntil(),
      totpRefusals: storage.DataCache.getTotpRefusals(),
    );
  }

  /// Saved accounts other than the active one.
  static Future<List<SavedAccount>> others() async {
    final active = await current();
    final all = await load();
    return [for (final a in all) if (active == null || !a.sameAs(active)) a];
  }

  static Future<File?> _dataFile(String id) async {
    if (!isSupported) return null;
    final docs = await getApplicationDocumentsDirectory();
    final safe = id.replaceAll(RegExp(r'[^A-Za-z0-9@._-]'), '_');
    return File('${docs.path}/accounts/$safe.json');
  }

  /// Stores the active account and its data so it can come back later.
  static Future<List<SavedAccount>> _parkCurrent() async {
    final all = await load();
    final active = await current();
    if (active == null) return all;
    final updated = [for (final a in all) if (!a.sameAs(active)) a, active];
    await _write(updated);
    // An older copy saved under another node's address goes, with its data file.
    for (final old in all) {
      if (old.sameAs(active) && old.id != active.id) {
        final stale = await _dataFile(old.id);
        if (stale != null && await stale.exists()) await stale.delete();
      }
    }
    final payload = await LocalBackupService.collectCurrentData();
    final file = await _dataFile(active.id);
    if (file != null) {
      await file.parent.create(recursive: true);
      // Photos stay where they are on disk; their paths in the exams are enough.
      final json = payload.toJson()..['photoPayloads'] = <String, String>{};
      await file.writeAsString(jsonEncode(json), flush: true);
    }
    return updated;
  }

  /// [settings] plus the account data parked in [file], when there is any.
  static Future<LocalBackupPayload> _withParkedData(LocalBackupPayload settings, File? file) async {
    LocalBackupPayload restore = settings;
    if (file != null && await file.exists()) {
      try {
        final parsed = LocalBackupService.parseBackupJson(await file.readAsString());
        if (parsed != null) {
          // Its own data, but today's settings: those are shared between accounts.
          restore = LocalBackupPayload(
            schemaVersion: parsed.schemaVersion,
            app: parsed.app,
            exportedAt: parsed.exportedAt,
            manualExams: parsed.manualExams,
            photoPayloads: const {},
            classEndOverrides: parsed.classEndOverrides,
            hiddenTitles: parsed.hiddenTitles,
            hiddenShowInWidget: parsed.hiddenShowInWidget,
            downloadedThemes: settings.downloadedThemes,
            preferences: {
              ...settings.preferences,
              for (final e in parsed.preferences.entries)
                if (LocalBackupService.isAccountPreference(e.key)) e.key: e.value,
            },
          );
        }
      } catch (_) {}
    }
    return restore;
  }

  /// For signing in by hand to an account that is also saved: it gets its exams,
  /// hidden classes and the rest back instead of having them overwritten at the
  /// next switch.
  static Future<void> adoptParked() async {
    if (!isSupported) return;
    try {
      final active = await current();
      if (active == null) return;
      for (final saved in await load()) {
        if (!saved.sameAs(active)) continue;
        final file = await _dataFile(saved.id);
        if (file == null || !await file.exists()) continue;
        final settings = _settingsOnly(await LocalBackupService.collectCurrentData());
        await LocalBackupService.applyBackup(await _withParkedData(settings, file), reschedule: false);
        await file.delete();
        await ManualExams.rescheduleNotifications();
      }
    } catch (_) {
      // Signing in must not fail over this; the file stays for a later switch.
    }
  }

  /// Settings only, for an account that has no data of its own yet.
  static LocalBackupPayload _settingsOnly(LocalBackupPayload from) => LocalBackupPayload(
        schemaVersion: from.schemaVersion,
        app: from.app,
        exportedAt: from.exportedAt,
        manualExams: const [],
        photoPayloads: const {},
        classEndOverrides: const {},
        hiddenTitles: const [],
        hiddenShowInWidget: from.hiddenShowInWidget,
        downloadedThemes: from.downloadedThemes,
        preferences: {
          for (final e in from.preferences.entries)
            if (!LocalBackupService.isAccountPreference(e.key)) e.key: e.value,
        },
      );

  /// What logout stops, so nothing of the old account keeps running or showing.
  static Future<void> _stopAccountServices() async {
    await AppNotifications.cancelScheduledNotifs();
    await BackgroundWorker.cancel();
    await ClassSilence.cancelAll(restoreIfActive: true);
    await NativeCalendarSync.clear();
    await NeptunOutageWatch.stopWatch();
    TrainingSwitcher.invalidateCache();
    api.CalendarRequest.resetForAccount();
    NetTrace.clear();
  }

  /// Wipes the active account the way logout does, then puts back the saved list and
  /// [restore] (settings, and the next account's own data when it has any).
  ///
  /// [identity] runs before the restore: per-account data such as hidden classes
  /// is stored under the username, so restoring it with no one signed in filed it
  /// under an empty name and the account lost it.
  static Future<void> _clearActive(List<SavedAccount> keep, LocalBackupPayload restore,
      {Future<void> Function()? identity}) async {
    await _stopAccountServices();
    await storage.DataCache.fullCleanReset();
    await storage.DataCache.setHasAcceptedTerms(1);
    if (identity != null) await identity();
    await _write(keep);
    await LocalBackupService.applyBackup(restore, reschedule: false);
  }

  /// Parks the active account and leaves the app logged out, ready for another login.
  /// The parked account can be switched back to from the first-run screens.
  static Future<void> prepareForNewAccount() =>
      api.withSessionsPaused(() => _prepareForNewAccount());

  static Future<void> _prepareForNewAccount() async {
    final settings = _settingsOnly(await LocalBackupService.collectCurrentData());
    final kept = await _parkCurrent();
    await _clearActive(kept, settings);
  }

  /// Makes [target] the active account. The caller restarts the app's UI afterwards.
  static Future<void> switchTo(SavedAccount target) =>
      api.withSessionsPaused(() => _switchTo(target));

  static Future<void> _switchTo(SavedAccount target) async {
    final settings = _settingsOnly(await LocalBackupService.collectCurrentData());
    final kept = await _parkCurrent();

    final restore = await _withParkedData(settings, await _dataFile(target.id));

    await _clearActive(kept, restore, identity: () async {
      await storage.DataCache.setUsername(target.username);
      await storage.DataCache.setPassword(target.password);
      await storage.DataCache.setInstituteUrl(target.instituteUrl);
      await storage.DataCache.setInstituteFallbackUrls(target.fallbackUrls);
      await storage.DataCache.setIsModernApi(target.isModernApi);
    });
    if (target.totpSecret != null) await storage.DataCache.setTotpSecret(target.totpSecret);
    if (target.accessToken != null) await storage.DataCache.setAccessToken(target.accessToken);
    if (target.refreshToken != null) await storage.DataCache.setRefreshToken(target.refreshToken);
    if (target.sessionCookie != null) await storage.DataCache.setSessionCookie(target.sessionCookie);
    if (target.deviceCookie != null) await storage.DataCache.setDeviceCookie(target.username, target.deviceCookie);
    // After the secret: storing one resets the refusal count.
    await storage.DataCache.setCredentialsRejected(target.credentialsRejected);
    await storage.DataCache.setLoginBackoffUntil(target.loginBackoffUntil);
    await storage.DataCache.setTotpRefusals(target.totpRefusals);
    await storage.DataCache.setHasLogin(1);
    // The person already unlocked the app to get to the switcher.
    BiometricLock.markSessionUnlocked();
    await ManualExams.rescheduleNotifications();
    await BackgroundWorker.sync();
  }

  /// Logs out of the active account only, keeping the other saved ones. Settings stay.
  static Future<void> logoutActiveKeepOthers() =>
      api.withSessionsPaused(() => _logoutActiveKeepOthers());

  static Future<void> _logoutActiveKeepOthers() async {
    final active = await current();
    final settings = _settingsOnly(await LocalBackupService.collectCurrentData());
    final all = await load();
    final kept = [for (final a in all) if (active == null || !a.sameAs(active)) a];
    for (final gone in all.where((a) => active != null && a.sameAs(active))) {
      final file = await _dataFile(gone.id);
      if (file != null && await file.exists()) await file.delete();
    }
    if (active != null) {
      final file = await _dataFile(active.id);
      if (file != null && await file.exists()) await file.delete();
    }
    BiometricLock.resetSession();
    await _clearActive(kept, settings);
    await _deleteOrphanedPhotos();
  }

  /// Removes a saved account and its data from this phone.
  static Future<void> forget(SavedAccount account) async {
    final all = await load();
    await _write([for (final a in all) if (a.id != account.id) a]);
    final file = await _dataFile(account.id);
    if (file != null && await file.exists()) await file.delete();
    await _deleteOrphanedPhotos();
  }

  /// Exam photos of a removed account: those neither the active exams nor any
  /// parked account still names. Nothing is deleted if one of them is unreadable.
  static Future<void> _deleteOrphanedPhotos() async {
    // On desktop the documents folder is the user's own, where an "exams" folder
    // may hold anything.
    if (!AppPlatform.isMobile) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final photos = Directory('${docs.path}/exams');
      if (!await photos.exists()) return;
      final prefs = await SharedPreferences.getInstance();
      final references = StringBuffer(prefs.getString('ManualExams_v1') ?? '');
      final parked = Directory('${docs.path}/accounts');
      if (await parked.exists()) {
        await for (final entry in parked.list()) {
          if (entry is File) references.write(await entry.readAsString());
        }
      }
      final used = references.toString();
      await for (final entry in photos.list(recursive: true)) {
        if (entry is File && !used.contains(entry.uri.pathSegments.last)) await entry.delete();
      }
    } catch (_) {}
  }

  /// The one full logout: stops everything scheduled for the account (class
  /// silence and its saved windows, calendar events, reminders, background
  /// work), deletes the saved accounts' files and wipes the store. The logout
  /// paths used to do this by hand and had drifted: one left class silence
  /// armed, and it re-armed after every reboot.
  static Future<void> logoutEverything() =>
      api.withSessionsPaused(() => _logoutEverything());

  static Future<void> _logoutEverything() async {
    await _stopAccountServices();
    await deleteAllData();
    await storage.DataCache.fullCleanReset();
  }

  /// Logout and full resets wipe the encrypted store; this removes the data files
  /// that went with the saved accounts in it.
  static Future<void> deleteAllData() async {
    if (!isSupported) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      // Parked accounts, and the photos attached to manual exams.
      for (final name in const ['accounts', 'exams']) {
        final dir = Directory('${docs.path}/$name');
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    } catch (_) {}
    try {
      // What sharing and exporting left behind.
      final temp = await getTemporaryDirectory();
      await for (final entry in temp.list()) {
        final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');
        if (entry is File && (name.startsWith('NHNK-') || name.startsWith('nhnk-'))) await entry.delete();
      }
      // The picker keeps a copy of every chosen photo, backup and calendar file.
      await FilePicker.clearTemporaryFiles();
    } catch (_) {}
  }
}
