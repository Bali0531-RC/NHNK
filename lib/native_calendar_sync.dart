import 'background_bridge.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'API/api_coms.dart' as api;
import 'class_end_overrides.dart';
import 'hidden_classes.dart';
import 'language.dart';
import 'platform_support.dart';
import 'storage.dart' as storage;

class SyncableCalendarEvent {
  final String syncKey;
  final String contentHash;
  final String title;
  final String location;
  final String description;
  final int startEpoch;
  final int endEpoch;

  const SyncableCalendarEvent({
    required this.syncKey,
    required this.contentHash,
    required this.title,
    required this.location,
    required this.description,
    required this.startEpoch,
    required this.endEpoch,
  });

  Map<String, Object> toMap() => {
        'syncKey': syncKey,
        'contentHash': contentHash,
        'title': title,
        'location': location,
        'description': description,
        'startEpoch': startEpoch,
        'endEpoch': endEpoch,
      };
}

class ExistingSyncEvent {
  final String id;
  final String syncKey;
  final String contentHash;
  final int startEpoch;

  const ExistingSyncEvent({
    required this.id,
    required this.syncKey,
    required this.contentHash,
    required this.startEpoch,
  });
}

class ReconcilePlan {
  final List<SyncableCalendarEvent> toInsert;
  final List<({String existingId, SyncableCalendarEvent desired})> toUpdate;
  final List<String> toDeleteIds;
  final int unchangedCount;

  const ReconcilePlan({
    required this.toInsert,
    required this.toUpdate,
    required this.toDeleteIds,
    required this.unchangedCount,
  });
}

class CalendarSyncStats {
  final int inserted;
  final int updated;
  final int deleted;
  final int unchanged;

  const CalendarSyncStats({
    this.inserted = 0,
    this.updated = 0,
    this.deleted = 0,
    this.unchanged = 0,
  });

  factory CalendarSyncStats.fromMap(Map<Object?, Object?>? raw) {
    if (raw == null) return const CalendarSyncStats();
    int readInt(String k) => (raw[k] as num?)?.toInt() ?? 0;
    return CalendarSyncStats(
      inserted: readInt('inserted'),
      updated: readInt('updated'),
      deleted: readInt('deleted'),
      unchanged: readInt('unchanged'),
    );
  }
}

class NativeCalendarSync {
  static const MethodChannel _channel = MethodChannel('hu.bali0531.nhnk/calendar_sync');

  static bool get isSupported => AppPlatform.isAndroid;

  static String syncKeyFor(api.CalendarEntry entry) {
    final instanceId = (entry.classInstanceId ?? '').trim();
    if (instanceId.isNotEmpty) {
      return 'nhnk:inst:$instanceId';
    }
    final digest = sha256
        .convert(utf8.encode('${entry.eventType}|${entry.title}|${entry.startEpoch}'))
        .toString()
        .substring(0, 32);
    return 'nhnk:slot:$digest';
  }

  static String contentHashFor({
    required String title,
    required String location,
    required String description,
    required int startEpoch,
    required int endEpoch,
  }) {
    return sha256
        .convert(utf8.encode('$title|$location|$description|$startEpoch|$endEpoch'))
        .toString();
  }

  static List<SyncableCalendarEvent> buildDesiredEvents(
    List<api.CalendarEntry> entries, {
    bool Function(api.CalendarEntry)? isHidden,
    int Function(api.CalendarEntry)? effectiveEndMs,
  }) {
    final hiddenFn = isHidden ?? HiddenClasses.isHidden;
    final endFn = effectiveEndMs ?? ClassEndOverrides.effectiveEndMs;

    final byKey = <String, SyncableCalendarEvent>{};
    for (final entry in entries) {
      if (hiddenFn(entry)) continue;
      final endEpoch = endFn(entry);
      if (endEpoch <= entry.startEpoch) continue;

      final syncKey = syncKeyFor(entry);
      final location = entry.location == 'Nincs terem' ? '' : entry.location;
      final teacher = entry.teacher == '-' ? '' : entry.teacher;
      final description = teacher.isNotEmpty
          ? (entry.subjectCode.isNotEmpty && entry.subjectCode != '-'
              ? '$teacher (${entry.subjectCode})'
              : teacher)
          : (entry.subjectCode != '-' ? entry.subjectCode : '');

      final hash = contentHashFor(
        title: entry.title,
        location: location,
        description: description,
        startEpoch: entry.startEpoch,
        endEpoch: endEpoch,
      );

      byKey[syncKey] = SyncableCalendarEvent(
        syncKey: syncKey,
        contentHash: hash,
        title: entry.title,
        location: location,
        description: description,
        startEpoch: entry.startEpoch,
        endEpoch: endEpoch,
      );
    }

    return byKey.values.toList()..sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
  }

  static ReconcilePlan planReconcile(
    List<ExistingSyncEvent> existing,
    List<SyncableCalendarEvent> desired,
    int windowStartMs,
    int windowEndMs,
  ) {
    final byKey = <String, ExistingSyncEvent>{};
    final toDeleteIds = <String>[];

    for (final row in existing) {
      // No key: added by the user, left alone.
      if (row.syncKey.isEmpty) continue;
      if (byKey.containsKey(row.syncKey)) {
        toDeleteIds.add(row.id);
      } else {
        byKey[row.syncKey] = row;
      }
    }

    final toInsert = <SyncableCalendarEvent>[];
    final toUpdate = <({String existingId, SyncableCalendarEvent desired})>[];
    var unchangedCount = 0;

    for (final item in desired) {
      final prev = byKey.remove(item.syncKey);
      if (prev == null) {
        toInsert.add(item);
      } else if (prev.contentHash == item.contentHash) {
        unchangedCount++;
      } else {
        toUpdate.add((existingId: prev.id, desired: item));
      }
    }

    for (final stale in byKey.values) {
      if (stale.startEpoch >= windowStartMs && stale.startEpoch <= windowEndMs) {
        toDeleteIds.add(stale.id);
      }
    }

    return ReconcilePlan(
      toInsert: toInsert,
      toUpdate: toUpdate,
      toDeleteIds: toDeleteIds,
      unchangedCount: unchangedCount,
    );
  }

  static Future<bool> hasPermission() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestPermission() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Monday 00:00 of the earliest week to the end of the latest one, over the
  /// entries and the [fetched] range. A week whose classes were all cancelled has
  /// no entry to show it was looked at. Needs at least one of the two.
  static ({int start, int end}) syncWindowFor(List<api.CalendarEntry> entries,
      {({DateTime from, DateTime to})? fetched}) {
    var first = fetched?.from.millisecondsSinceEpoch ?? entries.first.startEpoch;
    var last = fetched?.to.millisecondsSinceEpoch ?? entries.first.endEpoch;
    for (final e in entries) {
      if (e.startEpoch < first) first = e.startEpoch;
      if (e.endEpoch > last) last = e.endEpoch;
    }
    final a = DateTime.fromMillisecondsSinceEpoch(first);
    final b = DateTime.fromMillisecondsSinceEpoch(last);
    final monday = DateTime(a.year, a.month, a.day - (a.weekday - 1));
    final nextMonday = DateTime(b.year, b.month, b.day + (8 - b.weekday));
    return (start: monday.millisecondsSinceEpoch, end: nextMonday.millisecondsSinceEpoch);
  }

  /// [fetched] is what was just loaded in full: events there that are not among
  /// [entries] are gone.
  static Future<CalendarSyncStats?> sync(List<api.CalendarEntry> entries,
      {({DateTime from, DateTime to})? fetched}) async {
    if (!isSupported || !storage.DataCache.getNativeCalendarSyncEnabled()) {
      return null;
    }
    // The receiver checks again; in the background there is no channel to ask.
    try {
      if (!(await _channel.invokeMethod<bool>('hasPermission') ?? false)) return null;
    } on MissingPluginException {
      // Carry on to the background hand-over below.
    } catch (_) {
      return null;
    }

    await HiddenClasses.load();
    await ClassEndOverrides.load();
    final desired = buildDesiredEvents(entries);
    if (entries.isEmpty && fetched == null) return const CalendarSyncStats();

    // Whole weeks, not just first-to-last event: a cancelled first or last class
    // otherwise fell outside the window and its event stayed forever.
    final window = syncWindowFor(entries, fetched: fetched);
    final windowStartMs = window.start;
    final windowEndMs = window.end;

    final displayName = AppStrings.getCurrentLangCode() == 'hu' ? 'NHNK Órarend' : 'NHNK Timetable';
    final request = <String, Object>{
      'displayName': displayName,
      'windowStartMs': windowStartMs,
      'windowEndMs': windowEndMs,
      'events': [for (final d in desired) d.toMap()],
    };
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>('syncEvents', request);
      await storage.DataCache.setNativeCalendarLastSyncAt(DateTime.now().millisecondsSinceEpoch);
      return CalendarSyncStats.fromMap(res);
    } on MissingPluginException {
      // In the background; the permission check above already passed or failed
      // on the native side, so just hand the events over.
      await BackgroundBridge.send(BackgroundBridge.calendarKey, request);
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('clearCalendar');
      await storage.DataCache.setNativeCalendarLastSyncAt(0);
    } catch (_) {}
  }
}
