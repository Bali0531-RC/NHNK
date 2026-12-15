import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;

void main() {
  test('only an explained, password-shaped answer counts as a refusal', () {
    final r = api.InstitutesRequest.looksLikeRefusal;
    expect(r(200, 'Hibás felhasználónév vagy jelszó!'), isTrue);
    expect(r(401, 'Invalid username or password'), isTrue);
    expect(r(429, 'Hibás jelszó'), isFalse); // rate limit is not a refusal
    expect(r(503, 'Hibás jelszó'), isFalse);
    expect(r(200, null), isFalse); // a shape change, not a verdict
    expect(r(403, 'Kérjük töltse ki a captcha mezőt'), isFalse);
    expect(r(200, 'A rendszer karbantartás alatt áll'), isFalse);
    expect(r(400, 'Túl sok sikertelen próbálkozás, próbálja később'), isFalse);
  });
}
