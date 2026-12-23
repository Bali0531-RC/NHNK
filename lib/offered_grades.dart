import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;
import 'language.dart';
import 'notifications.dart';
import 'storage.dart' as storage;

/// A grade a teacher has offered ("megajánlott jegy") that the student still has
/// to accept or reject in Neptun.
class OfferedGrade {
  final String id;
  final String subjectName;
  final String subjectCode;
  final String grade;
  final DateTime? deadline;

  const OfferedGrade({
    required this.id,
    required this.subjectName,
    required this.subjectCode,
    required this.grade,
    required this.deadline,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'subjectName': subjectName,
        'subjectCode': subjectCode,
        'grade': grade,
        'deadlineMs': deadline?.millisecondsSinceEpoch,
      };

  factory OfferedGrade.fromJson(Map<String, dynamic> j) {
    final ms = (j['deadlineMs'] as num?)?.toInt();
    return OfferedGrade(
      id: (j['id'] ?? '').toString(),
      subjectName: (j['subjectName'] ?? '').toString(),
      subjectCode: (j['subjectCode'] ?? '').toString(),
      grade: (j['grade'] ?? '').toString(),
      deadline: ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms),
    );
  }
}

class OfferedGrades {
  static const String path =
      'OfferedGrades/GetOfferedGrades?sortAndPage.firstRow=0&sortAndPage.lastRow=50';
  static const String _cacheKey = 'OfferedGrades_cache';
  /// v2: the first version stored Neptun ids, which change with every sign-in. Under
  /// a new key the first run records what is there without announcing it again.
  static const String _seenKey = 'OfferedGrades_seen_v2';

  static const _nameKeys = ['subjectName', 'title', 'name'];
  static const _codeKeys = ['subjectCode', 'code'];
  // Field names seen in a cached Neptun web bundle (not a live response, so the
  // older guesses stay as fallbacks): subjectName, subjectCode, result, tutor,
  // resultDate and term, rows keyed by indexLineEntryId. resultDate is when the
  // grade was offered, not a deadline.
  static const _gradeKeys = ['result', 'grade', 'gradeValue', 'offeredGrade', 'value', 'text'];
  static const _deadlineKeys = ['deadline', 'deadLine', 'acceptDeadline', 'validTo', 'toDate'];
  static const _idKeys = ['indexLineEntryId', 'id', 'offeredGradeId'];

  static String _firstString(Map m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v == null || v is Map || v is List) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty && s != 'null') return s;
    }
    return '';
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    if (v is num) {
      if (v <= 0) return null;
      // Seconds vs milliseconds since the epoch.
      final ms = v < 100000000000 ? v.toInt() * 1000 : v.toInt();
      return DateTime.fromMillisecondsSinceEpoch(ms);
    }
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    final asNum = num.tryParse(s);
    if (asNum != null) return _parseDate(asNum);
    final dotted = RegExp(r'^(\d{4})\.\s*(\d{1,2})\.\s*(\d{1,2})').firstMatch(s);
    if (dotted != null) {
      return DateTime(int.parse(dotted.group(1)!), int.parse(dotted.group(2)!),
          int.parse(dotted.group(3)!));
    }
    final d = DateTime.tryParse(s);
    return d?.toLocal();
  }

  static List<dynamic> _extractList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      for (final k in const ['offeredGrades', 'gridData', 'items', 'data', 'list', 'result']) {
        final v = data[k];
        if (v is List) return v;
      }
      for (final v in data.values) {
        if (v is List) return v;
      }
    }
    return const [];
  }

  /// Defensive: the real item shape was never seen, so every field is optional
  /// and an unrecognised item falls back to its raw text instead of throwing.
  static List<OfferedGrade> parse(dynamic data) {
    final out = <OfferedGrade>[];
    try {
      for (final raw in _extractList(data)) {
        final g = _parseOne(raw);
        if (g != null) out.add(g);
      }
    } catch (_) {}
    return out;
  }

  static OfferedGrade? _parseOne(dynamic raw) {
    if (raw == null) return null;
    if (raw is! Map) {
      final s = raw.toString().trim();
      if (s.isEmpty) return null;
      return OfferedGrade(id: 'raw|$s', subjectName: s, subjectCode: '', grade: '', deadline: null);
    }
    var name = _firstString(raw, _nameKeys);
    final code = _firstString(raw, _codeKeys);
    final grade = _firstString(raw, _gradeKeys);
    DateTime? deadline;
    for (final k in _deadlineKeys) {
      deadline = _parseDate(raw[k]);
      if (deadline != null) break;
    }
    if (name.isEmpty && code.isEmpty && grade.isEmpty) {
      if (raw.isEmpty) return null;
      String text;
      try {
        text = jsonEncode(raw);
      } catch (_) {
        text = raw.toString();
      }
      name = text.length > 120 ? text.substring(0, 120) : text;
    }
    var id = _firstString(raw, _idKeys);
    if (id.isEmpty) id = '${code.isEmpty ? name : code}|$grade';
    return OfferedGrade(
        id: id, subjectName: name, subjectCode: code, grade: grade, deadline: deadline);
  }

  static const _monthsHu = ['jan.', 'febr.', 'márc.', 'ápr.', 'máj.', 'jún.',
      'júl.', 'aug.', 'szept.', 'okt.', 'nov.', 'dec.'];
  static const _monthsEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String formatMessage(OfferedGrade g, {required bool hu}) {
    final label = g.subjectName.isNotEmpty ? g.subjectName : g.subjectCode;
    final buf = StringBuffer(hu ? 'Megajánlott jegy' : 'Offered grade');
    if (g.grade.isNotEmpty) buf.write(': ${g.grade}');
    if (label.isNotEmpty) buf.write(g.grade.isNotEmpty ? ' – $label' : ': $label');
    final d = g.deadline;
    if (d != null) {
      buf.write(hu
          ? ' (elfogadás: ${_monthsHu[d.month - 1]} ${d.day}-ig)'
          : ' (accept by ${_monthsEn[d.month - 1]} ${d.day})');
    }
    return buf.toString();
  }

  static List<OfferedGrade> demo() => [
        OfferedGrade(
          id: 'demo-offered-1',
          subjectName: 'Diszkrét matematika',
          subjectCode: 'IB101',
          grade: '4',
          deadline: DateTime.now().add(const Duration(days: 5)),
        ),
      ];

  static Future<List<OfferedGrade>> readCached() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => OfferedGrade.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  /// Fetches (or returns the demo/cached list). A failed request keeps the cache.
  static Future<List<OfferedGrade>> fetch() async {
    if (storage.DataCache.getIsDemoAccount() ?? false) return demo();
    if (!storage.DataCache.getIsModernApi()) return readCached();
    final data = await api.NeptunModernClient.getData(path);
    if (data == null) return readCached();
    final items = parse(data);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(items.map((e) => e.toJson()).toList()));
    return items;
  }

  /// Items not yet announced. `seen == null` means the first run: nothing is
  /// reported so enabling the feature cannot flood the user.
  static String seenKey(OfferedGrade g) =>
      '${g.subjectCode.isEmpty ? g.subjectName.trim() : g.subjectCode}|${g.grade}';

  static List<OfferedGrade> findNew(Set<String>? seen, List<OfferedGrade> fresh) {
    if (seen == null) return const [];
    return fresh.where((g) => !seen.contains(seenKey(g))).toList();
  }

  /// Called from the periodic background job.
  static Future<void> checkAndNotify() async {
    if (!(storage.DataCache.getNeedOfferedGradeNotifications() ?? true)) return;
    final data = await api.NeptunModernClient.getData(path);
    if (data == null) return;
    final fresh = parse(data);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(fresh.map((e) => e.toJson()).toList()));

    final stored = prefs.getStringList(_seenKey);
    final pending = findNew(stored?.toSet(), fresh);
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    for (final g in pending) {
      await AppNotifications.showNotification(
        hu ? 'Megajánlott jegy érkezett!' : 'You have an offered grade!',
        formatMessage(g, hu: hu),
      );
    }
    await prefs.setStringList(
        _seenKey, {...?stored, ...fresh.map(seenKey)}.toList());
  }

  /// Turning the alerts back on re-seeds silently on the next run.
  static Future<void> resetSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_seenKey);
  }
}
