import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/auto_updater.dart';

void main() {
  group('AppUpdater.isTrustedDownloadUrl', () {
    test('accepts this repository\'s release assets only', () {
      expect(
        AppUpdater.isTrustedDownloadUrl(
            'https://github.com/Bali0531-RC/NHNK/releases/download/v2.1.0/NHNK-2.1.0-arm64-v8a.apk'),
        isTrue,
      );
    });

    test('rejects other hosts, repos, schemes and tricks', () {
      for (final u in [
        'http://github.com/Bali0531-RC/NHNK/releases/download/v1/a.apk',
        'https://evil.example/Bali0531-RC/NHNK/releases/download/v1/a.apk',
        'https://github.com.evil.example/Bali0531-RC/NHNK/releases/download/v1/a.apk',
        'https://github.com/someone-else/NHNK/releases/download/v1/a.apk',
        'https://github.com/Bali0531-RC/NHNK/archive/main.zip',
        'https://user@github.com/Bali0531-RC/NHNK/releases/download/v1/a.apk',
        'https://github.com/Bali0531-RC/NHNK-fork/releases/download/v1/a.apk',
        '',
        'not a url',
      ]) {
        expect(AppUpdater.isTrustedDownloadUrl(u), isFalse, reason: u);
      }
      expect(AppUpdater.isTrustedDownloadUrl(null), isFalse);
    });
  });

  test('parseSha256Sums reads sha256sum output', () {
    final h1 = 'a' * 64;
    final h2 = 'B' * 64;
    final map = AppUpdater.parseSha256Sums('$h1  NHNK-2.1.0-universal.apk\n$h2 *NHNK-2.1.0-playstore.aab\r\nnot a line\n');
    expect(map['NHNK-2.1.0-universal.apk'], h1);
    expect(map['NHNK-2.1.0-playstore.aab'], 'b' * 64);
    expect(map.length, 2);
  });
}
