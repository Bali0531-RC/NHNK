import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/onboarding/institute_search.dart';
import 'package:nhnk/Pages/setup_page.dart';

/// Hungarian institution names carry accents that people do not type when
/// searching, which made the old list look empty for a valid query.
void main() {
  const names = [
    'Óbudai Egyetem',
    'Szegedi Tudományegyetem',
    'A Tan Kapuja Buddhista Főiskola',
    'Budapesti Corvinus Egyetem',
  ];

  List<String> search(String query) =>
      names.where((n) => instituteMatches(n, query)).toList();

  test('an unaccented query finds an accented name', () {
    expect(search('obuda'), ['Óbudai Egyetem']);
    expect(search('tudomanyegyetem'), ['Szegedi Tudományegyetem']);
    expect(search('foiskola'), ['A Tan Kapuja Buddhista Főiskola']);
  });

  test('the accented spelling still works', () {
    expect(search('Óbudai'), ['Óbudai Egyetem']);
  });

  test('matching ignores case and surrounding space', () {
    expect(search('  CORVINUS '), ['Budapesti Corvinus Egyetem']);
  });

  test('an empty query is treated as matching everything', () {
    expect(search(''), names);
  });

  test('a query that matches nothing returns nothing', () {
    expect(search('cambridge'), isEmpty);
  });

  test('custom Neptun URL validation accepts both legacy and modern institution URLs', () {
    expect(PageDTO.isValidCustomNeptunUrl('https://neptun-ws01.uni-pannon.hu/hallgato/login.aspx'), isTrue);
    expect(PageDTO.isValidCustomNeptunUrl('https://neptun.uni-obuda.hu/ujhallgato/login'), isTrue);
    expect(PageDTO.isValidCustomNeptunUrl('https://neptun.bme.hu/hallgatoi'), isTrue);
    expect(PageDTO.isValidCustomNeptunUrl('https://neptun.elte.hu'), isFalse);
    expect(PageDTO.isValidCustomNeptunUrl('not a url'), isFalse);

    expect(
      PageDTO.normalizeCustomNeptunUrl('https://neptun-ws01.uni-pannon.hu/hallgato/login.aspx'),
      'https://neptun-ws01.uni-pannon.hu/hallgato/MobileService.svc',
    );
    expect(
      PageDTO.normalizeCustomNeptunUrl('https://neptun.bme.hu/hallgatoi/login/'),
      'https://neptun.bme.hu/hallgatoi',
    );
  });
}
