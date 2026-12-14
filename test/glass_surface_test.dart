import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Widgets/glass_surface.dart';
import 'package:nhnk/colors.dart';

Widget _app(Widget child, {bool highContrast = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(highContrast: highContrast),
        child: LiquidGlassScope(child: Scaffold(body: child)),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppColors.initialize);
  tearDown(() => LiquidGlass.enabled.value = false);

  testWidgets('no BackdropFilter while the setting is off (the default)', (tester) async {
    expect(LiquidGlass.enabled.value, isFalse);
    await tester.pumpWidget(_app(const GlassSurface(child: Text('bar'))));
    expect(find.text('bar'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('a BackdropFilter appears when enabled, and goes when disabled again', (tester) async {
    await tester.pumpWidget(_app(const GlassSurface(child: Text('bar'))));
    LiquidGlass.enabled.value = true;
    await tester.pump();
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('bar'), findsOneWidget);

    LiquidGlass.enabled.value = false;
    await tester.pump();
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('high contrast keeps the solid surface', (tester) async {
    LiquidGlass.enabled.value = true;
    await tester.pumpWidget(_app(const GlassSurface(child: Text('bar')), highContrast: true));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('blur: false gives the tint without a BackdropFilter', (tester) async {
    await tester.pumpWidget(_app(const GlassSurface(enabled: true, blur: false, child: Text('bar'))));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('page layout: plain Column when off, floating bars with insets when on', (tester) async {
    EdgeInsets? seen;
    final layout = GlassPageLayout(
      header: const [SizedBox(height: 50, child: Text('header'))],
      body: (context, insets) {
        seen = insets;
        return ListView(children: const [Text('content')]);
      },
      footerDivider: const SizedBox(height: 1),
      footer: const GlassSurface(child: SizedBox(height: 70, child: Text('footer'))),
    );
    await tester.pumpWidget(_app(layout));
    expect(find.byType(BackdropFilter), findsNothing);
    expect(seen, EdgeInsets.zero);

    LiquidGlass.enabled.value = true;
    await tester.pump();
    await tester.pump(); // sizes are reported after the first glass frame
    expect(find.byType(BackdropFilter), findsNWidgets(2), reason: 'header and footer only');
    expect(seen!.top, 50);
    expect(seen!.bottom, greaterThanOrEqualTo(70));
    expect(find.text('content'), findsOneWidget);
  });
}
