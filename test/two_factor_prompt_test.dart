import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/two_factor_prompt.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';

void main() {
  group('usableTotpSecret', () {
    test('rejects a key that is still being typed', () {
      // Two base32 letters already decode to a byte; they must not count as a key.
      expect(usableTotpSecret('AB'), isNull);
      expect(usableTotpSecret('JBSWY3DPEHPK3PX'), isNull);
    });

    test('accepts a full key, with spaces, dashes or lower case', () {
      expect(usableTotpSecret('JBSWY3DPEHPK3PXP'), 'JBSWY3DPEHPK3PXP');
      expect(usableTotpSecret('jbsw y3dp-ehpk 3pxp'), 'JBSWY3DPEHPK3PXP');
    });

    test('accepts an otpauth link', () {
      expect(usableTotpSecret('otpauth://totp/Neptun:ABC?secret=JBSWY3DPEHPK3PXP&issuer=Neptun'), 'JBSWY3DPEHPK3PXP');
    });

    test('rejects characters outside base32', () {
      expect(usableTotpSecret('JBSWY3DPEHPK3PX1'), isNull);
    });
  });

  test('the answer reads as its code', () {
    expect(const TwoFactorAnswer('123456', secretToSave: 'X').toString(), '123456');
  });

  group('TwoFactorPrompt', () {
    Future<List<TwoFactorAnswer>> pump(WidgetTester tester) async {
      AppColors.initialize();
      AppStrings.initialize();
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final answers = <TwoFactorAnswer>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TwoFactorPrompt(onSubmit: (a) async => answers.add(a), onCancel: () {}),
          ),
        ),
      ));
      return answers;
    }

    testWidgets('sends a typed code at the sixth digit, with nothing to store', (tester) async {
      final answers = await pump(tester);
      await tester.enterText(find.byType(TextField), '12345');
      expect(answers, isEmpty);
      await tester.enterText(find.byType(TextField), '123456');
      expect(answers.single.code, '123456');
      expect(answers.single.secretToSave, isNull);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a key sends its code, and the key only when kept', (tester) async {
      final answers = await pump(tester);
      await tester.tap(find.byIcon(Icons.key_rounded));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'JBSW');
      await tester.pump();
      final button = find.byType(OutlinedButton);
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'JBSWY3DPEHPK3PXP');
      await tester.pump();
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      expect(answers.single.code, hasLength(6));
      expect(answers.single.secretToSave, isNull);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
