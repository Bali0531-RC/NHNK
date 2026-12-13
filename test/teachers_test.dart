import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/Pages/teachers_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:nhnk/teachers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // fullCleanReset clears the home-screen widget, which has no plugin in tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async => null);
    AppColors.initialize();
    AppStrings.initialize();
    TeachersDirectory.resetForTest();
    // fullCleanReset clears the home screen widget, which goes through home_widget.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('home_widget'), (_) async => null);
  });

  test('TeachersDirectory extracts unique teachers and subjects from calendar entries', () {
    final entries = [
      api.CalendarEntry.fromModern(
        startEpoch: 1000,
        endEpoch: 2000,
        location: 'E-102',
        title: 'Diszkrét matematika (előadás)',
        eventType: 0,
        subjectCode: 'DM1',
        teacher: 'Dr. Szabó Béla, Dr. Kovács Eszter',
      ),
      api.CalendarEntry.fromModern(
        startEpoch: 3000,
        endEpoch: 4000,
        location: 'E-103',
        title: 'Analízis I. (gyakorlat)',
        eventType: 0,
        subjectCode: 'AN1',
        teacher: 'Dr. Szabó Béla',
      ),
      api.CalendarEntry.fromModern(
        startEpoch: 5000,
        endEpoch: 6000,
        location: 'E-104',
        title: 'Testnevelés',
        eventType: 0,
        subjectCode: 'PE',
        teacher: 'Nincs megadva',
      ),
    ];

    final extracted = TeachersDirectory.extractFromEntries(entries);
    expect(extracted.map((t) => t.name), ['Dr. Kovács Eszter', 'Dr. Szabó Béla']);
    expect(extracted[1].subjects, ['Analízis I.', 'Diszkrét matematika']);
  });

  test('TeachersDirectory persists saved email/phone and is wiped by fullCleanReset (logout)', () async {
    await TeachersDirectory.save(
      const TeacherContact(
        id: 'custom_1',
        name: 'Dr. Teszt Elek',
        email: 'teszt.elek@uni.hu',
        phone: '+36 30 123 4567',
        office: 'A-204',
        isCustom: true,
      ),
    );

    await storage.DataCache.fullCleanReset();
    TeachersDirectory.resetForTest();

    // Teachers' contact details are personal data and must not outlive a logout, or the
    // next account on the same phone would inherit them.
    final restored = await TeachersDirectory.loadSaved();
    expect(restored, isEmpty);
  });

  test('TeachersDirectory.syncFromEntries creates cards on login and preserves user edits', () async {
    await storage.DataCache.setIsDemoAccount(0);
    await TeachersDirectory.save(
      const TeacherContact(
        id: 'teacher_drszabóbéla',
        name: 'Dr. Szabó Béla',
        email: 'szabo@uni.hu',
        phone: '+36 1 555 0100',
        subjects: ['Analízis I.'],
      ),
    );

    final entries = [
      api.CalendarEntry.fromModern(
        startEpoch: 1000,
        endEpoch: 2000,
        location: 'E-102',
        title: 'Diszkrét matematika (előadás)',
        eventType: 0,
        subjectCode: 'DM1',
        teacher: 'Dr. Szabó Béla',
      ),
      api.CalendarEntry.fromModern(
        startEpoch: 3000,
        endEpoch: 4000,
        location: 'E-103',
        title: 'Fizika (előadás)',
        eventType: 0,
        subjectCode: 'FIZ1',
        teacher: 'Dr. Új Oktató',
      ),
    ];

    await TeachersDirectory.syncFromEntries(entries);
    TeachersDirectory.resetForTest();

    final saved = await TeachersDirectory.loadSaved();
    expect(saved.map((t) => t.name).toSet(), {'Dr. Szabó Béla', 'Dr. Új Oktató'});
    final szabo = saved.firstWhere((t) => t.name == 'Dr. Szabó Béla');
    expect(szabo.email, 'szabo@uni.hu');
    expect(szabo.phone, '+36 1 555 0100');
    expect(szabo.subjects, ['Analízis I.', 'Diszkrét matematika']);
  });

  testWidgets('TeachersPage renders demo teachers with email and phone and filters search', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await storage.DataCache.setIsDemoAccount(1);

    await tester.pumpWidget(
      const MaterialApp(home: TeachersPage()),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(find.text('Dr. Horváth Gábor'), findsOneWidget);
    expect(find.text('horvath.gabor@inf.nhnk.hu'), findsOneWidget);
    expect(find.text('+36 1 372-2500 / 8405'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Varga');
    await tester.pump();

    expect(find.text('Dr. Varga Zsolt'), findsOneWidget);
    expect(find.text('varga.zsolt@inf.nhnk.hu'), findsOneWidget);
    expect(find.text('Dr. Horváth Gábor'), findsNothing);
  });

  test('TeachersDirectory name and phone helpers', () {
    expect(TeachersDirectory.withoutTitles('Dr. Bertók Ákos Botond'), 'Bertók Ákos Botond');
    expect(TeachersDirectory.withoutTitles('Dr Kegyes Tamás'), 'Kegyes Tamás');
    expect(TeachersDirectory.withoutTitles('dr. Baumgartner János'), 'Baumgartner János');
    expect(TeachersDirectory.withoutTitles('Prof. Dr. Szabó Béla PhD'), 'Szabó Béla');
    expect(TeachersDirectory.withoutTitles('Dr.'), 'Dr.');

    expect(TeachersDirectory.fold('Dr. Szabó Béla'), contains('szabo bela'));
    expect(TeachersDirectory.fold('Horváth Gábor').contains('gabor'), isTrue);

    expect(TeachersDirectory.dialable('+36 1 372-2500 / 8405'), '+3613722500');
    expect(TeachersDirectory.dialable('+36 88 624 000 (belső 6122)'), '+3688624000');
    expect(TeachersDirectory.dialable('+36 88 624-000 mellék 12'), '+3688624000');
    expect(TeachersDirectory.dialable('06-30-123-4567'), '06301234567');
  });
}
