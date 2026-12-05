import 'dart:convert' show utf8;
import 'dart:io';

import 'package:flutter/services.dart';

import 'API/elte_http_client_io.dart' show harica2021RsaRootPem;

const String sectigoOvR36AssetPath = 'assets/certs/sectigo_ov_r36.pem';

bool _installed = false;
bool _hariicaInstalled = false;

/// Registers PEM-encoded intermediate/root CA bytes into [context] (defaults to
/// [SecurityContext.defaultContext]).
void registerIntermediateCertBytes(
  List<int> pemBytes, {
  SecurityContext? context,
}) {
  (context ?? SecurityContext.defaultContext)
      .setTrustedCertificatesBytes(pemBytes);
}

/// Installs bundled public intermediate CA certificates needed by strict
/// native TLS stacks.
///
/// Semmelweis's `neptunweb.semmelweis.hu` omits the Sectigo OV R36
/// intermediate CA from its TLS handshake; registering the public intermediate
/// preserves full hostname/expiry/signature verification without disabling TLS
/// checks.
Future<void> installBundledIntermediateCerts() async {
  // ELTE (neptun.elte.hu, hallgatoN.neptun.elte.hu) chains to HARICA TLS RSA Root CA
  // 2021, which phones with an old Android root store do not know: every call, not just
  // the login, then fails with HandshakeException / CERTIFICATE_VERIFY_FAILED and the app
  // shows "Neptun not reachable". It is a public root; trusting it keeps hostname,
  // expiry and signature checks. Registered once and independently of the asset below.
  if (!_hariicaInstalled) {
    try {
      registerIntermediateCertBytes(utf8.encode(harica2021RsaRootPem));
      _hariicaInstalled = true;
    } catch (_) {}
  }
  if (_installed) return;
  try {
    final data = await rootBundle.load(sectigoOvR36AssetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    registerIntermediateCertBytes(bytes);
    _installed = true;
  } catch (_) {}
}
