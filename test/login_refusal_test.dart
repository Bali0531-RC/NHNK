import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;

void main() {
  test('a refused password stops automatic logins', () {
    final r = api.InstitutesRequest.looksLikeRefusal;
    expect(r(200, 'Hibás felhasználónév vagy jelszó!'), isTrue);
    expect(r(401, 'Invalid username or password'), isTrue);
    // An empty notification with a data block is still an answer.
    expect(r(200, '', answeredWithoutToken: true), isTrue);
    // Not about the password.
    expect(r(429, 'Hibás jelszó'), isFalse);
    expect(r(503, 'Hibás jelszó'), isFalse);
    expect(r(200, null), isFalse);
    expect(r(200, 'A rendszer karbantartás alatt áll', answeredWithoutToken: true), isFalse);
  });

  test('a throttle is not a refusal: a correct password gets it too', () {
    final r = api.InstitutesRequest.looksLikeRefusal;
    final t = api.InstitutesRequest.looksLikeThrottle;
    expect(t('Túl sok sikertelen próbálkozás, próbálja később'), isTrue);
    expect(t(null, captchaRequired: true), isTrue);
    expect(t('Hibás jelszó'), isFalse);
    expect(r(400, 'Túl sok sikertelen próbálkozás'), isFalse);
    expect(r(200, null, captchaRequired: true, answeredWithoutToken: true), isFalse);
  });
}
