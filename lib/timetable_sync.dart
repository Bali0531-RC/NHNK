import 'dart:convert';

import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;
import 'class_silence.dart';
import 'hidden_classes.dart';
import 'native_calendar_sync.dart';
import 'language.dart';
import 'live_class.dart';
import 'notifications.dart';
import 'platform_support.dart';
import 'storage.dart' as storage;

class TimetableSync {
  static const provider = 'hu.bali0531.nhnk.app.TodayWidgetProvider';
  static const snapshotKey = 'calendar_snapshot';
  static const _backgroundKey = 'BackgroundCalendarEntries';

  static Future<bool> hasWidgets() async {
    if (!AppPlatform.isAndroid) return false;
    return (await HomeWidget.getInstalledWidgets()).isNotEmpty;
  }

  static Future<List<api.CalendarEntry>> _savedEntries() async {
    final rows = await storage.getStringList(_backgroundKey) ?? [];
    return [
      for (final row in rows)
        if (row.split('\n').length >= 5)
          api.CalendarEntry('0', '0', 'NULL', 'NULL', false)
              .fillWithExisting(row),
    ];
  }

  /// [later] replaces the saved weeks after this one. A calendar file has them
  /// all locally, and nothing else would ever add them.
  static Future<void> writeCurrentWeek(List<api.CalendarEntry> entries,
      {List<api.CalendarEntry>? later}) async {
    final now = DateTime.now();
    final nextWeek = api.CalendarRequest.weekStartFor(2).millisecondsSinceEpoch;
    final saved = await _savedEntries();
    final combined = [
      ...entries,
      ...later ?? saved.where((entry) => entry.startEpoch >= nextWeek),
    ]..sort((first, second) => first.startEpoch.compareTo(second.startEpoch));

    for (var index = 0; index < entries.length; index++) {
      await storage.saveString(
          'CachedCalendar_$index', entries[index].toString());
    }
    await storage.saveInt('CachedCalendarLength', entries.length);
    await storage.saveString(
        'CalendarCacheTime', DateTime(now.year, now.month, now.day).toString());
    await storage.saveInt('CalendarCacheWrittenAt', now.millisecondsSinceEpoch);
    await storage.DataCache.setHasCachedCalendar(1);
    await storage.saveStringList(
        _backgroundKey, [for (final entry in combined) entry.toString()]);
    await publish(combined, writtenAt: now);
    await ClassSilence.sync(combined);
    await LiveClass.sync(combined);
    await NativeCalendarSync.sync(combined, fetched: _weeks(1, 1));
  }

  static ({DateTime from, DateTime to}) _weeks(int first, int last) => (
        from: api.CalendarRequest.weekStartFor(first),
        to: api.CalendarRequest.weekEndFor(last),
      );

  static Future<void> publish(List<api.CalendarEntry> entries,
      {required DateTime writtenAt}) async {
    if (!AppPlatform.isAndroid) return;
    await HiddenClasses.load();
    final visible = HiddenClasses.forWidget(entries);
    await HomeWidget.saveWidgetData(
        snapshotKey,
        jsonEncode({
          'writtenAt': writtenAt.millisecondsSinceEpoch,
          'language': AppStrings.getCurrentLangCode(),
          'account': storage.DataCache.getUsername() ?? '',
          'institution': storage.DataCache.getInstituteUrl() ?? '',
          'entries': [for (final entry in visible) entry.toString()],
        }));
    await HomeWidget.updateWidget(qualifiedAndroidName: provider);
  }

  /// Re-applies the hidden classes to the widget and the reminders without a network call.
  static Future<void> reapply() async {
    final saved = await _savedEntries();
    if (saved.isEmpty) return;
    final writtenAt = await storage.getInt('CalendarCacheWrittenAt');
    await publish(saved,
        writtenAt: writtenAt == null
            ? DateTime.now()
            : DateTime.fromMillisecondsSinceEpoch(writtenAt));
    await scheduleClasses(saved);
    await ClassSilence.sync(saved);
    await LiveClass.sync(saved);
    await NativeCalendarSync.sync(saved);
  }

  /// This week and next, as the last refresh saved them (this week alone when
  /// nothing is saved yet). Settings toggles schedule from this: with only the
  /// current week, turning a feature on on Sunday left Monday unscheduled.
  static Future<List<api.CalendarEntry>> savedEntries() async {
    final saved = await _savedEntries();
    return saved.isNotEmpty ? saved : readCurrentWeek();
  }

  static Future<List<api.CalendarEntry>> readCurrentWeek() async {
    final length = await storage.getInt('CachedCalendarLength') ?? 0;
    final entries = <api.CalendarEntry>[];
    for (var index = 0; index < length; index++) {
      final raw = await storage.getString('CachedCalendar_$index');
      if (raw == null) continue;
      entries.add(api.CalendarEntry('0', '0', 'NULL', 'NULL', false)
          .fillWithExisting(raw));
    }
    return entries;
  }

  static Future<List<api.CalendarEntry>?> _fetchWeek(int week) async {
    final username = storage.DataCache.getUsername();
    final password = await storage.DataCache.getPassword();
    if (username == null || password == null) return null;
    final raw = await api.CalendarRequest.makeCalendarRequest(
      api.CalendarRequest.getCalendarOneWeekJSON(username, password, week),
      requireSuccess: true,
    );
    return api.CalendarRequest.getCalendarEntriesFromJSON(raw);
  }

  /// Whether anything switched on depends on the timetable staying current while
  /// the app is closed.
  static Future<bool> wantedInBackground() async =>
      (storage.DataCache.getNeedClassNotifications() ?? true) ||
      storage.DataCache.getClassSilenceEnabled() ||
      storage.DataCache.getLiveClassNotificationEnabled() ||
      storage.DataCache.getNextClassTileEnabled() ||
      storage.DataCache.getNativeCalendarSyncEnabled() ||
      await hasWidgets();

  static Future<bool> refresh({
    Future<List<api.CalendarEntry>?> Function(int week)? fetchWeek,
  }) async {
    final session = (
      await storage.getString('Username'),
      await storage.getString('URL'),
      await storage.getInt('HasLogin'),
      await storage.getString('PreferredTrainingKey'),
    );
    final load = fetchWeek ?? _fetchWeek;
    final current = await load(1);
    if (current == null) return false;
    // Next week throws when it failed, and also when it is empty and nothing can
    // confirm that. Either way its saved classes stay, and this week still updates:
    // a holiday week ahead used to stop all background updates.
    List<api.CalendarEntry>? next;
    var nextKept = false;
    try {
      next = await load(2);
    } on StateError {
      nextKept = true;
      final from = api.CalendarRequest.weekStartFor(2).millisecondsSinceEpoch;
      next = [
        for (final entry in await _savedEntries())
          if (entry.startEpoch >= from) entry
      ];
    }
    if (next == null) return false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (session !=
        (
          prefs.getString('Username'),
          prefs.getString('URL'),
          prefs.getInt('HasLogin'),
          // A training switch must not get the old one's classes.
          prefs.getString('PreferredTrainingKey')
        )) return false;
    final entries = [...current, ...next];
    await storage.saveStringList(
        _backgroundKey, [for (final entry in entries) entry.toString()]);
    await writeCurrentWeek(current);
    await scheduleClasses(entries);
    await ClassSilence.sync(entries);
    await LiveClass.sync(entries);
    await NativeCalendarSync.sync(entries,
        fetched: _weeks(1, nextKept ? 1 : 2));
    return true;
  }

  static Future<void> scheduleClasses(List<api.CalendarEntry> entries) async {
    if (!(storage.DataCache.getNeedClassNotifications() ?? true)) {
      await AppNotifications.cancelScheduledNotifsId(1);
      return;
    }
    final nextWeek = api.CalendarRequest.weekStartFor(2).millisecondsSinceEpoch;
    final combined = [
      ...entries,
      ...(await _savedEntries()).where((entry) => entry.startEpoch >= nextWeek)
    ];
    final keep = <int>{};
    final seen = <String>{};
    final hungarian = AppStrings.getCurrentLangCode() == 'hu';
    final reminders = storage.DataCache.getClassReminderMinutes();
    await HiddenClasses.load();
    for (final entry in combined) {
      if (entry.isExam ||
          entry.isTask ||
          HiddenClasses.isHidden(entry) ||
          entry.startEpoch <= DateTime.now().millisecondsSinceEpoch) continue;
      if (!seen.add('${entry.startEpoch}|${entry.endEpoch}|${entry.title}'))
        continue;
      var room = entry.location;
      if (entry.classInstanceId?.isNotEmpty ?? false) {
        final cachedRoom =
            await storage.getString('room_${entry.classInstanceId}');
        if (cachedRoom != null &&
            cachedRoom.isNotEmpty &&
            cachedRoom != 'Nincs terem') room = cachedRoom;
      }
      for (final minutes in reminders) {
        final time = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch)
            .subtract(Duration(minutes: minutes));
        final body = hungarian
            ? (minutes == 0
                ? '"${entry.title}" órád van itt: "$room"!'
                : '"${entry.title}" órád lesz itt: "$room" $minutes perc múlva!')
            : (minutes == 0
                ? '"${entry.title}" is starting in "$room".'
                : '"${entry.title}" starts in $minutes minutes in "$room".');
        final id = await AppNotifications.scheduleNotification(
            hungarian ? 'Óra' : 'Class', body, time, 1);
        if (id != null) keep.add(id);
      }
    }
    await AppNotifications.cancelScheduledNotifsId(1, keep: keep);
  }
}
