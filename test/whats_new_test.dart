import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/whats_new.dart';

const _media = 'https://raw.githubusercontent.com/Bali0531-RC/NHNK/main/whats-new/media/a.gif';

String _entry({String version = '2.2.0', List<Object?>? slides}) => jsonEncode({
      'version': version,
      'slides': slides ??
          [
            {
              'title': {'hu': 'Cím', 'en': 'Title'}
            }
          ],
    });

void main() {
  group('isTrustedWhatsNewUrl', () {
    test('accepts files inside whats-new of this repo', () {
      expect(isTrustedWhatsNewUrl(_media), isTrue);
    });

    test('rejects other hosts, repos, branches and schemes', () {
      for (final bad in [
        null,
        '',
        'http://raw.githubusercontent.com/Bali0531-RC/NHNK/main/whats-new/media/a.gif',
        'https://evil.example/Bali0531-RC/NHNK/main/whats-new/media/a.gif',
        'https://raw.githubusercontent.com/Someone/NHNK/main/whats-new/media/a.gif',
        'https://raw.githubusercontent.com/Bali0531-RC/NHNK/dev/whats-new/media/a.gif',
        'https://raw.githubusercontent.com/Bali0531-RC/NHNK/main/README.md',
        'https://raw.githubusercontent.com/Bali0531-RC/NHNK/main/whats-new/../pubspec.yaml',
        'https://raw.githubusercontent.com/Bali0531-RC/NHNK/main/whats-new/%2e%2e/x',
        'https://user@raw.githubusercontent.com/Bali0531-RC/NHNK/main/whats-new/a.gif',
        'https://raw.githubusercontent.com:8443/Bali0531-RC/NHNK/main/whats-new/a.gif',
      ]) {
        expect(isTrustedWhatsNewUrl(bad), isFalse, reason: '$bad');
      }
    });
  });

  group('versions', () {
    test('only plain dotted numbers are valid, since they build a URL', () {
      expect(isValidVersion('2.1.1'), isTrue);
      expect(isValidVersion('10.0'), isTrue);
      for (final bad in [null, '', '2', '2.1.1+50', '../x', '2.1.x', 'v2.1.1', '2.1.1/..', '1.2.3.4.5']) {
        expect(isValidVersion(bad), isFalse, reason: '$bad');
      }
    });

    test('compareVersions orders numerically and pads missing parts', () {
      expect(compareVersions('2.10.0', '2.9.9'), 1);
      expect(compareVersions('2.1', '2.1.0'), 0);
      expect(compareVersions('2.0.12', '2.1.0'), -1);
    });
  });

  group('LocalizedText', () {
    test('resolves exact, short, English then anything', () {
      final t = LocalizedText.parse({'hu': 'szia', 'en': 'hi'})!;
      expect(t.resolve('hu'), 'szia');
      expect(t.resolve('hu-HU'), 'szia');
      expect(t.resolve('de'), 'hi');
      expect(LocalizedText.parse({'hu': 'csak'})!.resolve('en'), 'csak');
    });

    test('blank or wrongly typed values are rejected', () {
      expect(LocalizedText.parse({'hu': '  '}), isNull);
      expect(LocalizedText.parse(5), isNull);
      expect(LocalizedText.parse(null), isNull);
    });
  });

  group('WhatsNewEntry.parse', () {
    test('parses a valid entry', () {
      final e = WhatsNewEntry.parse(_entry(), expectedVersion: '2.2.0')!;
      expect(e.version, '2.2.0');
      expect(e.slides.single.title.resolve('hu'), 'Cím');
    });

    test('rejects garbage, wrong version and empty slides', () {
      expect(WhatsNewEntry.parse('not json'), isNull);
      expect(WhatsNewEntry.parse('[]'), isNull);
      expect(WhatsNewEntry.parse(_entry(), expectedVersion: '9.9.9'), isNull);
      expect(WhatsNewEntry.parse(_entry(slides: [])), isNull);
      expect(WhatsNewEntry.parse(_entry(version: '../x')), isNull);
    });

    test('drops bad slides but keeps the rest', () {
      final e = WhatsNewEntry.parse(_entry(slides: [
        {'body': 'no title'},
        'nope',
        {'title': 'Good'},
      ]))!;
      expect(e.slides, hasLength(1));
      expect(e.slides.single.title.resolve('en'), 'Good');
    });

    test('an untrusted media url is dropped, the slide stays', () {
      final e = WhatsNewEntry.parse(_entry(slides: [
        {
          'title': 'x',
          'media': {'url': 'https://evil.example/a.gif'}
        },
      ]))!;
      expect(e.slides.single.media, isNull);
    });

    test('media type, aspect clamping and gif detection', () {
      final e = WhatsNewEntry.parse(_entry(slides: [
        {
          'title': 'x',
          'media': {'url': _media, 'aspect': 50}
        },
        {
          'title': 'y',
          'media': {'url': _media.replaceAll('.gif', '.png'), 'aspect': 1.5}
        },
      ]))!;
      expect(e.slides[0].media!.type, WhatsNewMediaType.gif);
      expect(e.slides[0].media!.aspect, closeTo(16 / 9, 1e-9));
      expect(e.slides[1].media!.type, WhatsNewMediaType.image);
      expect(e.slides[1].media!.aspect, 1.5);
    });

    test('caps the number of slides', () {
      final many = [for (var i = 0; i < 40; i++) {'title': 's$i'}];
      expect(WhatsNewEntry.parse(_entry(slides: many))!.slides, hasLength(12));
    });

    test('round-trips through toSource', () {
      final e = WhatsNewEntry.parse(_entry(slides: [
        {
          'title': {'hu': 'a', 'en': 'b'},
          'body': 'c',
          'icon': 'bell',
          'media': {'url': _media, 'aspect': 1.2}
        },
      ]))!;
      final again = WhatsNewEntry.parse(e.toSource())!;
      expect(again.slides.single.icon, 'bell');
      expect(again.slides.single.media!.url, _media);
      expect(again.slides.single.title.resolve('hu'), 'a');
    });
  });

  group('parseWhatsNewIndex', () {
    test('sorts newest first, dedupes and drops invalid entries', () {
      final src = jsonEncode({
        'versions': ['2.0.12', '2.1.1', 'junk', '2.1.1', '2.10.0', 5],
      });
      expect(parseWhatsNewIndex(src), ['2.10.0', '2.1.1', '2.0.12']);
    });

    test('bad input gives an empty list', () {
      expect(parseWhatsNewIndex('nope'), isEmpty);
      expect(parseWhatsNewIndex('{"versions": 3}'), isEmpty);
    });
  });

  group('decideWhatsNew', () {
    test('fresh install records silently and shows nothing', () {
      expect(decideWhatsNew(current: '2.2.0', lastSeen: null, hadPriorData: false), WhatsNewDecision.recordSilently);
    });

    test('an update from a build before this feature still shows', () {
      expect(decideWhatsNew(current: '2.2.0', lastSeen: null, hadPriorData: true), WhatsNewDecision.show);
    });

    test('shows after an upgrade, not twice, not on downgrade', () {
      expect(decideWhatsNew(current: '2.2.0', lastSeen: '2.1.1', hadPriorData: true), WhatsNewDecision.show);
      expect(decideWhatsNew(current: '2.2.0', lastSeen: '2.2.0', hadPriorData: true), WhatsNewDecision.skip);
      expect(decideWhatsNew(current: '2.1.1', lastSeen: '2.2.0', hadPriorData: true), WhatsNewDecision.skip);
    });

    test('an invalid current version never shows', () {
      expect(decideWhatsNew(current: 'dev', lastSeen: null, hadPriorData: true), WhatsNewDecision.skip);
    });
  });

  group('content shipped in the repo', () {
    test('index lists only versions that have a valid file', () {
      final dir = Directory('whats-new');
      final versions = parseWhatsNewIndex(File('${dir.path}/index.json').readAsStringSync());
      expect(versions, isNotEmpty);
      for (final v in versions) {
        final file = File('${dir.path}/$v.json');
        expect(file.existsSync(), isTrue, reason: '$v is listed but has no file');
        expect(WhatsNewEntry.parse(file.readAsStringSync(), expectedVersion: v), isNotNull, reason: '$v.json is invalid');
      }
    });

    test('every released version is in the index, and every media url exists', () {
      final dir = Directory('whats-new');
      final listed = parseWhatsNewIndex(File('${dir.path}/index.json').readAsStringSync()).toSet();
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final match = RegExp(r'^version:\s*(\d+\.\d+\.\d+)', multiLine: true).firstMatch(pubspec)!;
      final current = match.group(1)!;
      final files = dir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => n.endsWith('.json') && n != 'index.json')
          .map((n) => n.substring(0, n.length - 5))
          .toSet();

      // Notes for a version newer than pubspec are drafts written ahead of a release.
      // The app's own release (also for a 2.1.2-dev build) is listed: the app hides
      // index entries newer than itself, so people on older versions never see it.
      final drafts = files.where((v) => compareVersions(v, current) > 0).toSet();
      expect(files.difference(drafts), listed, reason: 'index.json and the released version files disagree');
      expect(listed.intersection(drafts), isEmpty, reason: 'unreleased drafts must not be in index.json yet');

      for (final v in files) {
        final entry = WhatsNewEntry.parse(File('${dir.path}/$v.json').readAsStringSync(), expectedVersion: v);
        expect(entry, isNotNull, reason: '$v.json is invalid');
        for (final slide in entry!.slides) {
          final url = slide.media?.url;
          if (url == null) continue;
          final rel = url.substring('https://$whatsNewHost$whatsNewBasePath'.length);
          expect(File('${dir.path}/$rel').existsSync(), isTrue, reason: '$v references missing $rel');
        }
      }
    });

    test('the current app version has notes, or the release forgot them', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final version = RegExp(r'^version:\s*(\d+\.\d+\.\d+)', multiLine: true).firstMatch(pubspec)!.group(1)!;
      expect(File('whats-new/$version.json').existsSync(), isTrue,
          reason: 'add whats-new/$version.json before releasing (see whats-new/README.md)');
    });
  });

  group('pre-release builds and the history list', () {
    test('a -dev or +build suffix maps to its release', () {
      expect(releaseVersionOf('2.1.2-dev'), '2.1.2');
      expect(releaseVersionOf('2.1.2-dev+51'), '2.1.2');
      expect(releaseVersionOf('2.1.2+52'), '2.1.2');
      expect(releaseVersionOf('2.1.1'), '2.1.1');
    });

    test('the history hides notes newer than the running app', () {
      const index = ['2.2.0', '2.1.2', '2.1.1'];
      expect(versionsVisibleTo(index, '2.1.1'), ['2.1.1']);
      expect(versionsVisibleTo(index, '2.1.2-dev'), ['2.1.2', '2.1.1']);
      expect(versionsVisibleTo(index, '2.2.0+60'), index);
      // An unreadable version does not hide everything.
      expect(versionsVisibleTo(index, 'weird'), index);
    });

    test('a 2.1.2-dev build is offered the 2.1.2 notes after an update', () {
      expect(
        decideWhatsNew(current: releaseVersionOf('2.1.2-dev'), lastSeen: '2.1.1', hadPriorData: true),
        WhatsNewDecision.show,
      );
      // The release itself does not show them a second time.
      expect(
        decideWhatsNew(current: releaseVersionOf('2.1.2'), lastSeen: '2.1.2', hadPriorData: true),
        WhatsNewDecision.skip,
      );
    });
  });
}
