import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/accounts.dart';

void main() {
  group('SavedAccount', () {
    test('round-trips through JSON, optional values included', () {
      const account = SavedAccount(
        username: 'ABC123',
        password: 'secret',
        instituteUrl: 'https://neptun.example.hu/hallgato',
        fallbackUrls: ['https://neptun2.example.hu/hallgato'],
        isModernApi: true,
        deviceCookie: 'cookie',
      );
      final back = SavedAccount.fromJson(account.toJson())!;
      expect(back.username, 'ABC123');
      expect(back.password, 'secret');
      expect(back.fallbackUrls, ['https://neptun2.example.hu/hallgato']);
      expect(back.isModernApi, isTrue);
      expect(back.deviceCookie, 'cookie');
      expect(back.accessToken, isNull);
    });

    test('keeps what stops a refused login from being retried', () {
      const parked = SavedAccount(
          username: 'ABC123', password: 'x', instituteUrl: 'https://neptun.example.hu/api',
          credentialsRejected: true, loginBackoffUntil: 1234, totpRefusals: 2);
      final back = SavedAccount.fromJson(parked.toJson())!;
      expect((back.credentialsRejected, back.loginBackoffUntil, back.totpRefusals), (true, 1234, 2));
    });

    test('leaves empty optional values out of the JSON', () {
      const account = SavedAccount(username: 'A', password: 'p', instituteUrl: 'https://x.hu/h', totpSecret: '');
      expect(account.toJson().containsKey('totpSecret'), isFalse);
    });

    test('rejects entries without credentials or address', () {
      expect(SavedAccount.fromJson({'username': 'A', 'password': '', 'instituteUrl': 'https://x.hu'}), isNull);
      expect(SavedAccount.fromJson({'username': 'A', 'password': 'p'}), isNull);
      expect(SavedAccount.fromJson('not a map'), isNull);
    });

    test('the same student survives failover to another node of the institute', () {
      const ws01 = SavedAccount(username: 'abc123', password: 'p', instituteUrl: 'https://neptun-ws01.uni-pannon.hu/hallgato',
          fallbackUrls: ['https://neptun-ws03.uni-pannon.hu/hallgato']);
      const ws03 = SavedAccount(username: 'ABC123', password: 'p', instituteUrl: 'https://neptun-ws03.uni-pannon.hu/hallgato');
      const otherStudent = SavedAccount(username: 'XYZ999', password: 'p', instituteUrl: 'https://neptun-ws03.uni-pannon.hu/hallgato');
      const otherSchool = SavedAccount(username: 'ABC123', password: 'p', instituteUrl: 'https://neptun.elte.hu/hallgato');
      expect(ws01.id, isNot(ws03.id));
      expect(ws01.sameAs(ws03), isTrue);
      expect(ws03.sameAs(ws01), isTrue);
      expect(ws01.sameAs(otherStudent), isFalse);
      expect(ws01.sameAs(otherSchool), isFalse);
    });

    test('hosted institutes on one host are different schools', () {
      const a = SavedAccount(username: 'ABC123', password: 'p', instituteUrl: 'https://host.sdakft.hu/bhfhw');
      const b = SavedAccount(username: 'ABC123', password: 'p', instituteUrl: 'https://host.sdakft.hu/gfehw');
      const legacy = SavedAccount(username: 'abc123', password: 'p', instituteUrl: 'https://host.sdakft.hu/BHFHW/login.aspx');
      expect(a.sameAs(b), isFalse);
      expect(a.sameAs(legacy), isTrue);
    });

    test('one id per Neptun code and server, whatever the letter case', () {
      const a = SavedAccount(username: 'abc123', password: 'p', instituteUrl: 'https://Neptun.Example.hu/hallgato');
      const b = SavedAccount(username: 'ABC123', password: 'q', instituteUrl: 'https://neptun.example.hu/other');
      expect(a.id, b.id);
      expect(a.host, 'neptun.example.hu');
    });
  });
}
