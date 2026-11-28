import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;

enum CourseKind { all, theory, practice, lab }

class ClassEndOverrides {
  static const String _prefsKey = 'ClassEndOverrides_v1';
  static Map<String, Map<String, int>> _overrides = {};
  static bool _loaded = false;

  static String _normalizeSubject(String raw) {
    var out = raw.toLowerCase().trim();
    final paren = out.indexOf('(');
    if (paren > 0) out = out.substring(0, paren);
    return out.replaceAll(RegExp(r'[^a-z0-9áéíóöőúüű]'), '');
  }

  static CourseKind classify(String text) {
    final lower = text.toLowerCase();
    if (RegExp(r'labor|lab\b|praktikum').hasMatch(lower)) {
      return CourseKind.lab;
    }
    if (RegExp(r'gyakorlat|gyak\b|practice|seminar|übung').hasMatch(lower)) {
      return CourseKind.practice;
    }
    if (RegExp(r'előadás|ea\b|lecture|theory|vorlesung').hasMatch(lower)) {
      return CourseKind.theory;
    }
    return CourseKind.all;
  }

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      _overrides = {};
      _loaded = true;
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final next = <String, Map<String, int>>{};
        for (final entry in decoded.entries) {
          final key = entry.key.toString();
          if (entry.value is Map) {
            final kinds = <String, int>{};
            for (final kEntry in (entry.value as Map).entries) {
              final val = kEntry.value;
              if (val is int && val >= 0 && val <= 59) {
                kinds[kEntry.key.toString()] = val;
              }
            }
            if (kinds.isNotEmpty) next[key] = kinds;
          }
        }
        _overrides = next;
      }
    } catch (_) {
      _overrides = {};
    }
    _loaded = true;
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_overrides));
  }

  static int? getMinute(String subject, CourseKind kind) {
    final key = _normalizeSubject(subject);
    if (key.isEmpty) return null;
    final map = _overrides[key];
    if (map == null) return null;
    return map[kind.name] ?? map[CourseKind.all.name];
  }

  static int? getExactMinute(String subject, CourseKind kind) {
    final key = _normalizeSubject(subject);
    if (key.isEmpty) return null;
    return _overrides[key]?[kind.name];
  }

  static Future<void> setMinute(String subject, CourseKind kind, int? minute) async {
    if (!_loaded) await load();
    final key = _normalizeSubject(subject);
    if (key.isEmpty) return;
    final current = Map<String, int>.from(_overrides[key] ?? const {});
    if (minute == null) {
      current.remove(kind.name);
    } else {
      current[kind.name] = minute.clamp(0, 59);
    }
    if (current.isEmpty) {
      _overrides.remove(key);
    } else {
      _overrides[key] = current;
    }
    await _save();
  }

  static int effectiveEndMs(api.CalendarEntry entry) {
    if (entry.isExam || entry.isTask) return entry.endEpoch;
    final kind = classify(entry.title);
    final minute = getMinute(entry.title, kind);
    if (minute == null) return entry.endEpoch;

    final end = DateTime.fromMillisecondsSinceEpoch(entry.endEpoch);
    var hour = end.hour;
    if (end.minute == 0 && minute > 0 && hour > 0) {
      hour -= 1;
    }
    final adjusted = DateTime(end.year, end.month, end.day, hour, minute);
    if (adjusted.millisecondsSinceEpoch <= entry.startEpoch) {
      return entry.endEpoch;
    }
    return adjusted.millisecondsSinceEpoch;
  }

  static void resetForTest() {
    _overrides = {};
    _loaded = false;
  }
}
