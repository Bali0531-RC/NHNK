import 'dart:convert';
import 'dart:typed_data';

import 'API/api_coms.dart' as api;
import 'class_end_overrides.dart';
import 'hidden_classes.dart';

/// Encodes a student's weekly busy blocks into a compact privacy-safe string
/// (`NHNK1:<base64url>`) containing zero subject names, rooms, or Neptun IDs,
/// and computes overlapping free time slots across two or more schedules.
class TimetableFreeSlotCodec {
  static const String prefix = 'NHNK1:';
  static const int daysCount = 7; // Mon..Sun
  static const int legacyByteLength = 35; // 5 days * 56 slots / 8
  static const int gridStartHour = 7; // 07:00
  static const int gridEndHour = 21; // 21:00
  static const int slotMinutes = 15;
  static const int slotsPerDay = (gridEndHour - gridStartHour) * (60 ~/ slotMinutes); // 56
  static const int totalSlots = daysCount * slotsPerDay; // 392
  static const int byteLength = totalSlots ~/ 8; // 49

  static WeeklyBusyMask encodeMask(
    List<api.CalendarEntry> entries, {
    bool Function(api.CalendarEntry)? isHidden,
    int Function(api.CalendarEntry)? effectiveEndMs,
  }) {
    final bytes = Uint8List(byteLength);
    final hiddenFn = isHidden ?? HiddenClasses.isHidden;
    final endFn = effectiveEndMs ?? ClassEndOverrides.effectiveEndMs;

    for (final entry in entries) {
      if (entry.isTask || hiddenFn(entry)) continue;
      final endEpoch = endFn(entry);
      if (endEpoch <= entry.startEpoch) continue;

      final start = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
      final end = DateTime.fromMillisecondsSinceEpoch(endEpoch);

      // Iterate each day touched (usually a single day).
      var cursorDay = DateTime(start.year, start.month, start.day);
      final lastDay = DateTime(end.year, end.month, end.day);
      while (!cursorDay.isAfter(lastDay)) {
        final weekdayIdx = cursorDay.weekday - 1; // Mon=0 .. Fri=4
        if (weekdayIdx >= 0 && weekdayIdx < daysCount) {
          final gridStart = DateTime(cursorDay.year, cursorDay.month, cursorDay.day, gridStartHour);
          final gridEnd = DateTime(cursorDay.year, cursorDay.month, cursorDay.day, gridEndHour);

          final clampStart = start.isAfter(gridStart) ? start : gridStart;
          final clampEnd = end.isBefore(gridEnd) ? end : gridEnd;

          if (clampEnd.isAfter(clampStart)) {
            final startMin = clampStart.difference(gridStart).inMinutes;
            final endMin = clampEnd.difference(gridStart).inMinutes;
            final firstSlot = (startMin ~/ slotMinutes).clamp(0, slotsPerDay - 1);
            final lastSlot = ((endMin - 1) ~/ slotMinutes).clamp(0, slotsPerDay - 1);
            for (var s = firstSlot; s <= lastSlot; s++) {
              final bitIndex = weekdayIdx * slotsPerDay + s;
              bytes[bitIndex >> 3] |= 1 << (bitIndex & 7);
            }
          }
        }
        cursorDay = cursorDay.add(const Duration(days: 1));
      }
    }

    return WeeklyBusyMask(bytes);
  }

  static String encode(
    List<api.CalendarEntry> entries, {
    bool Function(api.CalendarEntry)? isHidden,
    int Function(api.CalendarEntry)? effectiveEndMs,
  }) {
    final mask = encodeMask(
      entries,
      isHidden: isHidden,
      effectiveEndMs: effectiveEndMs,
    );
    return mask.toCode();
  }

  static WeeklyBusyMask? decode(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith(prefix)) return null;
    final payload = trimmed.substring(prefix.length).trim();
    if (payload.isEmpty) return null;
    try {
      var normalized = payload.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }
      final bytes = base64Decode(normalized);
      if (bytes.length == byteLength) {
        return WeeklyBusyMask(Uint8List.fromList(bytes));
      }
      if (bytes.length == legacyByteLength) {
        final padded = Uint8List(byteLength);
        padded.setRange(0, legacyByteLength, bytes);
        return WeeklyBusyMask(padded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static List<FreeSlotRange> findCommonFreeSlots(
    List<WeeklyBusyMask> masks, {
    int minGapMinutes = 30,
    int dayStartMinute = 8 * 60,
    int dayEndMinute = 20 * 60,
  }) {
    if (masks.isEmpty) return const [];

    final gridStartMin = gridStartHour * 60;
    final firstSlot = ((dayStartMinute - gridStartMin) ~/ slotMinutes).clamp(0, slotsPerDay);
    final endSlot = ((dayEndMinute - gridStartMin) ~/ slotMinutes).clamp(firstSlot, slotsPerDay);

    final out = <FreeSlotRange>[];
    final includeSat = masks.any((m) => m.hasBusyOnDay(5));
    final includeSun = masks.any((m) => m.hasBusyOnDay(6));
    final activeDays = <int>[
      0, 1, 2, 3, 4,
      if (includeSat) 5,
      if (includeSun) 6,
    ];
    for (final day in activeDays) {
      int? gapStartSlot;
      for (var s = firstSlot; s < endSlot; s++) {
        final anyBusy = masks.any((m) => m.isBusy(day, s));
        if (!anyBusy) {
          gapStartSlot ??= s;
        } else if (gapStartSlot != null) {
          final gapMins = (s - gapStartSlot) * slotMinutes;
          if (gapMins >= minGapMinutes) {
            out.add(FreeSlotRange(
              weekday: day + 1,
              startMinute: gridStartMin + gapStartSlot * slotMinutes,
              endMinute: gridStartMin + s * slotMinutes,
            ));
          }
          gapStartSlot = null;
        }
      }
      if (gapStartSlot != null) {
        final gapMins = (endSlot - gapStartSlot) * slotMinutes;
        if (gapMins >= minGapMinutes) {
          out.add(FreeSlotRange(
            weekday: day + 1,
            startMinute: gridStartMin + gapStartSlot * slotMinutes,
            endMinute: gridStartMin + endSlot * slotMinutes,
          ));
        }
      }
    }
    return out;
  }
}

class WeeklyBusyMask {
  final Uint8List bytes;
  const WeeklyBusyMask(this.bytes);

  bool isBusy(int weekdayIndex, int slotIndex) {
    if (weekdayIndex < 0 ||
        weekdayIndex >= TimetableFreeSlotCodec.daysCount ||
        slotIndex < 0 ||
        slotIndex >= TimetableFreeSlotCodec.slotsPerDay) {
      return false;
    }
    final bitIndex = weekdayIndex * TimetableFreeSlotCodec.slotsPerDay + slotIndex;
    return (bytes[bitIndex >> 3] & (1 << (bitIndex & 7))) != 0;
  }

  int get busySlotCount {
    var count = 0;
    for (var d = 0; d < TimetableFreeSlotCodec.daysCount; d++) {
      for (var s = 0; s < TimetableFreeSlotCodec.slotsPerDay; s++) {
        if (isBusy(d, s)) count++;
      }
    }
    return count;
  }

  bool hasBusyOnDay(int weekdayIndex) {
    if (weekdayIndex < 0 || weekdayIndex >= TimetableFreeSlotCodec.daysCount) {
      return false;
    }
    for (var s = 0; s < TimetableFreeSlotCodec.slotsPerDay; s++) {
      if (isBusy(weekdayIndex, s)) return true;
    }
    return false;
  }

  String toCode() {
    final encoded = base64UrlEncode(bytes).replaceAll('=', '');
    return '${TimetableFreeSlotCodec.prefix}$encoded';
  }
}

class FreeSlotRange {
  final int weekday; // 1=Mon .. 5=Fri
  final int startMinute; // minutes since 00:00
  final int endMinute; // minutes since 00:00

  const FreeSlotRange({
    required this.weekday,
    required this.startMinute,
    required this.endMinute,
  });

  int get durationMinutes => endMinute - startMinute;

  String get timeLabel => '${_fmt(startMinute)} – ${_fmt(endMinute)}';

  static String _fmt(int mins) {
    final h = (mins ~/ 60).toString().padLeft(2, '0');
    final m = (mins % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }
}

class TimetableBlock {
  final int weekday; // 1=Mon .. 7=Sun
  final int startMinute;
  final int endMinute;
  final String title;
  final String location;
  final bool isExam;

  const TimetableBlock({
    required this.weekday,
    required this.startMinute,
    required this.endMinute,
    required this.title,
    required this.location,
    required this.isExam,
  });
}

class TimetableGridModel {
  final List<int> visibleWeekdays; // [1..5], plus 6 and/or 7 only when classes exist on them
  final int minHour;
  final int maxHour;
  final List<TimetableBlock> blocks;

  const TimetableGridModel({
    required this.visibleWeekdays,
    required this.minHour,
    required this.maxHour,
    required this.blocks,
  });

  factory TimetableGridModel.fromEntries(
    List<api.CalendarEntry> entries, {
    bool Function(api.CalendarEntry)? isHidden,
    int Function(api.CalendarEntry)? effectiveEndMs,
  }) {
    final hiddenFn = isHidden ?? HiddenClasses.isHidden;
    final endFn = effectiveEndMs ?? ClassEndOverrides.effectiveEndMs;
    final blocks = <TimetableBlock>[];
    var hasSaturday = false;
    var hasSunday = false;
    var earliestHour = 8;
    var latestHour = 18;

    for (final entry in entries) {
      if (entry.isTask || hiddenFn(entry)) continue;
      final start = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
      final endEpoch = endFn(entry);
      if (endEpoch <= entry.startEpoch) continue;
      final end = DateTime.fromMillisecondsSinceEpoch(endEpoch);
      if (start.weekday == DateTime.saturday) hasSaturday = true;
      if (start.weekday == DateTime.sunday) hasSunday = true;

      final startMin = start.hour * 60 + start.minute;
      final endMin = end.hour * 60 + end.minute;
      if (endMin <= startMin) continue;

      if (start.hour < earliestHour) earliestHour = start.hour;
      final endCeilingHour = end.minute > 0 ? end.hour + 1 : end.hour;
      if (endCeilingHour > latestHour) latestHour = endCeilingHour;

      blocks.add(TimetableBlock(
        weekday: start.weekday,
        startMinute: startMin,
        endMinute: endMin,
        title: entry.title,
        location: entry.location,
        isExam: entry.isExam,
      ));
    }

    earliestHour = earliestHour.clamp(6, 10);
    latestHour = latestHour.clamp(16, 22);

    return TimetableGridModel(
      visibleWeekdays: [
        1, 2, 3, 4, 5,
        if (hasSaturday) 6,
        if (hasSunday) 7,
      ],
      minHour: earliestHour,
      maxHour: latestHour,
      blocks: blocks,
    );
  }
}
