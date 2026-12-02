import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/training_switcher.dart';
import 'package:nhnk/Misc/app_drawer.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    AppColors.initialize();
    AppStrings.initialize();
    TrainingSwitcher.invalidateCache();
  });

  test('StudentTraining.parseList and resolveActive handle MyTrainings payloads', () {
    final decoded = {
      'data': [
        {
          'studentTrainingId': 'tr-1',
          'trainingName': 'Programtervező informatikus BSc',
          'code': 'BSc-PTI',
          'trainingLevel': 'Alapképzés',
          'faculty': 'IK',
          'enrolmentYear': '2023/24/1',
          'actualStudentTraining': false,
        },
        {
          'studentTrainingId': 'tr-2',
          'trainingName': 'Mérnökinformatikus MSc',
          'code': 'MSc-MI',
          'trainingLevel': 'Mesterképzés',
          'faculty': 'VIK',
          'enrolmentYear': '2026/27/1',
          'actualStudentTraining': true,
        },
      ],
    };

    final list = StudentTraining.parseList(decoded);
    expect(list.length, 2);
    expect(list[0].stableKey, 'BSC-PTI|programtervező informatikus bsc');
    expect(list[1].subtitle, 'MSc-MI · Mesterképzés · VIK · 2026/27/1');

    // Preferred key wins over server `isActual`.
    expect(
      TrainingSwitcher.resolveActive(list, preferredKey: list[0].stableKey)?.id,
      'tr-1',
    );
    // Without preferred key, falls back to `isActual == true`.
    expect(TrainingSwitcher.resolveActive(list)?.id, 'tr-2');
    // Without either flag, falls back to first item.
    final unmarked = [for (final t in list) t.copyWith(isActual: false)];
    expect(TrainingSwitcher.resolveActive(unmarked)?.id, 'tr-1');
  });

  test('TrainingSwitcher.clearTrainingCaches wipes academic caches but keeps credentials and settings', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({
      'Username': 'ABC123',
      'URL': 'https://neptun.example.hu/hallgato',
      'SETTING_FontSize': 14,
      'HasLogin': 1,
      'CalendarCacheTime': '2026-12-01T10:00:00',
      'MarkbookCacheTime': '2026-12-01T10:00:00',
      'PaymentsCacheTime': '2026-12-01T10:00:00',
      'PeriodsCacheTime': '2026-12-01T10:00:00',
      'UpcomingCacheTime': 1700000000000,
      'UpcomingCacheEntries': <String>['row'],
      'HasCachedCalendar': 1,
      'HasCachedMarkbook': 1,
      'HasCachedPayments': 1,
      'HasCachedPeriods': 1,
      'TermHistoryIds': <String>['1', '2'],
      'TermHistoryNames': <String>['2025/26/1', '2025/26/2'],
      'TermCache_1': 'cached-term-data',
    });

    await TrainingSwitcher.clearTrainingCaches();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('Username'), 'ABC123');
    expect(prefs.getString('URL'), 'https://neptun.example.hu/hallgato');
    expect(prefs.getInt('SETTING_FontSize'), 14);
    expect(prefs.getInt('HasLogin'), 1);

    expect(prefs.getString('CalendarCacheTime'), isNull);
    expect(prefs.getString('MarkbookCacheTime'), isNull);
    expect(prefs.getString('PaymentsCacheTime'), isNull);
    expect(prefs.getString('PeriodsCacheTime'), isNull);
    expect(prefs.getInt('UpcomingCacheTime'), isNull);
    expect(prefs.getStringList('UpcomingCacheEntries'), isNull);
    expect(prefs.getStringList('TermHistoryIds'), isNull);
    expect(prefs.getStringList('TermHistoryNames'), isNull);
    expect(prefs.getString('TermCache_1'), isNull);

    expect(storage.DataCache.getHasCachedCalendar(), isFalse);
    expect(storage.DataCache.getHasCachedMarkbook(), isFalse);
    expect(storage.DataCache.getHasCachedPayments(), isFalse);
    expect(storage.DataCache.getHasCachedPeriods(), isFalse);
  });

  testWidgets('TrainingSwitcherSheet lists programs, marks active, and switches without overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const trainings = [
      StudentTraining(
        id: 'tr-bsc',
        name: 'Programtervező informatikus BSc',
        code: 'BSc-PTI',
        level: 'Nappali',
        faculty: 'IK',
        enrolmentYear: '2024/25/1',
        isActual: true,
      ),
      StudentTraining(
        id: 'tr-msc',
        name: 'Mérnökinformatikus MSc',
        code: 'MSc-MI',
        level: 'Esti',
        faculty: 'VIK',
        enrolmentYear: '2026/27/1',
        isActual: false,
      ),
    ];

    StudentTraining? selected;
    var succeeded = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrainingSwitcherSheet(
            trainings: trainings,
            activeId: 'tr-bsc',
            onSelect: (training) async {
              selected = training;
              return true;
            },
            onSuccess: () => succeeded = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Programtervező informatikus BSc'), findsOneWidget);
    expect(find.text('Mérnökinformatikus MSc'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.tap(find.text('Mérnökinformatikus MSc'));
    await tester.pumpAndSettle();

    expect(selected?.id, 'tr-msc');
    expect(succeeded, isTrue);
  });
}
