import 'dart:async';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import '../Pages/whats_new_page.dart';
import '../storage.dart';
import '../whats_new.dart';

/// Result of asking the server for something, so "the file does not exist" and
/// "we could not reach the server" can be told apart. The first is final, the
/// second is worth retrying on the next launch.
enum FetchStatus { ok, notFound, failed }

class FetchResult {
  final FetchStatus status;
  final String? body;
  const FetchResult(this.status, [this.body]);
}

class WhatsNewService {
  static const _lastSeenKey = 'WhatsNewLastSeenVersion';
  static const _indexKey = 'WhatsNewIndexCache';
  static String _entryKey(String v) => 'WhatsNewEntryCache_$v';

  static const _maxJsonBytes = 64 * 1024;
  static const _maxMediaBytes = 8 * 1024 * 1024;
  static const _mediaCacheBudget = 40 * 1024 * 1024;
  static const _timeout = Duration(seconds: 15);

  static http.Client Function() clientFactory = http.Client.new;

  static Future<FetchResult> _get(Uri uri, int maxBytes) async {
    final client = clientFactory();
    try {
      final res = await client.get(uri).timeout(_timeout);
      if (res.statusCode == 404) return const FetchResult(FetchStatus.notFound);
      if (res.statusCode != 200 || res.bodyBytes.length > maxBytes) {
        return const FetchResult(FetchStatus.failed);
      }
      return FetchResult(FetchStatus.ok, res.body);
    } catch (_) {
      return const FetchResult(FetchStatus.failed);
    } finally {
      client.close();
    }
  }

  static Future<bool> _online() async {
    try {
      return DataCache.isOnline(await Connectivity().checkConnectivity());
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------- content

  /// Notes for one version. Cached copies are served first so the replay list
  /// works offline. [status] reports what the network said when it was asked.
  static Future<({WhatsNewEntry? entry, FetchStatus status})> loadEntry(String version,
      {bool preferCache = true}) async {
    if (!isValidVersion(version)) return (entry: null, status: FetchStatus.notFound);
    if (preferCache) {
      final cached = await getString(_entryKey(version));
      final parsed = cached == null ? null : WhatsNewEntry.parse(cached, expectedVersion: version);
      if (parsed != null) return (entry: parsed, status: FetchStatus.ok);
    }
    if (!await _online()) return (entry: null, status: FetchStatus.failed);
    final res = await _get(whatsNewEntryUri(version), _maxJsonBytes);
    if (res.status != FetchStatus.ok) return (entry: null, status: res.status);
    final entry = WhatsNewEntry.parse(res.body!, expectedVersion: version);
    if (entry == null) return (entry: null, status: FetchStatus.notFound);
    // Stored in normalised form so only validated content ever sits in the cache.
    await saveString(_entryKey(version), entry.toSource());
    return (entry: entry, status: FetchStatus.ok);
  }

  /// Version list for the replay screen, newest first. Falls back to the last
  /// copy that was fetched.
  /// Versions newer than the running app are left out, see [versionsVisibleTo].
  static Future<List<String>> loadIndex({String? appVersion}) async {
    final version = appVersion ?? await _appVersion();
    final all = await _loadFullIndex();
    return version == null ? all : versionsVisibleTo(all, version);
  }

  static Future<String?> _appVersion() async {
    try {
      return (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> _loadFullIndex() async {
    if (await _online()) {
      final res = await _get(whatsNewIndexUri(), _maxJsonBytes);
      if (res.status == FetchStatus.ok) {
        final list = parseWhatsNewIndex(res.body!);
        if (list.isNotEmpty) {
          await saveString(_indexKey, list.join(','));
          return list;
        }
      }
    }
    final cached = await getString(_indexKey);
    if (cached == null || cached.isEmpty) return const [];
    return [for (final v in cached.split(',')) if (isValidVersion(v)) v];
  }

  // ------------------------------------------------------------------ media

  static Future<Directory> _mediaDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/whats_new_media');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Local file for [url], downloading it the first time. Null when it cannot be
  /// had, in which case the slide falls back to its icon.
  static Future<File?> mediaFile(String url) async {
    if (!isTrustedWhatsNewUrl(url)) return null;
    try {
      final dir = await _mediaDir();
      final name = crypto.sha256.convert(url.codeUnits).toString();
      final file = File('${dir.path}/$name');
      if (await file.exists() && await file.length() > 0) return file;
      if (!await _online()) return null;

      final client = clientFactory();
      try {
        final res = await client.send(http.Request('GET', Uri.parse(url))).timeout(_timeout);
        final type = res.headers['content-type'] ?? '';
        if (res.statusCode != 200 || !type.startsWith('image/')) return null;
        final declared = res.contentLength;
        if (declared != null && declared > _maxMediaBytes) return null;
        final bytes = <int>[];
        await for (final chunk in res.stream.timeout(_timeout)) {
          bytes.addAll(chunk);
          if (bytes.length > _maxMediaBytes) return null;
        }
        if (bytes.isEmpty) return null;
        // Written beside the target and renamed, so a killed download can never
        // leave a half file that later looks cached.
        final tmp = File('${file.path}.part');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(file.path);
        unawaited(_pruneMedia(dir));
        return file;
      } finally {
        client.close();
      }
    } catch (_) {
      return null;
    }
  }

  static Future<void> _pruneMedia(Directory dir) async {
    try {
      final files = <File>[
        await for (final e in dir.list()) if (e is File && !e.path.endsWith('.part')) e,
      ];
      final stats = {for (final f in files) f: await f.stat()};
      var total = stats.values.fold<int>(0, (s, st) => s + st.size);
      if (total <= _mediaCacheBudget) return;
      files.sort((a, b) => stats[a]!.accessed.compareTo(stats[b]!.accessed));
      for (final f in files) {
        if (total <= _mediaCacheBudget) break;
        total -= stats[f]!.size;
        await f.delete();
      }
    } catch (_) {}
  }

  /// Starts downloading a version's pictures so they are ready by the time the
  /// user swipes to them.
  static void prefetch(WhatsNewEntry entry) {
    for (final s in entry.slides) {
      final m = s.media;
      if (m != null) unawaited(mediaFile(m.url));
    }
  }

  // ---------------------------------------------------------------- trigger

  /// Whether this launch is a fresh install, read before anything else in the
  /// app records its own markers. Older builds always leave one of these two.
  static Future<bool> hadPriorData() async {
    return (await getInt('UpdateCacheTime')) != null || (await getInt('ObsoleteAppVerUpdateCacheTime')) != null;
  }

  /// Called before onboarding, whose update check leaves the markers above and
  /// would make a fresh install look like an update.
  static Future<void> recordFreshInstall() async {
    if (await hadPriorData()) return;
    await saveString(_lastSeenKey, releaseVersionOf((await PackageInfo.fromPlatform()).version));
  }

  /// Call once per launch from the main page. Shows the notes the first time a
  /// new version starts, never on a fresh install, and stays quiet whenever the
  /// notes cannot be loaded.
  ///
  /// [hadPrior] must be sampled before the updater runs, see [hadPriorData].
  static Future<void> maybeShowAfterUpdate(BuildContext context, {required bool hadPrior}) async {
    try {
      // A 2.1.2-dev build shows the 2.1.2 notes.
      final current = releaseVersionOf((await PackageInfo.fromPlatform()).version);
      final decision = decideWhatsNew(
        current: current,
        lastSeen: await getString(_lastSeenKey),
        hadPriorData: hadPrior,
      );
      if (decision == WhatsNewDecision.skip) return;
      if (decision == WhatsNewDecision.recordSilently) {
        await saveString(_lastSeenKey, current);
        return;
      }

      final loaded = await loadEntry(current);
      if (loaded.entry == null) {
        // A 404 means this release has no notes and never will, so stop asking.
        // A network failure is retried on the next launch.
        if (loaded.status == FetchStatus.notFound) await saveString(_lastSeenKey, current);
        return;
      }
      if (!context.mounted) return;
      // Marked before it opens: skipping, backgrounding or a crash must not
      // bring the same popup back on every start.
      await saveString(_lastSeenKey, current);
      prefetch(loaded.entry!);
      if (!context.mounted) return;
      await WhatsNewPage.open(context, loaded.entry!, replay: false);
    } catch (e) {
      debugPrint('What\'s new failed: $e');
    }
  }
}
