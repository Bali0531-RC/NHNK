import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/legacy_client.dart';

void main() {
  test('only an error naming the password locks the old API', () {
    bool refuses(String? message) => LegacyNeptunClient.refusesPassword(
        message == null ? '{"ErrorMessage":null}' : '{"ErrorMessage":"$message"}');
    expect(refuses('Hibás felhasználónév vagy jelszó!'), isTrue);
    expect(refuses('Invalid password'), isTrue);
    expect(refuses(null), isFalse);
    expect(refuses('Hálózati hiba: timeout'), isFalse);
    expect(refuses('A szerver karbantartás alatt áll.'), isFalse);
    expect(refuses('Túl sok hibás jelszó, captcha szükséges'), isFalse);
  });
}
