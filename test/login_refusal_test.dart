import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;

void main() {
  test('which login answers stop automatic logins', () {
    final r = api.InstitutesRequest.looksLikeRefusal;
    expect(r(200, 'Hibás felhasználónév vagy jelszó!'), isTrue);
    expect(r(401, 'Invalid username or password'), isTrue);
    // Escalation: repeating the login only extends the lockout.
    expect(r(400, 'Túl sok sikertelen próbálkozás, próbálja később'), isTrue);
    expect(r(200, null, captchaRequired: true), isTrue);
    // An empty notification with a data block is still an answer.
    expect(r(200, '', answeredWithoutToken: true), isTrue);
    // Not about the password.
    expect(r(429, 'Hibás jelszó'), isFalse);
    expect(r(503, 'Hibás jelszó'), isFalse);
    expect(r(200, null), isFalse);
    expect(r(200, 'A rendszer karbantartás alatt áll', answeredWithoutToken: true), isFalse);
  });
}
