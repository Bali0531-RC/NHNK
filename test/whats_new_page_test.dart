import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/whats_new_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/whats_new.dart';
import 'package:shared_preferences/shared_preferences.dart';

WhatsNewEntry _entry(int slides) => WhatsNewEntry(
      version: '2.2.0',
      headline: const LocalizedText({'en': 'Headline text'}),
      slides: [
        for (var i = 0; i < slides; i++)
          WhatsNewSlide(
            title: LocalizedText({'en': 'Slide ${i + 1} title'}),
            body: LocalizedText({'en': 'Slide ${i + 1} body'}),
            icon: 'calendar',
          ),
      ],
    );

Future<void> _host(WidgetTester tester, Widget Function(BuildContext) page) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: page)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({'UserSelectedLanguage': 1});
    AppColors.initialize();
    AppStrings.initialize();
  });

  testWidgets('walks through the slides with Next and closes on the last one', (tester) async {
    await _host(tester, (_) => WhatsNewPage(entry: _entry(3), replay: false));

    expect(find.text('v2.2.0'), findsOneWidget);
    expect(find.text('Headline text'), findsOneWidget);
    expect(find.text('Slide 1 title'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Slide 2 title'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Slide 3 title'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.byType(WhatsNewPage), findsNothing);
  });

  testWidgets('Skip closes immediately from the first slide', (tester) async {
    await _host(tester, (_) => WhatsNewPage(entry: _entry(3), replay: false));
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(find.byType(WhatsNewPage), findsNothing);
  });

  testWidgets('replay mode says Close instead of Skip', (tester) async {
    await _host(tester, (_) => WhatsNewPage(entry: _entry(2), replay: true));
    expect(find.text('Close'), findsOneWidget);
    expect(find.text('Skip'), findsNothing);
  });

  testWidgets('swiping moves between slides', (tester) async {
    await _host(tester, (_) => WhatsNewPage(entry: _entry(2), replay: false));
    expect(find.text('Next'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Slide 2 title'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);
  });

  testWidgets('a single slide offers Got it straight away', (tester) async {
    await _host(tester, (_) => WhatsNewPage(entry: _entry(1), replay: false));
    expect(find.text('Got it'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
  });

  testWidgets('does not overflow on a small screen with long text', (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 480 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final long = 'word ' * 120;
    final entry = WhatsNewEntry(
      version: '2.2.0',
      slides: [WhatsNewSlide(title: LocalizedText({'en': long}), body: LocalizedText({'en': long}))],
    );
    await _host(tester, (_) => WhatsNewPage(entry: entry, replay: false));
    expect(tester.takeException(), isNull);
    expect(find.text('Got it'), findsOneWidget);
  });
}
