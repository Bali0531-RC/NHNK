import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/tls_certs.dart';
import 'package:nhnk/tls_certs_io.dart' as tls_io;

void main() {
  test('bundled Sectigo OV R36 intermediate PEM loads into SecurityContext', () {
    final file = File(sectigoOvR36AssetPath);
    expect(file.existsSync(), isTrue);

    final pem = file.readAsStringSync();
    expect(pem, contains('-----BEGIN CERTIFICATE-----'));
    expect(pem, contains('-----END CERTIFICATE-----'));

    final context = SecurityContext(withTrustedRoots: true);
    expect(
      () => tls_io.registerIntermediateCertBytes(
        file.readAsBytesSync(),
        context: context,
      ),
      returnsNormally,
    );
  });

  test('installBundledIntermediateCerts is idempotent and never throws', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await installBundledIntermediateCerts();
    await installBundledIntermediateCerts();
  });
}
