import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/link_text.dart';

void main() {
  test('sentence punctuation is not part of a link', () {
    expect(trimLinkPunctuation('https://forms.gle/abc123.'), 'https://forms.gle/abc123');
    expect(trimLinkPunctuation('https://a.hu/x).'), 'https://a.hu/x');
    expect(trimLinkPunctuation('mailto:a@b.hu,'), 'mailto:a@b.hu');
  });

  test('brackets and entities that belong to the link stay', () {
    expect(trimLinkPunctuation('https://a.hu/A_(b)'), 'https://a.hu/A_(b)');
    expect(trimLinkPunctuation('https://a.hu/?q=1&amp;'), 'https://a.hu/?q=1&amp;');
  });
}
