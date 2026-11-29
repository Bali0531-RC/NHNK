import 'dart:convert';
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
    if (!AppPlatform.isWeb) {
      for (final exam in exams) {
        for (final path in exam.photoPaths) {
          final name = _safeBasename(path);
          if (photoPayloads.containsKey(name)) continue;
          try {
            final f = File(path);
            if (!await f.exists()) continue;
            final bytes = await f.readAsBytes();
            if (bytes.length > maxPhotoBytes) continue;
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
      'SETTING_IsNeedPaymentsNotifications',
      'SETTING_IsNeedPeriodsNotifications',
      'SETTING_BackgroundGradeCheckMinutes',
      'SETTING_ClassReminderMinutes',
      'SETTING_AlwaysShowPayments',
      'SETTING_BiometricLock',
      'SETTING_NeedHaptics',
      'SETTING_UserWeekOffset',
      'SETTING_ShowTimetableShareButton',
      'SETTING_ClassSilenceEnabled',
      'SETTING_ClassSilenceMode',
    ];
    for (final key in safeKeys) {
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
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList();

      final prefs = <String, dynamic>{};
      final rawPrefs = decoded['preferences'];
      if (rawPrefs is Map) {
        for (final entry in rawPrefs.entries) {
          final k = entry.key.toString();
          if (_forbiddenCredentialKeys.contains(k)) continue;
          prefs[k] = entry.value;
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
    if (!AppPlatform.isWeb && payload.photoPayloads.isNotEmpty) {
      final docs = photoDocsDir ?? await getApplicationDocumentsDirectory();
      final examsDir = Directory('${docs.path}/exams');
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
              else if (!AppPlatform.isWeb && File(p).existsSync())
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
    if (payload.downloadedThemes.isNotEmpty) {
      await prefs.setStringList('THEME_ThemesJsonBatch', payload.downloadedThemes);
    }

    for (final entry in payload.preferences.entries) {
      final key = entry.key;
      if (_forbiddenCredentialKeys.contains(key)) continue;
      final val = entry.value;
      if (val is bool) {
        await prefs.setBool(key, val);
      } else if (val is int) {
        await prefs.setInt(key, val);
      } else if (val is num && key == 'FontScale') {
        await prefs.setDouble(key, val.toDouble());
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

    final uri = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: filename,
      mimeType: 'application/json',
      bytes: bytes,
    );
    if (uri != null) return true;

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
    final raw = await File(file.path!).readAsString();
    if (raw.isEmpty) return null;
    return parseBackupJson(raw);
  }
}
