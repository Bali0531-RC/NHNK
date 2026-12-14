import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// The durable record of which messages were already announced, shared by the app
/// and the background check.
///
/// SharedPreferences keeps a separate in-memory copy in every Dart isolate, and the
/// background check runs in its own isolate beside the app. Duplicate message
/// alerts kept coming back, hours apart and several times a night, even though the
/// preference-based history looks right within any one isolate. This file is read
/// fresh on every decision, written atomically, and guarded by a lock file that
/// works across isolates (Dart's own file locks are per process, so they do not).
///
/// It also keeps a short log of each decision, so the next repeat can be traced
/// from the developer page instead of guessed at. Only shortened message IDs and
/// counts go in it, never subjects or senders.
class MailAlertLedger {
  static const _fileName = 'mail_alert_ledger.json';
  static const _maxIds = 2000;
  static const _maxLog = 200;
  static const _staleLock = Duration(seconds: 30);

  /// Overridable in tests.
  static Future<Directory> Function() directory = getApplicationSupportDirectory;

  static Future<File> _file() async => File('${(await directory()).path}/$_fileName');

  static Future<Map<String, dynamic>> _read(File file) async {
    try {
      if (!await file.exists()) return {};
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  static Future<void> _write(File file, Map<String, dynamic> data) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file.path);
  }

  /// Runs [body] while holding the cross-isolate lock. Gives up waiting after a
  /// few seconds and runs anyway: a missed lock risks a duplicate, a hang risks
  /// the background job being killed.
  static Future<T> _locked<T>(Future<T> Function(File file) body) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final lock = File('${file.path}.lock');
    var held = false;
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!held) {
      try {
        await lock.create(exclusive: true);
        held = true;
      } on FileSystemException {
        try {
          final age = DateTime.now().difference(await lock.lastModified());
          if (age > _staleLock) await lock.delete();
        } catch (_) {}
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    try {
      return await body(file);
    } finally {
      if (held) {
        try {
          await lock.delete();
        } catch (_) {}
      }
    }
  }

  static String _short(String id) => id.length <= 8 ? id : id.substring(0, 8);

  /// Which side made a decision, for the log. The background worker sets 'bg'.
  static String source = 'app';

  /// Calls [announce] with the [candidates] that were never announced before, then
  /// records them. Returns the ones announced.
  static Future<List<String>> claim(
    String account,
    List<String> candidates,
    Future<void> Function(List<String> ids) announce, {
    int knownElsewhere = 0,
  }) async {
    if (candidates.isEmpty && knownElsewhere == 0) return const [];
    return _locked((file) async {
      final data = await _read(file);
      final accounts = (data['accounts'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final known = (accounts[account] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final fresh = [for (final id in candidates) if (!known.containsKey(id)) id];

      final log = (data['log'] as List?)?.cast<String>() ?? <String>[];
      final now = DateTime.now();
      log.add('${now.toIso8601String()} $source candidates=${candidates.length} '
          'already=${candidates.length - fresh.length}'
          '${knownElsewhere > 0 ? ' prefsKnew=$knownElsewhere' : ''} new=${fresh.length}'
          '${fresh.isEmpty ? '' : ' [${fresh.map(_short).join(',')}]'}');

      if (fresh.isNotEmpty) {
        await announce(fresh);
        for (final id in fresh) {
          known[id] = now.millisecondsSinceEpoch;
        }
        if (known.length > _maxIds) {
          final oldest = known.entries.toList()
            ..sort((a, b) => (a.value as num).compareTo(b.value as num));
          for (final e in oldest.take(known.length - _maxIds)) {
            known.remove(e.key);
          }
        }
        accounts[account] = known;
      }
      data['accounts'] = accounts;
      data['log'] = log.length > _maxLog ? log.sublist(log.length - _maxLog) : log;
      await _write(file, data);
      return fresh;
    });
  }

  /// Marks [ids] as known without announcing them, e.g. the inbox found on a first
  /// sync, so a later check cannot announce them either.
  static Future<void> remember(String account, Iterable<String> ids) async {
    final list = ids.where((id) => id.isNotEmpty).toList();
    if (list.isEmpty) return;
    await _locked((file) async {
      final data = await _read(file);
      final accounts = (data['accounts'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final known = (accounts[account] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      var added = 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final id in list) {
        if (known.containsKey(id)) continue;
        known[id] = now;
        added++;
      }
      if (added == 0) return;
      accounts[account] = known;
      data['accounts'] = accounts;
      await _write(file, data);
    });
  }

  /// The decision log, newest last, for the developer page.
  static Future<List<String>> readLog() async {
    try {
      final data = await _read(await _file());
      return (data['log'] as List?)?.cast<String>() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> deleteAll() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
