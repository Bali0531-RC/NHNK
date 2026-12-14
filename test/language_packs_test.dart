import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/l10n/strings.g.dart';
import 'package:nhnk/language.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the generated strings match the ARB files', () {
    for (final (code, built) in [('hu', builtInHu), ('en', builtInEn)]) {
      final arb = jsonDecode(File('lib/l10n/app_$code.arb').readAsStringSync()) as Map<String, dynamic>;
      final keys = arb.keys.where((k) => !k.startsWith('@')).toSet();
      expect(keys, built.keys.toSet(), reason: 'run: dart run tool/gen_strings.dart');
      for (final k in keys) {
        expect(built[k], arb[k], reason: '$code/$k is stale; run: dart run tool/gen_strings.dart');
      }
    }
  });

  test('Hungarian and English are both complete and actually translated', () {
    expect(builtInHu.keys.toSet(), builtInEn.keys.toSet());
    expect(const LanguagePack(builtInHu).loginPage_setupPage_Password, 'Jelszó');
    expect(const LanguagePack(builtInEn).loginPage_setupPage_Password, 'Password');
  });

  group('downloaded packs', () {
    setUpAll(() {
      SharedPreferences.setMockInitialValues({});
      AppStrings.initialize();
    });

    Map<String, String> full() => Map.of(builtInEn)..['language_flag'] = 'DE';

    test('a complete pack is registered', () {
      var outdated = false;
      final pack = LanguagePacks.fromJson('de', jsonEncode(full()), () => outdated = true);
      expect(outdated, isFalse);
      expect(pack.language_flag, 'DE');
      expect(AppStrings.hasLanguageDownloaded('de'), isTrue);
    });

    test('an optional key left out falls back to English', () {
      final values = full()..remove(optionalKeys.first);
      final pack = LanguagePacks.fromJson('de2', jsonEncode(values), () {});
      expect(pack.values.containsKey(optionalKeys.first), isFalse);
      // The getter still answers, in English.
      expect(const LanguagePack({}).language_flag, builtInEn['language_flag']);
    });

    test('a required key left out marks the pack outdated', () async {
      final required = allKeys.firstWhere((k) => !optionalKeys.contains(k));
      var outdated = false;
      LanguagePacks.fromJson('de3', jsonEncode(full()..remove(required)), () => outdated = true);
      await Future<void>.delayed(Duration.zero);
      expect(outdated, isTrue);
      expect(AppStrings.hasLanguageDownloaded('de3'), isFalse);
    });

    test('downloading again replaces the old pack', () {
      LanguagePacks.fromJson('de4', jsonEncode(full()), () {});
      LanguagePacks.fromJson('de4', jsonEncode(full()..['language_flag'] = 'DE2'), () {});
      expect(AppStrings.getAllDownloadedCodes().where((c) => c == 'de4'), hasLength(1));
    });
  });
}
