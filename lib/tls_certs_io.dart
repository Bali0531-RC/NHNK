import 'dart:io';

import 'package:flutter/services.dart';

const String sectigoOvR36AssetPath = 'assets/certs/sectigo_ov_r36.pem';

bool _installed = false;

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
