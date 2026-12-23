import '../whats_new.dart' show releaseVersionOf;
import 'package:nhnk/platform_support.dart';
import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../storage.dart'; // A getInt és saveInt miatt kell
import '../colors.dart';
import '../language.dart';

String _ut(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

class AppUpdater {
  // Must track this fork: upstream releases are signed with a different key and
  // would fail to install over builds from this repository.
  static const String repoOwner = "Bali0531-RC";
  static const String repoName = "NHNK";

  /// Google Play bans APKs that update themselves, so the playstore flavor ships
  /// without this. iOS has no way to install one at all.
  static bool get isSupported =>
      AppPlatform.isAndroid &&
      const String.fromEnvironment('NHNK_DISTRIBUTION', defaultValue: 'github') != 'playstore';

  /// Fő belépési pont. Ezt hívd meg a main_page initState-jében!
  static Future<void> checkAndInstallUpdate(BuildContext context) async {
    if (!isSupported) {
      return;
    }

    // 1. Internet ellenőrzés
    if (!DataCache.isOnline(await Connectivity().checkConnectivity())) {
      return;
    }

    // 2. 24 órás Cache ellenőrzés (csak naponta egyszer nézzük meg)
    final cacheTime = await getInt('ObsoleteAppVerUpdateCacheTime') ?? -1;
    if ((DateTime.now().millisecondsSinceEpoch - cacheTime) < const Duration(hours: 24).inMilliseconds) {
      return; // Még nem telt el 24 óra, nem csinálunk semmit
    }

    try {
      // 3. GitHub API hívás a 'latest' kiadásért
      final response = await http
          .get(Uri.parse("https://api.github.com/repos/$repoOwner/$repoName/releases/latest"))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return;

      final data = json.decode(response.body);
      final latestTag = data['tag_name'].toString(); // Pl: Release_v1.0.2
      final latestVersionClean = latestTag.replaceAll(RegExp(r'[^0-9.]'), ''); // Kiszűrjük a szöveget: 1.0.2

      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;

      // Elmentjük a sikeres ellenőrzés idejét
      await saveInt('ObsoleteAppVerUpdateCacheTime', DateTime.now().millisecondsSinceEpoch);

      // "2.1.2-dev" must not be read as 2.1.0 and offered an older release.
      if (isNewerVersion(releaseVersionOf(currentVersion), latestVersionClean)) {
        if (!context.mounted) return;

        bool shouldUpdate = await _showUpdateDialog(context, latestVersionClean);
        if (shouldUpdate && context.mounted) {
          await _downloadAndInstall(context, data['assets'] as List? ?? const []);
        }
      }
    } catch (e) {
      debugPrint("Hiba az auto-update során: $e");
    }
  }

  /// Egyszerű Igen / Később ablak
  static Future<bool> _showUpdateDialog(BuildContext context, String version) async {
    return await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.getTheme().rootBackground,
        title: Text(_ut("Frissítés elérhető!", "Update available"), style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.bold)),
        content: Text(
          _ut("Az alkalmazás új verziója (v$version) letölthető. Szeretnéd most telepíteni?",
              "A new version (v$version) is ready to download. Install it now?"),
          style: TextStyle(color: AppColors.getTheme().textColor)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_ut("Később", "Later"), style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: 0.6)))
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.getTheme().currentClassGreen,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.medium)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_ut("Igen", "Yes"), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    ) ?? false;
  }

  /// The updater only ever installs what this repository published. The download address
  /// arrives inside a JSON response, so it is checked instead of trusted.
  static bool isTrustedDownloadUrl(String? url) {
    if (url == null) return false;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    return uri.scheme == 'https' &&
        uri.host == 'github.com' &&
        uri.userInfo.isEmpty &&
        uri.path.startsWith('/$repoOwner/$repoName/releases/download/');
  }

  /// Parses `sha256sum` output (`<hex>  <file>` or `<hex> *<file>`) into file -> lowercase hex.
  static Map<String, String> parseSha256Sums(String text) {
    final out = <String, String>{};
    final line = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$');
    for (final raw in const LineSplitter().convert(text)) {
      final m = line.firstMatch(raw);
      if (m != null) out[m.group(2)!] = m.group(1)!.toLowerCase();
    }
    return out;
  }

  static Future<String> _sha256Of(File file) async {
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  /// Selects the best matching APK asset from a GitHub release `assets` list.
  /// Supports both CI release naming (`arm64-v8a`, `armeabi-v7a`, `x86_64`, `universal`)
  /// and local Gradle output naming (`ARM8`, `ARM7`).
  static Map<String, dynamic>? selectApkAsset(
    List<dynamic> assets, {
    required bool isArm64,
    List<String> supportedAbis = const [],
  }) {
    final apkAssets = <Map<String, dynamic>>[];
    for (final raw in assets) {
      if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        final name = (map['name'] ?? '').toString();
        if (name.toLowerCase().endsWith('.apk')) {
          apkAssets.add(map);
        }
      }
    }
    if (apkAssets.isEmpty) return null;

    final candidateTokens = <String>[];
    for (final abi in supportedAbis) {
      final lower = abi.toLowerCase();
      if (lower == 'arm64-v8a') {
        candidateTokens.addAll(['arm64-v8a', 'arm8']);
      } else if (lower == 'armeabi-v7a') {
        candidateTokens.addAll(['armeabi-v7a', 'arm7']);
      } else if (lower.isNotEmpty) {
        candidateTokens.add(lower);
      }
    }
    if (candidateTokens.isEmpty) {
      candidateTokens.addAll(isArm64 ? ['arm64-v8a', 'arm8'] : ['armeabi-v7a', 'arm7']);
    }

    for (final token in candidateTokens) {
      for (final asset in apkAssets) {
        final name = asset['name'].toString().toLowerCase();
        if (name.contains(token)) return asset;
      }
    }

    for (final asset in apkAssets) {
      final name = asset['name'].toString().toLowerCase();
      if (name.contains('universal')) return asset;
    }

    return null;
  }

  /// Letöltés sávval és automatikus megnyitás
  static Future<void> _downloadAndInstall(BuildContext context, List assets) async {
    // 1. Architektúra detektálása (ARM7 vs ARM8)
    final deviceInfo = DeviceInfoPlugin();
    final androidInfo = await deviceInfo.androidInfo;
    final bool isArm64 = androidInfo.supported64BitAbis.isNotEmpty;

    // 2. Megfelelő APK kiválasztása a GitHub assets listából
    final asset = selectApkAsset(
      assets,
      isArm64: isArm64,
      supportedAbis: androidInfo.supportedAbis,
    );
    if (asset == null) {
      debugPrint("Nem található megfelelő APK ehhez az architektúrához: ${androidInfo.supportedAbis}");
      return;
    }

    final downloadUrl = asset['browser_download_url']?.toString();
    if (downloadUrl == null || downloadUrl.isEmpty) {
      debugPrint("Hiányzó letöltési URL az APK eszközhöz: ${asset['name']}");
      return;
    }
    if (!isTrustedDownloadUrl(downloadUrl)) {
      debugPrint("Nem megbízható letöltési cím, a frissítés kimarad: $downloadUrl");
      return;
    }
    final tempDir = await getTemporaryDirectory();
    final savePath = "${tempDir.path}/Neptun_Update.apk";

    // Takarítás: töröljük a régi telepítőt
    if (File(savePath).existsSync()) {
      File(savePath).deleteSync();
    }

    if (!context.mounted) return;

    // 3. Letöltés folyamatjelzővel
    // Closed by its own route: another dialog may open on top during the download.
    final navigator = Navigator.of(context, rootNavigator: true);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const _DownloadProgressDialog(),
    );
    navigator.push(progress);
    void closeProgress() {
      if (progress.isActive) navigator.removeRoute(progress);
    }

    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 60),
      ));
      await dio.download(downloadUrl, savePath);

      final verified = await _verifyChecksum(assets, asset['name'].toString(), File(savePath));
      if (!verified) {
        if (File(savePath).existsSync()) File(savePath).deleteSync();
        if (!context.mounted) return;
        closeProgress();
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(_ut(
              'A letöltött frissítés ellenőrzőösszege nem egyezik, ezért nem telepítettem.',
              'The downloaded update did not match its checksum, so it was not installed.',
            )),
          ),
        );
        return;
      }

      if (!context.mounted) return;
      closeProgress(); // Töltés ablak bezárása

      // 4. Telepítés indítása
      var result = await OpenFilex.open(
        savePath,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        result = await OpenFilex.open(savePath);
      }
      if (result.type != ResultType.done) {
        debugPrint("Hiba az APK megnyitásakor: ${result.message}");
      }
    } catch (e) {
      debugPrint("Hálózati hiba a letöltés során: $e");
      if (!context.mounted) return;
      closeProgress();
      final isHu = AppStrings.getCurrentLangCode() == 'hu';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            isHu ? 'A frissítés letöltése sikertelen.' : 'Failed to download the update.',
          ),
        ),
      );
    }
  }
  /// Compares the downloaded APK with the `SHA256SUMS.txt` published next to it.
  ///
  /// A release without that file (older ones) is installed as before. When the file is
  /// there, a missing entry or a different hash fails the update. Android still refuses
  /// an APK signed with another key; this catches corrupt and swapped downloads first.
  static Future<bool> _verifyChecksum(List assets, String apkName, File apk) async {
    String? sumsUrl;
    for (final raw in assets) {
      if (raw is Map && raw['name']?.toString() == 'SHA256SUMS.txt') {
        sumsUrl = raw['browser_download_url']?.toString();
      }
    }
    if (sumsUrl == null) return true;
    if (!isTrustedDownloadUrl(sumsUrl)) return false;

    try {
      final res = await http.get(Uri.parse(sumsUrl)).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return false;
      final expected = parseSha256Sums(res.body)[apkName];
      if (expected == null) return false;
      return expected == await _sha256Of(apk);
    } catch (e) {
      debugPrint("Ellenőrzőösszeg hiba: $e");
      return false;
    }
  }

  /// Darabjaira szedi a verziószámokat (pl. 1.0.2) és megnézi, hogy a latest tényleg nagyobb-e.
  static bool isNewerVersion(String current, String latest) {
    List<int> currParts = current.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    List<int> latestParts = latest.split('.').map((e) => int.tryParse(e) ?? 0).toList();

    for (int i = 0; i < latestParts.length; i++) {
      int c = i < currParts.length ? currParts[i] : 0;
      int l = latestParts[i];
      if (l > c) return true;  // A GitHub verzió nagyobb
      if (l < c) return false; // A telefonos verzió a nagyobb
    }
    return false; // Pontosan egyeznek
  }
}

/// Belső Widget a letöltési folyamatjelzőhöz
class _DownloadProgressDialog extends StatelessWidget {
  const _DownloadProgressDialog();

  @override
  Widget build(BuildContext context) {
    // Back would close this, and the pop when the download ends would then remove
    // the page underneath.
    return PopScope(canPop: false, child: AlertDialog(
      backgroundColor: AppColors.getTheme().rootBackground,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: AppColors.getTheme().currentClassGreen),
          const SizedBox(height: 20),
          Text(_ut("Frissítés letöltése folyamatban...", "Downloading the update..."), style: TextStyle(color: AppColors.getTheme().textColor)),
          const SizedBox(height: 10),
          Text(_ut("Kérlek, ne zárd be az alkalmazást.", "Please keep the app open."), style: TextStyle(color: AppColors.getTheme().textColor.withValues(alpha: 0.6), fontSize: 12)),
        ],
      ),
    ));
  }
}