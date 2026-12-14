import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/two_factor_prompt.dart';
import 'package:nhnk/Popups/app_popup.dart';
import 'package:nhnk/Popups/popups.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';

void main() {
  late BuildContext host;

  Future<void> pumpHost(WidgetTester tester) async {
    AppColors.initialize();
    AppStrings.initialize();
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        host = context;
        return const Scaffold(body: Text('host page'));
      }),
    ));
  }

  testWidgets('ghost grade popup returns the picked grade index', (tester) async {
    await pumpHost(tester);
    int? result = 99;
    showGhostGradePopup(host).then((v) => result = v);
    await tester.pumpAndSettle();
    expect(isAppPopupOpen, isTrue);
    await tester.tap(find.text('4'));
    await tester.pump();
    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();
    expect(result, 3);
    expect(isAppPopupOpen, isFalse);
  });

  testWidgets('2FA popup stays open on a wrong code and is gone before success returns', (tester) async {
    await pumpHost(tester);
    final tries = <String>[];
    bool? result;
    showTwoFactorPopup(host, onSubmit: (answer) async {
      tries.add(answer.code);
      return answer.code == '222222';
    }).then((v) => result = v);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '111111');
    await tester.pumpAndSettle();
    expect(find.byType(TwoFactorPrompt), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(find.byType(TextField), '222222');
    await tester.pumpAndSettle();
    expect(tries, ['111111', '222222']);
    expect(result, isTrue);
    // The caller navigates only now; the popup must already be off the stack.
    expect(find.byType(TwoFactorPrompt), findsNothing);
    expect(find.text('host page'), findsOneWidget);
  });

  testWidgets('cancelling the 2FA popup returns false', (tester) async {
    await pumpHost(tester);
    bool? result;
    showTwoFactorPopup(host, onSubmit: (_) async => true).then((v) => result = v);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextButton).last);
    await tester.tap(find.byType(TextButton).last);
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
