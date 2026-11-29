import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nhnk/Misc/offline_notice.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/neptun_outage_watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();
    AppStrings.initialize();
    NeptunOutageWatch.resetForTest();
  });

  test('buildProbeUri strips legacy MobileService suffix and preserves hallgato root', () {
    expect(
      NeptunOutageWatch.buildProbeUri('https://neptun.example.edu/hallgato/MobileService.svc')
          .toString(),
      'https://neptun.example.edu/hallgato/api/Account/Authenticate',
    );
    expect(
      NeptunOutageWatch.buildProbeUri('https://neptun.example.edu/hallgato').toString(),
      'https://neptun.example.edu/hallgato/api/Account/Authenticate',
    );
  });

  test('probeOnce stays active on HTTP 503 and fires one alert + disables watch on recovery', () async {
    await NeptunOutageWatch.startWatch(scheduleBackground: false);
    NeptunOutageWatch.outageNotifier.value = true;
    var notifyCount = 0;

    final downClient = MockClient((_) async => http.Response('Service Unavailable', 503));
    final first = await NeptunOutageWatch.probeOnce(
      client: downClient,
      instituteUrlOverride: 'https://neptun.example.edu/hallgato/MobileService.svc',
      notify: (_, __) async => notifyCount++,
    );
    expect(first, isFalse);
    expect(notifyCount, 0);
    expect(NeptunOutageWatch.isWatching, isTrue);

    final upClient = MockClient((_) async => http.Response('{}', 401));
    final second = await NeptunOutageWatch.probeOnce(
      client: upClient,
      instituteUrlOverride: 'https://neptun.example.edu/hallgato/MobileService.svc',
      notify: (_, __) async => notifyCount++,
    );
    expect(second, isTrue);
    expect(notifyCount, 1);
    expect(NeptunOutageWatch.isWatching, isFalse);
    expect(NeptunOutageWatch.isServerOutage, isFalse);
  });

  testWidgets('OfflineBanner toggles outage watch pill when tapped', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OfflineBanner(),
        ),
      ),
    );

    expect(find.byType(OfflineBanner), findsOneWidget);
    expect(find.textContaining('Notify when back'), findsOneWidget);

    await tester.tap(find.textContaining('Notify when back'));
    await tester.pumpAndSettle();

    expect(NeptunOutageWatch.isWatching, isTrue);
    expect(find.textContaining('Watching ✓'), findsOneWidget);

    await tester.tap(find.textContaining('Watching ✓'));
    await tester.pumpAndSettle();

    expect(NeptunOutageWatch.isWatching, isFalse);
    expect(find.textContaining('Notify when back'), findsOneWidget);
  });
}
