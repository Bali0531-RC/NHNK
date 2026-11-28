import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/Misc/cheer.dart';
import 'package:nhnk/Misc/html_message_view.dart';
import 'package:nhnk/Pages/setup_page.dart';
import 'package:nhnk/class_end_overrides.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/manual_exams.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();
    AppStrings.initialize();
    ManualExams.resetForTest();
    ClassEndOverrides.resetForTest();
  });

  test('ManualExams save, load, forClass matching, and delete work cleanly', () async {
    final classStart = DateTime(2026, 12, 3, 10, 0).millisecondsSinceEpoch;
    final classEnd = DateTime(2026, 12, 3, 11, 30).millisecondsSinceEpoch;
    final entry = api.CalendarEntry.fromModern(
      startEpoch: classStart,
      endEpoch: classEnd,
      location: 'B-201',
      title: 'Analízis I. (Előadás)',
      eventType: 0,
      subjectCode: 'ANAL1',
      teacher: 'Dr. Teszt',
      classInstanceId: 'cls-42',
    );

    final exam1 = ManualExam(
      id: 'ex-1',
      title: 'Analízis I. 1. ZH',
      dateMs: DateTime(2026, 12, 3, 10, 15).millisecondsSinceEpoch,
      notes: 'Integrálok',
      classInstanceId: 'cls-42',
      subjectTitle: 'Analízis I.',
    );
    final exam2 = ManualExam(
      id: 'ex-2',
      title: 'Másik tárgy ZH',
      dateMs: DateTime(2026, 12, 10, 14, 0).millisecondsSinceEpoch,
      subjectTitle: 'Fizika',
    );

    await ManualExams.save(exam1, reschedule: false);
    await ManualExams.save(exam2, reschedule: false);
    ManualExams.resetForTest();

    final loaded = await ManualExams.load();
    expect(loaded, hasLength(2));
    expect(ManualExams.forClass(entry).map((e) => e.id), ['ex-1']);

    await ManualExams.delete('ex-1', reschedule: false);
    expect(ManualExams.items.map((e) => e.id), ['ex-2']);
  });

  test('ClassEndOverrides classifies course kinds and adjusts effectiveEndMs', () async {
    expect(ClassEndOverrides.classify('Analízis I. (Előadás)'), CourseKind.theory);
    expect(ClassEndOverrides.classify('Analízis I. (Gyakorlat)'), CourseKind.practice);
    expect(ClassEndOverrides.classify('Fizika Labor'), CourseKind.lab);
    expect(ClassEndOverrides.classify('Valami óra'), CourseKind.all);

    await ClassEndOverrides.setMinute('Analízis I.', CourseKind.practice, 45);
    await ClassEndOverrides.setMinute('Analízis I.', CourseKind.all, 50);

    expect(ClassEndOverrides.getMinute('Analízis I. (Gyakorlat)', CourseKind.practice), 45);
    expect(ClassEndOverrides.getMinute('Analízis I. (Előadás)', CourseKind.theory), 50);

    final start = DateTime(2026, 12, 3, 10, 15).millisecondsSinceEpoch;
    final end = DateTime(2026, 12, 3, 12, 0).millisecondsSinceEpoch;
    final entry = api.CalendarEntry.fromModern(
      startEpoch: start,
      endEpoch: end,
      location: 'A-1',
      title: 'Analízis I. (Gyakorlat)',
      eventType: 0,
      subjectCode: 'ANAL1',
      teacher: '',
    );

    final adjusted = DateTime.fromMillisecondsSinceEpoch(ClassEndOverrides.effectiveEndMs(entry));
    expect(adjusted.hour, 11);
    expect(adjusted.minute, 45);
  });

  test('Cheer.lineFor returns deterministic lines only within 30 minutes', () {
    expect(Cheer.lineFor('Analízis', 45), isNull);
    expect(Cheer.lineFor('Analízis', 0), isNull);
    final soon = Cheer.lineFor('Analízis', 20);
    final last = Cheer.lineFor('Analízis', 5);
    expect(soon, isNotNull);
    expect(last, isNotNull);
    expect(soon, Cheer.lineFor('Analízis', 18));
    expect(soon, isNot(last));
  });

  test('PageDTO.loginCooldownSeconds applies exponential backoff starting at 3 failures', () {
    expect(PageDTO.loginCooldownSeconds(0), 0);
    expect(PageDTO.loginCooldownSeconds(1), 0);
    expect(PageDTO.loginCooldownSeconds(2), 0);
    expect(PageDTO.loginCooldownSeconds(3), 15);
    expect(PageDTO.loginCooldownSeconds(4), 30);
    expect(PageDTO.loginCooldownSeconds(5), 60);
    expect(PageDTO.loginCooldownSeconds(10), 300);
  });

  testWidgets('HtmlMessageView renders headings, lists, links, entities, and tables', (tester) async {
    const sampleHtml = '''
      <h2>Fontos &amp; közlemény</h2>
      <p>Részletek: <a href="https://nhnk.hu">NHNK oldal</a></p>
      <ul><li>Első &nbsp; pont</li><li>Második pont</li></ul>
      <blockquote>Idézet</blockquote>
      <table>
        <tr><th>Tárgy</th><th>Terem</th></tr>
        <tr><td>Analízis</td><td>B-201</td></tr>
      </table>
    ''';

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: HtmlMessageView(
            html: sampleHtml,
            baseStyle: TextStyle(fontSize: 14, color: Colors.black),
          ),
        ),
      ),
    ));

    expect(find.textContaining('Fontos & közlemény'), findsOneWidget);
    expect(find.textContaining('NHNK oldal'), findsOneWidget);
    expect(find.text('Analízis'), findsOneWidget);
    expect(find.text('B-201'), findsOneWidget);
  });
}
