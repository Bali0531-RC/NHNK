import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;
import 'language.dart';
import 'notifications.dart';
import 'platform_support.dart';

class ManualExam {
  final String id;
  final String title;
  final int dateMs;
  final String notes;
  final String? classInstanceId;
  final String? subjectTitle;
  final List<String> photoPaths;
  final bool remindEveningBefore;
  final bool remindOneHourBefore;

  const ManualExam({
    required this.id,
    required this.title,
    required this.dateMs,
    this.notes = '',
    this.classInstanceId,
    this.subjectTitle,
    this.photoPaths = const [],
    this.remindEveningBefore = true,
    this.remindOneHourBefore = true,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'dateMs': dateMs,
        'notes': notes,
        'classInstanceId': classInstanceId,
        'subjectTitle': subjectTitle,
        'photoPaths': photoPaths,
        'remindEveningBefore': remindEveningBefore,
        'remindOneHourBefore': remindOneHourBefore,
      };

  factory ManualExam.fromJson(Map<String, dynamic> json) => ManualExam(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        dateMs: (json['dateMs'] as num?)?.toInt() ?? 0,
        notes: (json['notes'] ?? '').toString(),
        classInstanceId: json['classInstanceId'] as String?,
        subjectTitle: json['subjectTitle'] as String?,
        photoPaths: (json['photoPaths'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList(),
        remindEveningBefore: json['remindEveningBefore'] as bool? ?? true,
        remindOneHourBefore: json['remindOneHourBefore'] as bool? ?? true,
      );
}

class ManualExams {
  static const String _prefsKey = 'ManualExams_v1';
  static const int _notifBucketId = 4;
  static List<ManualExam> _items = [];

  static String _norm(String value) {
    var out = value.toLowerCase().trim();
    final paren = out.indexOf('(');
    if (paren > 0) out = out.substring(0, paren);
    return out.replaceAll(RegExp(r'[^a-z0-9áéíóöőúüű]'), '');
  }

  static List<ManualExam> get items => List.unmodifiable(_items);

  static Future<File?> _mirrorFile() async {
    if (AppPlatform.isWeb) return null;
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      return File('${docsDir.path}/manual_exams.json');
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeMirror(String encoded) async {
    final target = await _mirrorFile();
    if (target == null) return;
    try {
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(target.path);
    } catch (_) {}
  }

  static Future<String?> _readMirror() async {
    final target = await _mirrorFile();
    if (target == null) return null;
    try {
      if (!await target.exists()) return null;
      return await target.readAsString();
    } catch (_) {
      return null;
    }
  }

  static Future<List<ManualExam>> load() async {
    final prefs = await SharedPreferences.getInstance();
    var raw = prefs.getString(_prefsKey);
    // If SharedPreferences lost the key (for example after an update or prefs
    // recovery), fall back to the documents-directory mirror and re-hydrate.
    if (raw == null) {
      final mirrored = await _readMirror();
      if (mirrored != null && mirrored.isNotEmpty) {
        raw = mirrored;
        await prefs.setString(_prefsKey, mirrored);
      }
    }
    if (raw == null || raw.isEmpty) {
      _items = [];
      return items;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _items = decoded
            .whereType<Map>()
            .map((e) => ManualExam.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.id.isNotEmpty && e.dateMs > 0)
            .toList()
          ..sort((a, b) => a.dateMs.compareTo(b.dateMs));
      }
    } catch (_) {
      _items = [];
    }
    return items;
  }

  static Future<void> _persist() async {
    final encoded = jsonEncode(_items.map((e) => e.toJson()).toList());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, encoded);
    await _writeMirror(encoded);
  }

  static Future<void> save(ManualExam exam, {bool reschedule = true}) async {
    await load();
    final idx = _items.indexWhere((e) => e.id == exam.id);
    if (idx >= 0) {
      _items[idx] = exam;
    } else {
      _items.add(exam);
    }
    _items.sort((a, b) => a.dateMs.compareTo(b.dateMs));
    await _persist();
    if (reschedule) {
      await rescheduleNotifications();
    }
  }

  static Future<void> delete(String id, {bool reschedule = true}) async {
    await load();
    final removed = _items.where((e) => e.id == id).toList();
    _items.removeWhere((e) => e.id == id);
    await _persist();
    if (!AppPlatform.isWeb) {
      final stillReferenced = _items.expand((e) => e.photoPaths).toSet();
      for (final exam in removed) {
        for (final path in exam.photoPaths) {
          if (stillReferenced.contains(path)) continue;
          try {
            final f = File(path);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
    if (reschedule) {
      await rescheduleNotifications();
    }
  }

  static List<ManualExam> forClass(api.CalendarEntry entry) {
    final entryTime = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
    final entryNorm = _norm(entry.title);
    const threeDaysMs = 3 * 24 * 60 * 60 * 1000;
    return _items.where((exam) {
      if ((entry.classInstanceId ?? '').isNotEmpty &&
          exam.classInstanceId == entry.classInstanceId &&
          (exam.dateMs - entry.startEpoch).abs() <= threeDaysMs) {
        return true;
      }
      if ((exam.subjectTitle ?? '').isEmpty) return false;
      final examTime = DateTime.fromMillisecondsSinceEpoch(exam.dateMs);
      final sameDay = examTime.year == entryTime.year &&
          examTime.month == entryTime.month &&
          examTime.day == entryTime.day;
      if (!sameDay) return false;
      final examNorm = _norm(exam.subjectTitle!);
      return examNorm.isNotEmpty &&
          (examNorm == entryNorm || examNorm.contains(entryNorm) || entryNorm.contains(examNorm));
    }).toList();
  }

  static Future<String?> copyPickedPhoto(String sourcePath) async {
    if (AppPlatform.isWeb || sourcePath.isEmpty) return null;
    try {
      final source = File(sourcePath);
      if (!await source.exists()) return null;
      final docsDir = await getApplicationDocumentsDirectory();
      final examsDir = Directory('${docsDir.path}/exams');
      if (!await examsDir.exists()) {
        await examsDir.create(recursive: true);
      }
      final ext = sourcePath.contains('.') ? sourcePath.split('.').last : 'jpg';
      final targetPath = '${examsDir.path}/${DateTime.now().microsecondsSinceEpoch}.$ext';
      await source.copy(targetPath);
      return targetPath;
    } catch (_) {
      return null;
    }
  }

  static Future<void> rescheduleNotifications() async {
    if (!AppPlatform.isMobile) return;
    await AppNotifications.cancelScheduledNotifsId(_notifBucketId);
    final now = DateTime.now();
    final hu = AppStrings.getCurrentLangCode() == 'hu';

    for (final exam in _items) {
      final when = DateTime.fromMillisecondsSinceEpoch(exam.dateMs);
      if (!when.isAfter(now)) continue;

      if (exam.remindEveningBefore) {
        final evening = DateTime(when.year, when.month, when.day - 1, 20, 0);
        if (evening.isAfter(now)) {
          await AppNotifications.scheduleNotification(
            hu ? 'ZH / Vizsga holnap' : 'Exam / ZH tomorrow',
            hu
                ? '${exam.title} — holnap ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}'
                : '${exam.title} — tomorrow at ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}',
            evening,
            _notifBucketId,
          );
        }
      }

      if (exam.remindOneHourBefore) {
        final oneHourBefore = when.subtract(const Duration(hours: 1));
        if (oneHourBefore.isAfter(now)) {
          await AppNotifications.scheduleNotification(
            hu ? 'ZH / Vizsga 1 óra múlva' : 'Exam / ZH in 1 hour',
            exam.title,
            oneHourBefore,
            _notifBucketId,
          );
        }
      }
    }
  }

  static void resetForTest() {
    _items = [];
  }
}
