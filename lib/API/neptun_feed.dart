import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../storage.dart' as storage;
import 'api_coms.dart';

/// A dashboard task (questionnaire, expiring task, ...) with a deadline.
class FeedTask {
  final String id;
  final String name;
  final DateTime? deadline;
  final String type;
  final String subjectId;

  const FeedTask({required this.id, required this.name, this.deadline, this.type = '', this.subjectId = ''});

  bool get isQuestionnaire => type.toLowerCase().contains('questionnaire');

  String get dedupeKey => id.isNotEmpty
      ? 'id:$id'
      : 'nd:${name.trim().toLowerCase()}|${deadline?.toIso8601String() ?? ''}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'deadline': deadline?.toIso8601String(),
        'type': type,
        'subjectId': subjectId,
      };

  static FeedTask? fromJson(Map<String, dynamic> j) {
    final name = j['name']?.toString() ?? '';
    if (name.isEmpty) return null;
    return FeedTask(
      id: j['id']?.toString() ?? '',
      name: name,
      deadline: j['deadline'] == null ? null : DateTime.tryParse(j['deadline'].toString()),
      type: j['type']?.toString() ?? '',
      subjectId: j['subjectId']?.toString() ?? '',
    );
  }
}

/// A dashboard news item.
class FeedNews {
  final String id;
  final String title;
  final String body;
  final DateTime? date;

  const FeedNews({required this.id, required this.title, required this.body, this.date});

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'date': date?.toIso8601String(),
      };

  static FeedNews? fromJson(Map<String, dynamic> j) {
    final title = j['title']?.toString() ?? '';
    final body = j['body']?.toString() ?? '';
    if (title.isEmpty && body.isEmpty) return null;
    return FeedNews(
      id: j['id']?.toString() ?? '',
      title: title,
      body: body,
      date: j['date'] == null ? null : DateTime.tryParse(j['date'].toString()),
    );
  }
}

class NeptunFeed {
  static const String enabledKey = 'UpcomingFeedEnabled';
  static const String _tasksKey = 'UpcomingFeedTasks_v1';
  static const String _newsKey = 'UpcomingFeedNews_v1';
  static const String _seenKey = 'UpcomingFeedSeenNews_v1';

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? true;
  }

  static Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, value);
  }

  static String? _firstString(Map m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
      if (v is num) return v.toString();
    }
    return null;
  }

  static List _asList(dynamic raw, [List<String> wrapperKeys = const []]) {
    if (raw is List) return raw;
    if (raw is Map) {
      for (final k in wrapperKeys) {
        if (raw[k] is List) return raw[k] as List;
      }
      for (final v in raw.values) {
        if (v is List) return v;
      }
    }
    return const [];
  }

  /// Parses `Dashboard/GetTasks` and `Tasks/GetDashboardExpiringTasksData`.
  /// Unknown shapes are tolerated: anything without a usable name is skipped.
  static List<FeedTask> parseTasks(dynamic raw) {
    final out = <FeedTask>[];
    for (final e in _asList(raw, const ['expiringTasks', 'tasks', 'items'])) {
      if (e is! Map) continue;
      final name = _firstString(e, const ['name', 'taskName', 'title', 'subject', 'subjectName', 'text', 'description']);
      if (name == null) continue;
      final dl = _firstString(e, const ['deadLine', 'taskEndDate', 'deadline', 'dueDate', 'expirationDate', 'expiry', 'endDate', 'end']);
      out.add(FeedTask(
        id: _firstString(e, const ['unipollReportId', 'id', 'taskId']) ?? '',
        name: name,
        deadline: dl == null ? null : DateTime.tryParse(dl),
        type: _firstString(e, const ['taskType', 'type']) ?? '',
        subjectId: _firstString(e, const ['subjectId']) ?? '',
      ));
    }
    return out;
  }

  /// Merges task lists, dropping duplicates (same id, or same name+deadline).
  /// A later duplicate fills in a missing deadline on the earlier one.
  static List<FeedTask> mergeTasks(Iterable<List<FeedTask>> lists) {
    final map = <String, FeedTask>{};
    final byNameDeadline = <String, String>{};
    for (final list in lists) {
      for (final t in list) {
        final nd = '${t.name.trim().toLowerCase()}|${t.deadline?.toIso8601String() ?? ''}';
        final existingKey = map.containsKey(t.dedupeKey) ? t.dedupeKey : byNameDeadline[nd];
        if (existingKey == null) {
          map[t.dedupeKey] = t;
          byNameDeadline[nd] = t.dedupeKey;
        } else {
          final old = map[existingKey]!;
          if (old.deadline == null && t.deadline != null) {
            map[existingKey] = FeedTask(
                id: old.id.isNotEmpty ? old.id : t.id,
                name: old.name,
                deadline: t.deadline,
                type: old.type.isNotEmpty ? old.type : t.type,
                subjectId: old.subjectId.isNotEmpty ? old.subjectId : t.subjectId);
          }
        }
      }
    }
    return map.values.toList();
  }

  /// Tasks that belong on the timeline: with a deadline, not yet passed, soonest first.
  static List<FeedTask> upcomingTasks(List<FeedTask> tasks, DateTime now) {
    final list = tasks.where((t) => t.deadline != null && !t.deadline!.isBefore(now)).toList();
    list.sort((a, b) => a.deadline!.compareTo(b.deadline!));
    return list;
  }

  static String stripHtml(String html) {
    var s = html
        .replaceAll(RegExp(r'<\s*(br|/p|/div|/li|/h\d)\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
    s = s.replaceAll(RegExp(r'[ \t]+\n'), '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return s.trim();
  }

  /// Parses `Dashboard/GetNews`; newest first.
  static List<FeedNews> parseNews(dynamic raw) {
    final out = <FeedNews>[];
    for (final e in _asList(raw, const ['news', 'items'])) {
      if (e is! Map) continue;
      final title = stripHtml(_firstString(e, const ['title', 'subject', 'name', 'header', 'headline']) ?? '');
      final body = stripHtml(_firstString(e, const ['data', 'body', 'text', 'content', 'message', 'description', 'html', 'shortData']) ?? '');
      if (title.isEmpty && body.isEmpty) continue;
      final d = _firstString(e, const ['date', 'created', 'publishDate', 'publishedAt', 'startDate', 'sendDate']);
      final id = _firstString(e, const ['id', 'newsId', 'messageId']) ??
          'h${(title + body + (d ?? '')).hashCode}';
      out.add(FeedNews(
        id: id,
        title: title.isEmpty ? body.split('\n').first : title,
        body: body,
        date: d == null ? null : DateTime.tryParse(d),
      ));
    }
    out.sort((a, b) {
      final x = a.date, y = b.date;
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      return y.compareTo(x);
    });
    return out;
  }

  static Future<({List<FeedTask> tasks, List<FeedNews> news})> loadCached() async {
    final prefs = await SharedPreferences.getInstance();
    List<T> decode<T>(String key, T? Function(Map<String, dynamic>) f) {
      try {
        final raw = prefs.getString(key);
        if (raw == null) return [];
        return (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((m) => f(Map<String, dynamic>.from(m)))
            .whereType<T>()
            .toList();
      } catch (_) {
        return [];
      }
    }

    return (tasks: decode<FeedTask>(_tasksKey, FeedTask.fromJson), news: decode<FeedNews>(_newsKey, FeedNews.fromJson));
  }

  static List<FeedTask> demoTasks(DateTime now) => [
        FeedTask(
          id: 'demo-q1',
          name: 'OKÉ - Oktatói és kurzusértékelő kérdőív',
          deadline: DateTime(now.year, now.month, now.day + 5, 23, 59),
          type: 'Questionnaire',
        ),
        FeedTask(
          id: 'demo-t2',
          name: 'Tárgyfelvétel véglegesítése / Confirm course registration',
          deadline: DateTime(now.year, now.month, now.day + 12, 23, 59),
          type: 'Other',
        ),
      ];

  static List<FeedNews> demoNews(DateTime now) => [
        FeedNews(
          id: 'demo-n1',
          title: 'Vizsgaidőszak tudnivalók / Exam period info',
          body: 'A vizsgaidőszak első hetében a Tanulmányi Osztály ügyfélfogadása rövidített.\n'
              'During the first week of the exam period the Study Office has shortened hours.',
          date: DateTime(now.year, now.month, now.day - 1, 9, 0),
        ),
      ];

  /// Fetches (and caches) tasks and news. Falls back to the cache when offline.
  static Future<({List<FeedTask> tasks, List<FeedNews> news})> fetch() async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      final now = DateTime.now();
      return (tasks: demoTasks(now), news: demoNews(now));
    }
    final results = await Future.wait([
      NeptunModernClient.getData('Dashboard/GetTasks'),
      NeptunModernClient.getData('Tasks/GetDashboardExpiringTasksData'),
      NeptunModernClient.getData('Dashboard/GetNews'),
    ]);
    final cached = await loadCached();
    if (results.every((r) => r == null)) return cached;
    final prefs = await SharedPreferences.getInstance();
    final tasks = (results[0] == null && results[1] == null)
        ? cached.tasks
        : mergeTasks([parseTasks(results[0]), parseTasks(results[1])]);
    final news = results[2] == null ? cached.news : parseNews(results[2]);
    await prefs.setString(_tasksKey, jsonEncode(tasks.map((t) => t.toJson()).toList()));
    await prefs.setString(_newsKey, jsonEncode(news.map((n) => n.toJson()).toList()));
    return (tasks: tasks, news: news);
  }

  static Future<Set<String>> seenNews() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_seenKey) ?? const []).toSet();
  }

  static Future<void> markSeen(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final s = (prefs.getStringList(_seenKey) ?? const []).toSet()..add(id);
    await prefs.setStringList(_seenKey, s.toList());
  }
}
