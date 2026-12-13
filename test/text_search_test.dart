import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/text_search.dart';

void main() {
  test('search ignores case and Hungarian accents both ways', () {
    expect(TextSearch.matches('Jegyzőkönyv a ZH-ról', 'jegyzokonyv'), isTrue);
    expect(TextSearch.matches('Tanulmányi Osztály', 'TANULMANYI'), isTrue);
    expect(TextSearch.matches('Tanulmanyi Osztaly', 'osztály'), isTrue);
    expect(TextSearch.matches('Űrlap', 'urlap'), isTrue);
    expect(TextSearch.matches('Pannon Egyetem', 'debrecen'), isFalse);
  });

  test('an empty query matches everything', () {
    expect(TextSearch.matches('bármi', '  '), isTrue);
  });

  test('a pre-folded query is used as is', () {
    final q = TextSearch.fold('Őszi');
    expect(q, 'oszi');
    expect(TextSearch.matches('Őszi félév', q, queryFolded: true), isTrue);
  });
}
