import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'background_worker.dart';
import 'language.dart';
import 'notifications.dart';
import 'storage.dart' as storage;

class NeptunOutageWatch {
  static const String _prefsActiveKey = 'NeptunOutageWatchActive';

  static final ValueNotifier<bool> outageNotifier = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> watchingNotifier = ValueNotifier<bool>(false);

  static Timer? _foregroundTimer;

  static bool get isServerOutage => outageNotifier.value;
  static bool get isWatching => watchingNotifier.value;

  static Future<void> loadState() async {
    final prefs = await SharedPreferences.getInstance();
    final active = prefs.getBool(_prefsActiveKey) ?? false;
    watchingNotifier.value = active;
    if (active) {
      _ensureForegroundTimer();
    }
  }

  static void reportOutage({bool? hasNetworkOverride}) {
    final online = hasNetworkOverride ?? storage.DataCache.getHasNetwork();
    if (!online) return;
    if (storage.DataCache.getIsDemoAccount() ?? false) return;
    if (storage.DataCache.getHasICSFile() ?? false) return;
    if (!outageNotifier.value) {
      outageNotifier.value = true;
    }
  }

  static void reportSuccess() {
    if (outageNotifier.value) {
      outageNotifier.value = false;
    }
    if (watchingNotifier.value) {
      unawaited(stopWatch());
    }
  }

  static void _ensureForegroundTimer() {
    _foregroundTimer ??= Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(_probeIfStillWatching());
    });
  }

  static Future<void> _probeIfStillWatching() async {
    // The background task may have announced the recovery already, in its own isolate.
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (!(prefs.getBool(_prefsActiveKey) ?? false)) {
      outageNotifier.value = false;
      await stopWatch(cancelBackground: false);
      return;
    }
    await probeOnce();
  }

  static Future<void> startWatch({bool scheduleBackground = true}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsActiveKey, true);
    watchingNotifier.value = true;
    _ensureForegroundTimer();
    if (scheduleBackground) {
      await BackgroundWorker.syncOutageWatch(true);
    }
  }

  static Future<void> stopWatch({bool cancelBackground = true}) async {
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
    watchingNotifier.value = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsActiveKey, false);
    if (cancelBackground) {
      await BackgroundWorker.syncOutageWatch(false);
    }
  }

  static Uri? buildProbeUri(String? instituteUrl) {
    final raw = (instituteUrl ?? '').trim();
    if (raw.isEmpty) return null;
    final parsed = Uri.tryParse(raw);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) return null;

    var base = raw.replaceAll(RegExp(r'/MobileService\.svc/?$', caseSensitive: false), '');
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.isEmpty) return null;

    if (base.toLowerCase().endsWith('/hallgato')) {
      return Uri.tryParse('$base/api/Account/Authenticate');
    }
    return Uri.tryParse('$base/');
  }

  static Future<bool> probeOnce({
    http.Client? client,
    Future<void> Function(String title, String body)? notify,
    String? instituteUrlOverride,
  }) async {
    final uri = buildProbeUri(instituteUrlOverride ?? storage.DataCache.getInstituteUrl());
    if (uri == null) return false;

    final ownsClient = client == null;
    final c = client ?? http.Client();
    try {
      final response = await c.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode < 500) {
        AppStrings.initialize();
        final hu = AppStrings.getCurrentLangCode() == 'hu';
        final title = hu ? 'A Neptun újra elérhető!' : 'Neptun is back online!';
        final body = hu
            ? 'Az intézményed Neptun-szervere ismét válaszol.'
            : 'Your institution\'s Neptun server is responding again.';
        final notifyFn = notify ?? AppNotifications.showNotification;
        await notifyFn(title, body);
        outageNotifier.value = false;
        await stopWatch(cancelBackground: client == null);
        return true;
      }
      return false;
    } catch (_) {
      return false;
    } finally {
      if (ownsClient) c.close();
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
    outageNotifier.value = false;
    watchingNotifier.value = false;
  }
}
