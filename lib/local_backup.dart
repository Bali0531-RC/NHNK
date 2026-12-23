import 'dart:convert';
import 'API/training_switcher.dart';
import 'teachers.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'class_end_overrides.dart';
import 'hidden_classes.dart';
import 'manual_exams.dart';
import 'platform_support.dart';
import 'storage.dart' as storage;
import 'timetable_sync.dart';

class LocalBackupPayload {
  final int schemaVersion;
  final String app;
  final String exportedAt;
  final List<ManualExam> manualExams;
  final Map<String, String> photoPayloads; // basename -> base64
  final Map<String, Map<String, int>> classEndOverrides;
  final List<String> hiddenTitles;
  final bool hiddenShowInWidget;
  final List<String> downloadedThemes;
  final Map<String, dynamic> preferences;

  const LocalBackupPayload({
    required this.schemaVersion,
    required this.app,
    required this.exportedAt,
    required this.manualExams,
    required this.photoPayloads,
    required this.classEndOverrides,
    required this.hiddenTitles,
    required this.hiddenShowInWidget,
    required this.downloadedThemes,
    required this.preferences,
  });

  Map<String, dynamic> toJson() => {
        'app': app,
        'schemaVersion': schemaVersion,
        'exportedAt': exportedAt,
        'manualExams': [for (final e in manualExams) e.toJson()],
        'photoPayloads': photoPayloads,
        'classEndOverrides': classEndOverrides,
        'hiddenClasses': {
          'titles': hiddenTitles,
          'showInWidget': hiddenShowInWidget,
        },
        'downloadedThemes': downloadedThemes,
        'preferences': preferences,
      };
}

class LocalBackupService {
  static const int currentSchemaVersion = 1;
  static const String appIdentifier = 'NHNK';
  static const int maxPhotoBytes = 8 * 1024 * 1024;

  /// Photos the last export had to leave out, so the user can be told.
  static int lastSkippedPhotos = 0;

  static const _forbiddenCredentialKeys = {
    'Password',
    'AccessToken',
    'neptun_password',
    'neptun_jwt_token',
    'neptun_refresh_token',
    'neptun_session_cookie',
    'neptun_ics_url',
    'neptun_totp_secret',
  };

  /// Settings a backup may carry, and the only ones import will write.
  ///
  /// A backup file is untrusted input: someone can hand one to you. Import therefore
  /// works from this allowlist instead of "everything except credentials", because keys
  /// such as `URL` (where the Neptun password is sent), `Username` or `HasLogin` are
  /// not credentials by name but would let a crafted file redirect a login.
  static const Set<String> _toggleKeys = {
    'SETTING_IsFamilyFriendlyLoading',
    'SETTING_IsNeedExamNotifications',
    'SETTING_IsNeedClassNotifications',
    'SETTING_IsNeedGradeNotifications',
    'SETTING_IsNeedMailNotifications',
    'SETTING_IsNeedOfferedGradeNotifications',
    'SETTING_IsNeedPaymentsNotifications',
    'SETTING_IsNeedPeriodsNotifications',
    'SETTING_AlwaysShowPayments',
    'SETTING_BiometricLock',
    'SETTING_NeedHaptics',
    'SETTING_ShowTimetableShareButton',
    'SETTING_ShowSemesterPlanner',
    'SETTING_ClassSilenceEnabled',
    'SETTING_LiveClassNotification',
    'SETTING_NextClassTile',
  };

  static final RegExp _reminderMinutes = RegExp(r'^\d{1,4}(,\d{1,4}){0,9}$');

  /// Returns [value] when it is an acceptable value for the restorable setting [key],
  /// or null when the key is not restorable or the value is out of shape or range.
  /// Preferences that describe the student rather than the phone: parked with the
  /// account on a switch, and carried in a backup.
  static bool isAccountPreference(String key) =>
      key == 'DegreeCreditTarget' ||
      key == 'ExamWatches_v1' ||
      key == TeachersDirectory.prefsKey ||
      key == TrainingSwitcher.preferredTrainingKeyPref ||
      key.startsWith(_plannerSelectionPrefix);

  static const String _plannerSelectionPrefix = 'SemesterPlanner_Selection_';
  static const int _maxStoredJson = 64 * 1024;

  static bool _isJson(Object? value, bool Function(Object?) shape, {int max = _maxStoredJson}) {
    if (value is! String || value.length > max) return false;
    try {
      return shape(jsonDecode(value));
    } catch (_) {
      return false;
    }
  }

  static Object? sanitizePreference(String key, Object? value) {
    if (_forbiddenCredentialKeys.contains(key)) return null;
    if (key == 'ExamWatches_v1') {
      return _isJson(value, (v) => v is List && v.every((e) => e is Map)) ? value : null;
    }
    if (key == TeachersDirectory.prefsKey) {
      return _isJson(value, (v) => v is List && v.every((e) => e is Map), max: 4 * _maxStoredJson) ? value : null;
    }
    if (key == TrainingSwitcher.preferredTrainingKeyPref) {
      return value is String && value.length <= 200 ? value : null;
    }
    if (key.startsWith(_plannerSelectionPrefix)) {
      return _isJson(value, (v) => v is Map) ? value : null;
    }

    if (_toggleKeys.contains(key)) {
      if (value is bool) return value ? 1 : 0;
      return (value is int && (value == 0 || value == 1)) ? value : null;
    }

    switch (key) {
      case 'FontScale':
        if (value is! num || !value.isFinite) return null;
        final d = value.toDouble();
        return (d >= 0.5 && d <= 3.0) ? d : null;
      case 'DegreeCreditTarget':
        return (value is int && value >= 0 && value <= 1000) ? value : null;
      case 'SETTING_BackgroundGradeCheckMinutes':
        return (value is int && value >= 15 && value <= 1440) ? value : null;
      case 'SETTING_UserWeekOffset':
        return (value is int && value >= -60 && value <= 60) ? value : null;
      case 'SETTING_ClassSilenceMode':
        return (value == 'vibrate' || value == 'dnd') ? value : null;
      case 'SETTING_ClassReminderMinutes':
        return (value is String && _reminderMinutes.hasMatch(value)) ? value : null;
      case 'THEME_AppTheme':
        return (value is String && value.isNotEmpty && value.length <= 64) ? value : null;
    }
    return null;
  }

  static const int _maxThemeBytes = 64 * 1024;
  static const int _maxThemes = 50;

  /// Keeps only themes that are well-formed JSON objects of a sane size, so a backup
  /// cannot plant something that breaks theme loading on every start.
  static bool _isUsableTheme(String raw) {
    if (raw.isEmpty || raw.length > _maxThemeBytes) return false;
    try {
      return jsonDecode(raw) is Map;
    } catch (_) {
      return false;
    }
  }

  static const int maxBackupBytes = 128 * 1024 * 1024;

  /// True when [path] resolves to a location inside [dir]. Used so a backup cannot make an
  /// exam point at some other file the app can read (it would be copied into the next export).
  static bool _isInsideDir(String path, String dir) {
    if (dir.isEmpty) return false;
    final root = Directory(dir).absolute.path.replaceAll('\\', '/');
    final target = File(path).absolute.uri.normalizePath().toFilePath().replaceAll('\\', '/');
    final prefix = root.endsWith('/') ? root : '$root/';
    return target.startsWith(prefix);
  }

  static String _safeBasename(String rawPath) {
    final normalized = rawPath.replaceAll('\\', '/');
    final seg = normalized.split('/').where((s) => s.isNotEmpty).lastOrNull ?? 'photo.jpg';
    final cleaned = seg.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return cleaned.isEmpty ? 'photo.jpg' : cleaned;
  }

  static Future<LocalBackupPayload> collectCurrentData() async {
    final prefs = await SharedPreferences.getInstance();
    await ManualExams.load();
    await ClassEndOverrides.load();
    await HiddenClasses.load();

    final exams = ManualExams.items;
    final photoPayloads = <String, String>{};
    lastSkippedPhotos = 0;
    // A file over the import limit could be written but never restored.
    var photoBudget = maxBackupBytes - 4 * 1024 * 1024;
    if (!AppPlatform.isWeb) {
      for (final exam in exams) {
        for (final path in exam.photoPaths) {
          final name = _safeBasename(path);
          if (photoPayloads.containsKey(name)) continue;
          try {
            final f = File(path);
            if (!await f.exists()) continue;
            final bytes = await f.readAsBytes();
            final encoded = (bytes.length + 2) ~/ 3 * 4;
            if (bytes.length > maxPhotoBytes || encoded > photoBudget) {
              lastSkippedPhotos++;
              continue;
            }
            photoBudget -= encoded;
            photoPayloads[name] = base64Encode(bytes);
          } catch (_) {}
        }
      }
    }

    Map<String, Map<String, int>> overrides = {};
    final rawOverrides = prefs.getString('ClassEndOverrides_v1');
    if (rawOverrides != null && rawOverrides.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawOverrides);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.value is Map) {
              overrides[entry.key.toString()] = {
                for (final k in (entry.value as Map).entries)
                  if (k.value is int) k.key.toString(): k.value as int,
              };
            }
          }
        }
      } catch (_) {}
    }

    final downloadedThemes = prefs.getStringList('THEME_ThemesJsonBatch') ?? const <String>[];

    final safePrefs = <String, dynamic>{};
    void putIfPresent(String key) {
      if (_forbiddenCredentialKeys.contains(key)) return;
      final val = prefs.get(key);
      if (val is bool || val is int || val is double || val is String) {
        safePrefs[key] = val;
      }
    }

    const safeKeys = [
      'THEME_AppTheme',
      'FontScale',
      'DegreeCreditTarget',
      'SETTING_IsFamilyFriendlyLoading',
      'SETTING_IsNeedExamNotifications',
      'SETTING_IsNeedClassNotifications',
      'SETTING_IsNeedGradeNotifications',
      'SETTING_IsNeedMailNotifications',
    'SETTING_IsNeedOfferedGradeNotifications',
      'SETTING_IsNeedPaymentsNotifications',
      'SETTING_IsNeedPeriodsNotifications',
      'SETTING_BackgroundGradeCheckMinutes',
      'SETTING_ClassReminderMinutes',
      'SETTING_AlwaysShowPayments',
      'SETTING_BiometricLock',
      'SETTING_NeedHaptics',
      'SETTING_UserWeekOffset',
      'SETTING_ShowTimetableShareButton',
      'SETTING_ShowSemesterPlanner',
      'SETTING_ClassSilenceEnabled',
      'SETTING_ClassSilenceMode',
      'SETTING_LiveClassNotification',
      'SETTING_NextClassTile',
    ];
    for (final key in [...safeKeys, ...prefs.getKeys().where(isAccountPreference)]) {
      putIfPresent(key);
    }

    return LocalBackupPayload(
      schemaVersion: currentSchemaVersion,
      app: appIdentifier,
      exportedAt: DateTime.now().toUtc().toIso8601String(),
      manualExams: exams,
      photoPayloads: photoPayloads,
      classEndOverrides: overrides,
      hiddenTitles: HiddenClasses.titles,
      hiddenShowInWidget: HiddenClasses.showInWidget,
      downloadedThemes: downloadedThemes,
      preferences: safePrefs,
    );
  }

  static Future<String> buildBackupJson() async {
    final payload = await collectCurrentData();
    return const JsonEncoder.withIndent('  ').convert(payload.toJson());
  }

  static LocalBackupPayload? parseBackupJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['app'] != appIdentifier) return null;
      final version = decoded['schemaVersion'];
      if (version is! int || version != currentSchemaVersion) return null;

      final examsRaw = (decoded['manualExams'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map((e) => ManualExam.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.dateMs > 0)
          .toList();

      final photosRaw = <String, String>{};
      final rawPhotoMap = decoded['photoPayloads'];
      if (rawPhotoMap is Map) {
        for (final e in rawPhotoMap.entries) {
          if (e.value is String && (e.value as String).isNotEmpty) {
            photosRaw[_safeBasename(e.key.toString())] = e.value as String;
          }
        }
      }

      final overrides = <String, Map<String, int>>{};
      final rawOverrides = decoded['classEndOverrides'];
      if (rawOverrides is Map) {
        for (final entry in rawOverrides.entries) {
          if (entry.value is Map) {
            final inner = <String, int>{};
            for (final k in (entry.value as Map).entries) {
              if (k.value is num) {
                inner[k.key.toString()] = (k.value as num).toInt().clamp(0, 59);
              }
            }
            if (inner.isNotEmpty) {
              overrides[entry.key.toString()] = inner;
            }
          }
        }
      }

      final hiddenMap = decoded['hiddenClasses'];
      final hiddenTitles = <String>[];
      var hiddenShowInWidget = false;
      if (hiddenMap is Map) {
        final rawTitles = hiddenMap['titles'];
        if (rawTitles is List) {
          for (final t in rawTitles) {
            final s = t.toString().trim();
            if (s.isNotEmpty) hiddenTitles.add(s);
          }
        }
        hiddenShowInWidget = hiddenMap['showInWidget'] == true;
      }

      final downloadedThemes = (decoded['downloadedThemes'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .where(_isUsableTheme)
          .take(_maxThemes)
          .toList();

      final prefs = <String, dynamic>{};
      final rawPrefs = decoded['preferences'];
      if (rawPrefs is Map) {
        for (final entry in rawPrefs.entries) {
          final k = entry.key.toString();
          final clean = sanitizePreference(k, entry.value);
          if (clean != null) prefs[k] = clean;
        }
      }

      return LocalBackupPayload(
        schemaVersion: version,
        app: appIdentifier,
        exportedAt: (decoded['exportedAt'] ?? '').toString(),
        manualExams: examsRaw,
        photoPayloads: photosRaw,
        classEndOverrides: overrides,
        hiddenTitles: hiddenTitles,
        hiddenShowInWidget: hiddenShowInWidget,
        downloadedThemes: downloadedThemes,
        preferences: prefs,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> applyBackup(
    LocalBackupPayload payload, {
    Directory? photoDocsDir,
    bool reschedule = true,
    bool reloadDataCache = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    // 1. Restore photos to safe local directory and rewrite exam photoPaths.
    final restoredPathByBasename = <String, String>{};
    String examsDirPath = '';
    final hasPhotoWork = payload.photoPayloads.isNotEmpty ||
        payload.manualExams.any((e) => e.photoPaths.isNotEmpty);
    if (!AppPlatform.isWeb && hasPhotoWork) {
      final docs = photoDocsDir ?? await getApplicationDocumentsDirectory();
      examsDirPath = '${docs.path}/exams';
    }
    if (!AppPlatform.isWeb && payload.photoPayloads.isNotEmpty) {
      final examsDir = Directory(examsDirPath);
      if (!await examsDir.exists()) {
        await examsDir.create(recursive: true);
      }
      for (final entry in payload.photoPayloads.entries) {
        try {
          final bytes = base64Decode(entry.value);
          if (bytes.length > maxPhotoBytes) continue;
          final target = File('${examsDir.path}/${_safeBasename(entry.key)}');
          await target.writeAsBytes(bytes, flush: true);
          restoredPathByBasename[entry.key] = target.path;
        } catch (_) {}
      }
    }

    final restoredExams = [
      for (final exam in payload.manualExams)
        ManualExam(
          id: exam.id,
          title: exam.title,
          dateMs: exam.dateMs,
          notes: exam.notes,
          classInstanceId: exam.classInstanceId,
          subjectTitle: exam.subjectTitle,
          photoPaths: [
            for (final p in exam.photoPaths)
              if (restoredPathByBasename.containsKey(_safeBasename(p)))
                restoredPathByBasename[_safeBasename(p)]!
              else if (!AppPlatform.isWeb && _isInsideDir(p, examsDirPath) && File(p).existsSync())
                p,
          ],
          remindEveningBefore: exam.remindEveningBefore,
          remindOneHourBefore: exam.remindOneHourBefore,
        ),
    ];
    await prefs.setString(
      'ManualExams_v1',
      jsonEncode([for (final e in restoredExams) e.toJson()]),
    );
    await ManualExams.load();

    // 2. Restore ClassEndOverrides.
    await prefs.setString('ClassEndOverrides_v1', jsonEncode(payload.classEndOverrides));
    await ClassEndOverrides.load();

    // 3. Restore DownloadedThemes & safe preferences.
    final themes = payload.downloadedThemes.where(_isUsableTheme).take(_maxThemes).toList();
    if (themes.isNotEmpty) {
      await prefs.setStringList('THEME_ThemesJsonBatch', themes);
    }

    // Re-checked here as well as in parseBackupJson: a payload can be built by hand.
    for (final entry in payload.preferences.entries) {
      final key = entry.key;
      final val = sanitizePreference(key, entry.value);
      if (val == null) continue;
      if (val is int) {
        await prefs.setInt(key, val);
      } else if (val is double) {
        await prefs.setDouble(key, val);
      } else if (val is String) {
        await prefs.setString(key, val);
      }
    }

    // 4. Restore HiddenClasses.
    await HiddenClasses.load();
    for (final existing in List<String>.from(HiddenClasses.titles)) {
      await HiddenClasses.unhide(existing);
    }
    if (payload.hiddenTitles.isNotEmpty) {
      await HiddenClasses.hide(payload.hiddenTitles);
    }
    await HiddenClasses.setShowInWidget(payload.hiddenShowInWidget);

    if (reloadDataCache) {
      await storage.DataCache.loadData();
      await storage.DataCache.loadThemeOnly();
    }

    if (reschedule) {
      await ManualExams.rescheduleNotifications();
      await TimetableSync.reapply();
    }
  }

  static Future<bool> exportToFile(String dialogTitle) async {
    final jsonStr = await buildBackupJson();
    final bytes = Uint8List.fromList(utf8.encode(jsonStr));
    final today = DateTime.now().toIso8601String().split('T').first;
    final filename = 'NHNK-backup-$today.nhnk';

    try {
      final uri = await FilePicker.saveFile(
        dialogTitle: dialogTitle,
        fileName: filename,
        mimeType: 'application/json',
        bytes: bytes,
      );
      // Null is the user cancelling the dialog: nothing is written anywhere.
      // (It used to fall through, write the backup, notes and photos included,
      // to the temp dir and open it in some other app.)
      return uri != null;
    } catch (_) {
      // No save dialog on this device; fall back to handing the file to an app.
    }

    if (!AppPlatform.isWeb) {
      final tempDir = await getTemporaryDirectory();
      final f = File('${tempDir.path}/$filename');
      await f.writeAsBytes(bytes, flush: true);
      final res = await OpenFilex.open(f.path, type: 'application/json');
      return res.type == ResultType.done;
    }
    return false;
  }

  static Future<LocalBackupPayload?> pickBackupFile(String dialogTitle) async {
    final file = await FilePicker.pickFile(
      dialogTitle: dialogTitle,
      type: FileType.any,
    );
    if (file == null || file.path == null || file.path!.isEmpty) return null;
    final source = File(file.path!);
    if (await source.length() > maxBackupBytes) return null;
    final String raw;
    try {
      raw = await source.readAsString();
    } catch (_) {
      return null; // not a text file, such as a photo picked by mistake
    }
    if (raw.isEmpty) return null;
    return parseBackupJson(raw);
  }
}
