import 'dart:convert';

import 'package:home_widget/home_widget.dart';

import 'API/api_coms.dart' as api;
import 'class_end_overrides.dart';
import 'hidden_classes.dart';
import 'language.dart';
import 'platform_support.dart';
import 'storage.dart' as storage;

/// One class as the native side sees it: epoch millis, subject and room.
class LiveClassSlot {
  final int start;
  final int end;
  final String title;
  final String room;

  const LiveClassSlot(this.start, this.end, this.title, this.room);

  Map<String, Object> toJson() =>
      {'start': start, 'end': end, 'title': title, 'room': room};

  @override
  String toString() => 'LiveClassSlot($title, $start-$end, $room)';
}

/// Feeds the ongoing "current class" notification and the next-class Quick Settings tile.
///
/// Dart only writes the upcoming classes to SharedPreferences ([payloadKey]) and pokes
/// LiveClassReceiver. Everything time-driven (posting at class start, removing at the end,
/// rescheduling after boot) happens natively with exact alarms, so nothing here runs on a
/// timer. See android/.../LiveClassManager.java.
class LiveClass {
  static const receiver = 'hu.bali0531.nhnk.app.LiveClassReceiver';
  static const payloadKey = 'LiveClassPayload';

  /// The notification appears this long before a class starts.
  static const leadMinutes = 10;
  static const _horizonMs = 8 * 24 * 60 * 60 * 1000;
  static const _maxSlots = 80;

  static bool get isSupported => AppPlatform.isAndroid;

  static String _cleanRoom(String? room) {
    final value = (room ?? '').trim();
    if (value.isEmpty || value == 'NULL' || value == 'Nincs terem') return '';
    return value;
  }

  /// Classes that are not over yet and start within the next week, sorted, without
  /// tasks, hidden classes or duplicates. Exams stay: they are timed sessions too.
  static List<LiveClassSlot> computeSlots(
    List<api.CalendarEntry> entries, {
    DateTime? now,
    bool Function(api.CalendarEntry)? isHidden,
    int Function(api.CalendarEntry)? effectiveEndMs,
    String? Function(api.CalendarEntry)? roomFor,
  }) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final hiddenFn = isHidden ?? HiddenClasses.isHidden;
    final endFn = effectiveEndMs ?? ClassEndOverrides.effectiveEndMs;
    final seen = <String>{};
    final out = <LiveClassSlot>[];
    for (final entry in entries) {
      if (entry.isTask || hiddenFn(entry)) continue;
      final end = endFn(entry);
      if (end <= nowMs || end <= entry.startEpoch) continue;
      if (entry.startEpoch > nowMs + _horizonMs) continue;
      if (!seen.add('${entry.startEpoch}|$end|${entry.title}')) continue;
      final room = _cleanRoom(roomFor?.call(entry));
      out.add(LiveClassSlot(entry.startEpoch, end, entry.title,
          room.isNotEmpty ? room : _cleanRoom(entry.location)));
    }
    out.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.end.compareTo(b.end);
    });
    return out.length > _maxSlots ? out.sublist(0, _maxSlots) : out;
  }

  /// The class the notification shows: running now, or starting within [leadMinutes].
  /// Mirrors LiveClassManager.current.
  static LiveClassSlot? current(List<LiveClassSlot> slots, DateTime now) {
    final nowMs = now.millisecondsSinceEpoch;
    for (final slot in slots) {
      if (slot.start - leadMinutes * 60000 <= nowMs && nowMs < slot.end) {
        return slot;
      }
    }
    return null;
  }

  /// The class the tile shows: the running one, otherwise the next to start.
  /// Mirrors LiveClassManager.upcoming.
  static LiveClassSlot? upcoming(List<LiveClassSlot> slots, DateTime now) {
    final nowMs = now.millisecondsSinceEpoch;
    for (final slot in slots) {
      if (slot.end > nowMs) return slot;
    }
    return null;
  }

  /// The class after [slot] on the same day, for the notification's "Next:" line.
  /// Classes wholly inside [slot] are skipped. Mirrors LiveClassManager.post.
  static LiveClassSlot? nextSameDay(
      List<LiveClassSlot> slots, LiveClassSlot slot) {
    final day = DateTime.fromMillisecondsSinceEpoch(slot.start);
    for (final other in slots) {
      if (other.start <= slot.start) continue;
      if (other.start < slot.end && other.end <= slot.end) continue;
      final otherDay = DateTime.fromMillisecondsSinceEpoch(other.start);
      if (otherDay.year == day.year &&
          otherDay.month == day.month &&
          otherDay.day == day.day) {
        return other;
      }
      return null;
    }
    return null;
  }

  /// The JSON LiveClassManager.readState parses. With both features off the class list is
  /// left out, so nothing about the timetable sits in preferences for no reason.
  static Map<String, Object> buildPayload({
    required List<LiveClassSlot> slots,
    required bool notification,
    required bool tile,
    required String language,
    required String account,
    required String institution,
    required DateTime writtenAt,
  }) {
    final any = notification || tile;
    return {
      'v': 1,
      'writtenAt': writtenAt.millisecondsSinceEpoch,
      'language': language,
      'account': account,
      'institution': institution,
      'notification': notification,
      'tile': tile,
      'leadMinutes': leadMinutes,
      'classes': any ? [for (final slot in slots) slot.toJson()] : const [],
    };
  }

  static Future<String?> _cachedRoom(api.CalendarEntry entry) async {
    final id = entry.classInstanceId;
    if (id == null || id.isEmpty) return null;
    return storage.getString('room_$id');
  }

  /// Writes the payload for [entries] and lets the native side reschedule. Safe to call
  /// from the Workmanager isolate.
  static Future<void> sync(List<api.CalendarEntry> entries) async {
    if (!isSupported) return;
    final notification = storage.DataCache.getLiveClassNotificationEnabled();
    final tile = storage.DataCache.getNextClassTileEnabled();
    var slots = const <LiveClassSlot>[];
    if (notification || tile) {
      await HiddenClasses.load();
      await ClassEndOverrides.load();
      final rooms = <api.CalendarEntry, String?>{};
      for (final entry in entries) {
        rooms[entry] = await _cachedRoom(entry);
      }
      slots = computeSlots(entries, roomFor: (entry) => rooms[entry]);
    }
    final payload = buildPayload(
      slots: slots,
      notification: notification,
      tile: tile,
      language: AppStrings.getCurrentLangCode(),
      account: storage.DataCache.getUsername() ?? '',
      institution: storage.DataCache.getInstituteUrl() ?? '',
      writtenAt: DateTime.now(),
    );
    try {
      await storage.saveString(payloadKey, jsonEncode(payload));
      await poke();
    } catch (_) {}
  }

  /// Makes LiveClassReceiver re-read the payload (or notice it is gone after a logout).
  static Future<void> poke() async {
    if (!isSupported) return;
    try {
      await HomeWidget.updateWidget(qualifiedAndroidName: receiver);
    } catch (_) {}
  }
}
