import 'dart:convert';

import 'package:home_widget/home_widget.dart';

import 'storage.dart' as storage;

/// The class silence and device calendar channels only exist on MainActivity's
/// engine, so a background refresh cannot call them. It leaves the request in
/// preferences instead and pokes NativeSyncReceiver, which carries it out.
class BackgroundBridge {
  static const String receiver = 'hu.bali0531.nhnk.app.NativeSyncReceiver';
  static const String silenceKey = 'NativeSync_ClassSilence';
  static const String calendarKey = 'NativeSync_Calendar';

  static Future<void> send(String key, Map<String, Object?> payload) async {
    try {
      await storage.saveString(key, jsonEncode(payload));
      await HomeWidget.updateWidget(qualifiedAndroidName: receiver);
    } catch (_) {}
  }
}
