import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/totp.dart';
import 'package:nhnk/Pages/authenticator_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';

void main() {
  test('Totp helpers match RFC 6238 vectors, countdown, formatting, and URI round-trip', () {
    // RFC 6238 SHA1 test vector: ASCII "12345678901234567890" -> Base32 GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ
    const rfcSecret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
    final at59s = DateTime.fromMillisecondsSinceEpoch(59000, isUtc: true);
    expect(Totp.generate(rfcSecret, at: at59s), '287082');

    expect(Totp.remainingSeconds(at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)), 30);
    expect(Totp.remainingSeconds(at: DateTime.fromMillisecondsSinceEpoch(29000, isUtc: true)), 1);
    expect(Totp.remainingSeconds(at: DateTime.fromMillisecondsSinceEpoch(30000, isUtc: true)), 30);

    expect(
      Totp.windowProgress(at: DateTime.fromMillisecondsSinceEpoch(15000, isUtc: true)),
      closeTo(0.5, 0.0001),
    );

    final nextFrom59s = Totp.generateNext(rfcSecret, at: at59s);
    final at89s = DateTime.fromMillisecondsSinceEpoch(89000, isUtc: true);
    expect(nextFrom59s, Totp.generate(rfcSecret, at: at89s));

    expect(Totp.formatCode('287082'), '287 082');
    expect(Totp.formatCode('12345'), '12345');

    final uri = Totp.buildOtpAuthUri(
      secret: 'jbsw-y3dp ehpk 3pxp',
      account: 'ABC123',
      issuer: 'NHNK',
    );
    expect(uri, startsWith('otpauth://totp/'));
    expect(Totp.extractSecret(uri), 'JBSWY3DPEHPK3PXP');
  });

  testWidgets('AuthenticatorPage renders active code, countdown, and next preview without overflow', (tester) async {
    AppColors.initialize();
    AppStrings.initialize();
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const secret = 'JBSWY3DPEHPK3PXP';
    final fixedNow = DateTime.fromMillisecondsSinceEpoch(59000, isUtc: true);
    final expectedCode = Totp.formatCode(Totp.generate(secret, at: fixedNow)!);
    final expectedNext = Totp.formatCode(Totp.generateNext(secret, at: fixedNow)!);

    await tester.pumpWidget(
      MaterialApp(
        home: AuthenticatorPage(
          initialSecretOverride: secret,
          nowProvider: () => fixedNow,
          demoModeOverride: false,
          accountLabelOverride: 'TEST123 · neptun.example.hu',
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('TEST123 · neptun.example.hu'), findsOneWidget);
    expect(find.text(expectedCode), findsOneWidget);
    expect(find.text('1s'), findsOneWidget);
    expect(find.textContaining(expectedNext), findsOneWidget);

    // Unmount to verify periodic timer disposal leaves no pending timers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('AuthenticatorPage empty state validates invalid and otpauth keys with live preview', (tester) async {
    AppColors.initialize();
    AppStrings.initialize();
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final fixedNow = DateTime.fromMillisecondsSinceEpoch(59000, isUtc: true);
    final expectedPreview = Totp.formatCode(
      Totp.generate('JBSWY3DPEHPK3PXP', at: fixedNow)!,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AuthenticatorPage(
          initialSecretOverride: '',
          nowProvider: () => fixedNow,
          demoModeOverride: false,
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    final input = find.byType(TextField);
    expect(input, findsOneWidget);

    await tester.enterText(input, 'not-a-valid-key!');
    await tester.pump();
    expect(find.textContaining(RegExp(r'Érvénytelen kulcs|Invalid key')), findsOneWidget);

    await tester.enterText(
      input,
      'otpauth://totp/Neptun:ABC123?secret=JBSWY3DPEHPK3PXP&issuer=Neptun',
    );
    await tester.pump();
    expect(find.textContaining(expectedPreview), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
