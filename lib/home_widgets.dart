import 'TimetableElements/class_text.dart';
import 'dart:convert';

import 'package:home_widget/home_widget.dart';

import 'API/api_coms.dart' as api;
import 'Misc/average_calculator.dart';
import 'language.dart';
import 'manual_exams.dart';
import 'platform_support.dart';
import 'storage.dart' as storage;

/// One row of the "Upcoming" home-screen widget.
class WidgetUpcomingItem {
  final int whenMs;
  final String title;
  final String subtitle;

  /// exam, task or manual.
  final String kind;

  const WidgetUpcomingItem(this.whenMs, this.title, this.subtitle, this.kind);
}

/// Payloads for the "Averages & credits" and "Upcoming" widgets.
///
/// The payload builders are pure so they can be tested; the publish methods only
/// read caches and never touch the network, so they are safe in the background
/// isolate, and they do nothing at all when no such widget is placed.
class HomeWidgets {
  static const averagesProvider = 'hu.bali0531.nhnk.app.AveragesWidgetProvider';
  static const upcomingProvider = 'hu.bali0531.nhnk.app.UpcomingWidgetProvider';
  static const averagesKey = 'averages_snapshot';
  static const upcomingKey = 'upcoming_snapshot';
  static const maxUpcoming = 5;
  static const _cumulativeCreditsKey = 'HomeWidgetCumulativeCredits';

  /// "4.35", or null when there is no grade to average yet.
  static String? formatAverage(double value) =>
      value.isNaN || value <= 0 ? null : value.toStringAsFixed(2);

  /// Mirrored by `UpcomingWidgetProvider.countdown` so the text can be refreshed
  /// natively without waking the app; keep the two in step.
  static String countdownText(DateTime when, DateTime now, {required bool hu}) {
    final diff = when.difference(now);
    if (diff.inSeconds <= 0) return hu ? 'most' : 'now';
    // UTC dates so a daylight saving change cannot turn a day into 23 hours.
    final days = DateTime.utc(when.year, when.month, when.day)
        .difference(DateTime.utc(now.year, now.month, now.day))
        .inDays;
    if (days <= 0) {
      if (diff.inMinutes < 60) {
        final minutes = diff.inMinutes < 1 ? 1 : diff.inMinutes;
        return hu ? '$minutes perc' : '$minutes min';
      }
      return hu ? '${diff.inHours} óra' : '${diff.inHours} h';
    }
    if (days == 1) return hu ? 'holnap' : 'tomorrow';
    return hu ? '$days nap' : '$days days';
  }

  /// Future items only, soonest first, duplicates (same time and title) dropped.
  static List<WidgetUpcomingItem> selectUpcoming(
    Iterable<WidgetUpcomingItem> items,
    DateTime now, {
    int limit = maxUpcoming,
  }) {
    final seen = <String>{};
    final sorted = items
        .where((item) => item.whenMs > now.millisecondsSinceEpoch)
        .toList()
      ..sort((a, b) => a.whenMs.compareTo(b.whenMs));
    return [
      for (final item in sorted)
        if (seen.add('${item.whenMs}|${item.title}')) item
    ].take(limit).toList();
  }

  static Map<String, dynamic> _envelope(DateTime now, String language) => {
        'writtenAt': now.millisecondsSinceEpoch,
        'language': language,
        'account': storage.DataCache.getUsername() ?? '',
        'institution': storage.DataCache.getInstituteUrl() ?? '',
      };

  static Map<String, dynamic> averagesPayload({
    required Iterable<MarkbookGrade> subjects,
    required int? cumulativeCredits,
    required DateTime now,
    required String language,
    Map<String, dynamic>? envelope,
  }) {
    final averages = calculateMarkbookAverages(subjects);
    return {
      ...(envelope ?? _envelope(now, language)),
      'language': language,
      'average': formatAverage(averages.weighted),
      'creditIndex': averages.gradedCredits == 0
          ? null
          : formatAverage(averages.creditIndex),
      'gradedCredits': averages.gradedCredits,
      'cumulativeCredits': cumulativeCredits,
    };
  }

  static Map<String, dynamic> upcomingPayload({
    required Iterable<WidgetUpcomingItem> items,
    required DateTime now,
    required String language,
    Map<String, dynamic>? envelope,
  }) {
    final hu = language == 'hu';
    final chosen = selectUpcoming(items, now);
    return {
      ...(envelope ?? _envelope(now, language)),
      'language': language,
      'items': [
        for (final item in chosen)
          {
            'when': item.whenMs,
            'title': item.title,
            'subtitle': item.subtitle,
            'kind': item.kind,
            'countdown': countdownText(
                DateTime.fromMillisecondsSinceEpoch(item.whenMs), now,
                hu: hu),
          }
      ],
    };
  }

  static Future<bool> _placed(String provider) async {
    if (!AppPlatform.isAndroid) return false;
    try {
      final name = provider.substring(provider.lastIndexOf('.') + 1);
      final widgets = await HomeWidget.getInstalledWidgets();
      return widgets.any((w) => (w.androidClassName ?? '').endsWith(name));
    } catch (_) {
      return false;
    }
  }

  static Future<void> publishAll() async {
    await publishAverages();
    await publishUpcoming();
  }

  /// Remembers the all-terms total whenever the full history is at hand (the
  /// statistics page), because the background isolate must not refetch it.
  static Future<void> rememberCumulativeCredits(int credits) async {
    await storage.saveInt(_cumulativeCreditsKey, credits);
    await publishAverages();
  }

  static Future<void> publishAverages() async {
    try {
      if (!await _placed(averagesProvider)) return;
      final rows = <MarkbookGrade>[];
      final len = await storage.getInt('CachedMarkbookLength') ?? 0;
      for (var i = 0; i < len; i++) {
        final raw = await storage.getString('CachedMarkbook_$i');
        if (raw == null) continue;
        final s = api.Subject(false, 0, 'NULL', 0, 0, 0).fillWithExisting(raw);
        if (s.name == 'ERROR') continue;
        rows.add((
          credit: s.credit,
          grade: s.grade,
          completed: s.completed,
          ghostGrade: -1
        ));
      }
      final payload = averagesPayload(
        subjects: rows,
        cumulativeCredits: await storage.getInt(_cumulativeCreditsKey),
        now: DateTime.now(),
        language: AppStrings.getCurrentLangCode(),
      );
      await HomeWidget.saveWidgetData(averagesKey, jsonEncode(payload));
      await HomeWidget.updateWidget(qualifiedAndroidName: averagesProvider);
    } catch (_) {}
  }

  /// A placed Upcoming widget that has never been told whether exams are coming.
  static Future<bool> needsExamLookup() async =>
      await _placed(upcomingProvider) &&
      await storage.getInt(api.CalendarRequest.upcomingCheckedKey) == null;

  static Future<void> publishUpcoming() async {
    try {
      if (!await _placed(upcomingProvider)) return;
      final items = <WidgetUpcomingItem>[];
      for (final e in await api.CalendarRequest.readCachedUpcoming()) {
        final room = displayRoom(e.location);
        items.add(WidgetUpcomingItem(
            e.startEpoch,
            e.title,
            room.isNotEmpty ? room : displayTeachers(e.teacher),
            e.isExam ? 'exam' : 'task'));
      }
      for (final exam in await ManualExams.load()) {
        items.add(WidgetUpcomingItem(exam.dateMs, exam.title, exam.notes, 'manual'));
      }
      // Empty because nothing was looked up yet is not "nothing coming up":
      // without a snapshot the widget asks for the app to be opened.
      final unknown = items.isEmpty &&
          await storage.getInt(api.CalendarRequest.upcomingCheckedKey) == null;
      final payload = unknown
          ? null
          : jsonEncode(upcomingPayload(
              items: items,
              now: DateTime.now(),
              language: AppStrings.getCurrentLangCode(),
            ));
      await HomeWidget.saveWidgetData<String>(upcomingKey, payload);
      await HomeWidget.updateWidget(qualifiedAndroidName: upcomingProvider);
    } catch (_) {}
  }

  /// Logout: drop the data and re-render so the widgets show the sign-in state.
  static Future<void> clear() async {
    if (!AppPlatform.isAndroid) return;
    try {
      await HomeWidget.saveWidgetData<String>(averagesKey, null);
      await HomeWidget.saveWidgetData<String>(upcomingKey, null);
      await HomeWidget.updateWidget(qualifiedAndroidName: averagesProvider);
      await HomeWidget.updateWidget(qualifiedAndroidName: upcomingProvider);
    } catch (_) {}
  }
}
