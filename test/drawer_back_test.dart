import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/app_drawer.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';

void main() {
  testWidgets('an open drawer asks Android for Back and closes on it', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppColors.initialize();
    AppStrings.initialize();
    final handled = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') handled.add(call.arguments as bool);
      return null;
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final key = GlobalKey<ScaffoldState>();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        key: key,
        drawer: const AppDrawer(loggedInUsername: 'DEMO', loggedInURL: ''),
        body: const Text('HOME'),
      ),
    ));
    key.currentState!.openDrawer();
    await tester.pumpAndSettle();
    expect(handled.last, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(key.currentState!.isDrawerOpen, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
