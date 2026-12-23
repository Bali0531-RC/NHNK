import 'background_bridge.dart';
import 'package:flutter/services.dart';

import 'API/api_coms.dart' as api;
import 'class_end_overrides.dart';
import 'hidden_classes.dart';
import 'platform_support.dart';
import 'storage.dart' as storage;

enum ClassSilenceMode { vibrate, dnd }

class ClassSilenceWindow {
  final int startEpoch;
  final int endEpoch;

  const ClassSilenceWindow(this.startEpoch, this.endEpoch);

  Map<String, int> toMap() => {
        'startEpoch': startEpoch,
        'endEpoch': endEpoch,
      };
}

class ClassSilence {
  static const MethodChannel _channel = MethodChannel('hu.bali0531.nhnk/class_silence');
  static const int _maxWindowHorizonMs = 14 * 24 * 60 * 60 * 1000;
  static const int _adjacentMergeGapMs = 60 * 1000;
  static const int _maxWindows = 40;

  static bool get isSupported => AppPlatform.isAndroid;

  static ClassSilenceMode modeFromString(String? raw) =>
      raw == 'dnd' ? ClassSilenceMode.dnd : ClassSilenceMode.vibrate;

  static List<ClassSilenceWindow> computeWindows(
    List<api.CalendarEntry> entries, {
    DateTime? now,
    bool Function(api.CalendarEntry)? isHidden,
    int Function(api.CalendarEntry)? effectiveEndMs,
  }) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final horizonMs = nowMs + _maxWindowHorizonMs;
    final hiddenFn = isHidden ?? HiddenClasses.isHidden;
    final endFn = effectiveEndMs ?? ClassEndOverrides.effectiveEndMs;

    final raw = <ClassSilenceWindow>[];
    for (final entry in entries) {
      if (entry.isTask || hiddenFn(entry)) continue;
      final endEpoch = endFn(entry);
      // Ended classes take part in the merge: a running block has to keep its
      // start, or the receiver takes it for a new one and silences again.
      if (endEpoch <= entry.startEpoch) continue;
      if (entry.startEpoch > horizonMs) continue;
      raw.add(ClassSilenceWindow(entry.startEpoch, endEpoch));
    }

    if (raw.isEmpty) return const [];
    raw.sort((a, b) => a.startEpoch.compareTo(b.startEpoch));

    final merged = <ClassSilenceWindow>[raw.first];
    for (var i = 1; i < raw.length; i++) {
      final current = raw[i];
      final last = merged.last;
      if (current.startEpoch <= last.endEpoch + _adjacentMergeGapMs) {
        final combinedEnd = current.endEpoch > last.endEpoch ? current.endEpoch : last.endEpoch;
        merged[merged.length - 1] = ClassSilenceWindow(last.startEpoch, combinedEnd);
      } else {
        merged.add(current);
      }
    }

    return merged.where((w) => w.endEpoch > nowMs).take(_maxWindows).toList();
  }

  static Future<bool> hasPolicyAccess() async {
    if (!isSupported) return true;
    try {
      return await _channel.invokeMethod<bool>('hasPolicyAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openPolicyAccessSettings() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('openPolicyAccessSettings');
    } catch (_) {}
  }

  static Future<void> sync(List<api.CalendarEntry> entries) async {
    if (!isSupported) return;
    if (!storage.DataCache.getClassSilenceEnabled()) {
      await cancelAll(restoreIfActive: true);
      return;
    }
    await HiddenClasses.load();
    await ClassEndOverrides.load();
    final windows = computeWindows(entries);
    final request = <String, Object>{
      'windows': [for (final w in windows) w.toMap()],
      'mode': storage.DataCache.getClassSilenceMode(),
    };
    try {
      await _channel.invokeMethod('scheduleWindows', request);
    } on MissingPluginException {
      await BackgroundBridge.send(BackgroundBridge.silenceKey, request);
    } catch (_) {}
  }

  static Future<void> cancelAll({bool restoreIfActive = true}) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('cancelAll', {'restore': restoreIfActive});
    } on MissingPluginException {
      await BackgroundBridge.send(BackgroundBridge.silenceKey, {'cancel': true});
    } catch (_) {}
  }
}
