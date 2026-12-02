import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/html_message_view.dart';

void main() {
  group('HtmlMessageView.safeUri', () {
    test('allows web and mail links', () {
      expect(HtmlMessageView.safeUri('https://neptun.elte.hu/x')?.host, 'neptun.elte.hu');
      expect(HtmlMessageView.safeUri('http://example.com')?.host, 'example.com');
      expect(HtmlMessageView.safeUri('www.example.com')?.scheme, 'https');
      expect(HtmlMessageView.safeUri('mailto:someone@example.com'), isNotNull);
    });

    test('refuses everything else', () {
      for (final raw in [
        'intent://scan/#Intent;scheme=zxing;end',
        'tel:+3612345678',
        'sms:+3612345678',
        'market://details?id=evil.app',
        'javascript:alert(1)',
        'file:///data/data/hu.bali0531.nhnk.app/shared_prefs/x.xml',
        'content://media/external/file/1',
        'https://',
        'mailto:',
        '',
        'not a url',
      ]) {
        expect(HtmlMessageView.safeUri(raw), isNull, reason: raw);
      }
    });
  });

  group('HtmlMessageView.labelMismatch', () {
    Uri u(String s) => Uri.parse(s);

    test('flags a label that names another site', () {
      expect(HtmlMessageView.labelMismatch('neptun.elte.hu', u('https://evil.example/login')), isTrue);
      expect(HtmlMessageView.labelMismatch('https://neptun.elte.hu/hallgato', u('https://neptun-elte.evil.example')), isTrue);
    });

    test('lets matching hosts and ordinary text through', () {
      expect(HtmlMessageView.labelMismatch('neptun.elte.hu', u('https://neptun.elte.hu/x')), isFalse);
      expect(HtmlMessageView.labelMismatch('www.elte.hu', u('https://elte.hu')), isFalse);
      expect(HtmlMessageView.labelMismatch('Kattints ide', u('https://evil.example')), isFalse);
      expect(HtmlMessageView.labelMismatch('Részletek itt', u('https://elte.hu')), isFalse);
    });

    test('does not warn for mail links', () {
      expect(HtmlMessageView.labelMismatch('a@b.hu', u('mailto:c@d.hu')), isFalse);
    });
  });
}
