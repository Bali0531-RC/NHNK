import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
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

  test('only https institute hosts from the downloaded list are accepted', () {
    bool ok(String u) => api.InstitutesRequest.isAcceptableInstituteUrl(u);
    expect(ok('https://neptun.bme.hu/hallgatoi'), isTrue);
    expect(ok('https://neptun-ws01.uni-pannon.hu/hallgato/MobileService.svc'), isTrue);

    expect(ok('http://neptun.bme.hu/hallgatoi'), isFalse);
    expect(ok('https://user:pw@neptun.bme.hu/'), isFalse);
    expect(ok('https://203.0.113.7/hallgato'), isFalse);
    expect(ok('https://[::1]/hallgato'), isFalse);
    expect(ok('https://neptun/hallgato'), isFalse);
    expect(ok('https://neptun.bme.hu:8443/x'), isFalse);
    expect(ok('ftp://neptun.bme.hu'), isFalse);
    expect(ok(''), isFalse);
    expect(ok('NULL'), isFalse);
  });

  test('institute list parsing skips hostile or malformed entries', () {
    final list = api.InstitutesRequest.getDataFromInstitutesJSON([
      {'Name': 'Good', 'Url': 'https://neptun.good.hu/hallgato', 'Fallbacks': ['https://ws2.good.hu/x', 'http://plain.good.hu', 'javascript:1']},
      {'Name': 'Plain', 'Url': 'http://neptun.plain.hu/hallgato'},
      {'Name': 'Ip', 'Url': 'https://10.0.0.1/hallgato'},
      {'Name': 'NoUrl'},
      {'Url': 'https://neptun.noname.hu'},
      'garbage',
      42,
      {'Name': 'DEMO', 'Url': 'https://demo.example.com'},
    ]);
    expect(list.map((e) => e.Name), ['Good']);
    expect(list.single.Fallbacks, ['https://ws2.good.hu/x']);
  });

  test('custom Neptun URLs must be https', () {
    expect(PageDTO.isValidCustomNeptunUrl('http://neptun.bme.hu/hallgatoi'), isFalse);
    expect(PageDTO.isValidCustomNeptunUrl('https://u:p@neptun.bme.hu/hallgatoi'), isFalse);
  });
}
