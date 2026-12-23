import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/Misc/whole_words.dart';
import 'package:nhnk/Pages/exam_center_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/exam_center.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/manual_exams.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:shared_preferences/shared_preferences.dart';

/// Shapes as observed on Pannon's Neptun (2026-12), trimmed to the fields we use
/// plus a few we ignore, so unknown fields are known not to break parsing.
Map<String, dynamic> offeredExam({
  required String examId,
  required String from,
  required String to,
  int strength = 24,
  int? maxStrength = 300,
  int waiting = 0,
  bool registered = false,
}) =>
    {
      'courseExamId': 'ce-$examId',
      'examId': examId,
      'examType': 'Írásbeli',
      'courseExamType': 'Írásbeli',
      'fromDate': from,
      'toDate': to,
      'courseId': '244a',
      'courseCode': 'HNV_01',
      'strength': strength,
      'courseStrength': 20,
      'lessThanMin': false,
      'maxCourseStrength': null,
      'minStrength': null,
      'waitingStrength': waiting,
      'examTutors': 'Dr. Bertók Ákos Botond, Dr. Heidl Attila',
      'description': 'PC0, I2 és I3 szükséges',
      'onlineMeetingCount': 0,
      'examSignin': false,
      'maxStrength': maxStrength,
      'examSignInId': null,
      'waitingListNumber': 0,
      'examPrerequisiteType': '',
      'uiDisplayState': registered
          ? {'type': 1, 'reasons': ['Felvéve']}
          : {'type': 0, 'reasons': []},
    };

Map<String, dynamic> offeredSubject(String id, String name, List<Map<String, dynamic>> exams) => {
      'subjectId': id,
      'subjectName': '$name\t',
      'subjectCode': 'VEMISAB146AP',
      'uiDisplayState': {'type': 0, 'reasons': []},
      'examList': exams,
    };

final registeredResponse = [
  {
    'subjectCode': 'VEMIMAB144IN',
    'subjectName': 'Informatikai rendszerek\t',
    'registeredExamList': [
      {
        'courseExamId': 'ecb9',
        'examId': 'e108',
        'courseId': 'c1',
        'examType': 'Írásbeli és szóbeli',
        'exactedTime': null,
        'fromDate': '2027-01-08T08:00:00',
        'toDate': '2027-01-08T13:00:00',
        'courseCode': 'HNV_01',
        'strength': 17,
        'minStrength': null,
        'maxStrength': 36,
        'waitingStrength': 0,
        'maxWaitingStrength': 0,
        'examRooms': 'A.AL.A01 (A.AL.A01)',
        'examTutors': 'Dr. Teszt Elek',
        'description': '',
        'examSigninType': 'Vizsga',
        'courseExamStrength': 17,
        'courseExamMaxStrength': 36,
        'isWaiting': false,
        'onlineMeetingCount': 0,
        'missed': false,
        'justifiedMissing': false,
        'notEvaluable': false,
      },
    ],
  },
  {
    'subjectCode': 'VEMISAB146AP',
    'subjectName': 'A programozás alapjai',
    'registeredExamList': [
      {
        'examId': 'p1',
        'examType': 'Írásbeli',
        'fromDate': '2027-01-11T10:00:00',
        'toDate': '2027-01-11T12:00:00',
        'strength': 24,
        'maxStrength': 300,
        'examRooms': 'I. ép. 101',
        'isWaiting': false,
      },
    ],
  },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async => null);
    AppColors.initialize();
    AppStrings.initialize();
    await storage.DataCache.setIsDemoAccount(0);
    ExamCenterApi.getData = api.NeptunModernClient.getData;
  });

  group('parsing', () {
    test('GetExamsList: trims names, reads seats, registration and fullness', () {
      final subjects = ExamCenterParser.subjects([
        offeredSubject('b9f1', 'A programozás alapjai', [
          offeredExam(examId: '72ff', from: '2026-12-14T10:00:00', to: '2026-12-14T12:00:00'),
          offeredExam(examId: 'full', from: '2026-12-21T10:00:00', to: '2026-12-21T12:00:00', strength: 300, waiting: 3),
          offeredExam(examId: 'mine', from: '2027-01-11T10:00:00', to: '2027-01-11T12:00:00', registered: true),
          offeredExam(examId: 'nolimit', from: '2026-12-16T10:00:00', to: '2026-12-16T12:00:00', maxStrength: null),
        ]),
      ]);
      expect(subjects, hasLength(1));
      final s = subjects.single;
      expect(s.subjectName, 'A programozás alapjai');
      expect(s.subjectId, 'b9f1');
      expect(s.exams.map((e) => e.examId), ['72ff', 'nolimit', 'full', 'mine']);

      final first = s.exams.first;
      expect(first.type, 'Írásbeli');
      expect(first.from, DateTime(2026, 12, 14, 10));
      expect(first.to, DateTime(2026, 12, 14, 12));
      expect(first.seatsLabel, '24/300');
      expect(first.isFull, isFalse);
      expect(first.registered, isFalse);
      expect(first.tutors, 'Dr. Bertók Ákos Botond, Dr. Heidl Attila');
      expect(first.description, 'PC0, I2 és I3 szükséges');

      final full = s.exams.firstWhere((e) => e.examId == 'full');
      expect(full.isFull, isTrue);
      expect(full.waitingStrength, 3);

      expect(s.exams.firstWhere((e) => e.examId == 'mine').registered, isTrue);
      final unlimited = s.exams.firstWhere((e) => e.examId == 'nolimit');
      expect(unlimited.isFull, isFalse);
      expect(unlimited.seatsLabel, '24/∞');
    });

    test('GetRegisteredExamsList is flattened and sorted', () {
      final reg = ExamCenterParser.registered(registeredResponse);
      expect(reg.map((r) => r.examId), ['e108', 'p1']);
      expect(reg.first.subjectName, 'Informatikai rendszerek');
      expect(reg.first.subjectCode, 'VEMIMAB144IN');
      expect(reg.first.rooms, 'A.AL.A01 (A.AL.A01)');
      expect(reg.first.type, 'Írásbeli és szóbeli');
      expect(reg.first.to, DateTime(2027, 1, 8, 13));
      expect(reg.first.maxStrength, 36);
    });

    test('GetTerms picks the newest term', () {
      final terms = ExamCenterParser.terms([
        {'value': 'old', 'text': '2025/26/2'},
        {'value': 'fa818447-0000', 'text': '2026/27/1'},
      ]);
      expect(terms, hasLength(2));
      expect(ExamCenterParser.newestTerm(terms)!.id, 'fa818447-0000');
      expect(ExamCenterParser.terms(null), isEmpty);
    });

    test('offered dates found in the registered list are marked registered', () {
      final subjects = ExamCenterParser.subjects([
        offeredSubject('s', 'X', [offeredExam(examId: 'p1', from: '2027-01-11T10:00:00', to: '2027-01-11T12:00:00')]),
      ]);
      final marked = ExamCenterParser.markRegistered(subjects, ExamCenterParser.registered(registeredResponse));
      expect(marked.single.exams.single.registered, isTrue);
    });
  });

  group('analysis', () {
    RegisteredExam reg(String id, DateTime from, DateTime to) =>
        RegisteredExam(examId: id, subjectCode: id, subjectName: 'Subject $id', from: from, to: to);

    test('overlapping registered exams and manual ZH clash', () {
      final list = [
        reg('a', DateTime(2027, 1, 8, 8), DateTime(2027, 1, 8, 13)),
        reg('b', DateTime(2027, 1, 8, 12), DateTime(2027, 1, 8, 14)),
        reg('c', DateTime(2027, 1, 11, 10), DateTime(2027, 1, 11, 12)),
        reg('d', DateTime(2027, 1, 14, 10), DateTime(2027, 1, 14, 12)),
      ];
      final manual = [
        ManualExam(id: 'm', title: 'Fizika ZH', dateMs: DateTime(2027, 1, 14, 11, 30).millisecondsSinceEpoch),
        // Ends exactly when c starts: touching is not a clash.
        ManualExam(id: 'n', title: 'Early', dateMs: DateTime(2027, 1, 11, 8, 30).millisecondsSinceEpoch),
      ];
      final clashes = ExamAnalysis.clashes(list, manual);
      expect(clashes[0]!.single.title, 'Subject b');
      expect(clashes[1]!.single.title, 'Subject a');
      expect(clashes.containsKey(2), isFalse);
      expect(clashes[3]!.single.isManual, isTrue);
      expect(clashes[3]!.single.title, 'Fizika ZH');
    });

    test('gap days between consecutive exams', () {
      final gaps = ExamAnalysis.gapsInDays([
        reg('a', DateTime(2027, 1, 8, 8), DateTime(2027, 1, 8, 10)),
        reg('b', DateTime(2027, 1, 8, 14), DateTime(2027, 1, 8, 16)),
        reg('c', DateTime(2027, 1, 9, 10), DateTime(2027, 1, 9, 12)),
        reg('d', DateTime(2027, 1, 12, 10), DateTime(2027, 1, 12, 12)),
      ]);
      expect(gaps, [null, -1, 0, 2]);
      expect(ExamAnalysis.daysUntil(DateTime(2027, 1, 12, 1), DateTime(2027, 1, 10, 23)), 2);
    });
  });

  group('watches', () {
    final now = DateTime(2026, 12, 13, 12);
    List<ExamSubject> subjectsWith({required int strength, List<String> extra = const []}) =>
        ExamCenterParser.subjects([
          offeredSubject('b9f1', 'A programozás alapjai', [
            offeredExam(examId: 'x1', from: '2026-12-21T10:00:00', to: '2026-12-21T12:00:00', strength: strength),
            for (final id in extra) offeredExam(examId: id, from: '2027-01-20T10:00:00', to: '2027-01-20T12:00:00'),
          ]),
        ]);

    test('seat watch fires once per full -> free change', () {
      final subjects = subjectsWith(strength: 300);
      final watch = ExamWatches.seatWatchFor('t', subjects.single, subjects.single.exams.single);
      expect(watch.lastFull, isTrue);

      var r = ExamWatches.evaluate([watch], 't', subjects, now);
      expect(r.events, isEmpty);

      r = ExamWatches.evaluate(r.watches, 't', subjectsWith(strength: 299), now);
      expect(r.events, hasLength(1));
      expect(r.events.single.exam.seatsLabel, '299/300');

      // Still free: no repeat.
      r = ExamWatches.evaluate(r.watches, 't', subjectsWith(strength: 298), now);
      expect(r.events, isEmpty);

      // Full again, then free again: a new event.
      r = ExamWatches.evaluate(r.watches, 't', subjectsWith(strength: 300), now);
      expect(r.events, isEmpty);
      r = ExamWatches.evaluate(r.watches, 't', subjectsWith(strength: 250), now);
      expect(r.events, hasLength(1));
    });

    test('seat watches for past exams are dropped', () {
      final subjects = subjectsWith(strength: 300);
      final watch = ExamWatches.seatWatchFor('t', subjects.single, subjects.single.exams.single);
      final r = ExamWatches.evaluate([watch], 't', subjects, DateTime(2026, 12, 22));
      expect(r.watches, isEmpty);
      expect(r.events, isEmpty);
    });

    test('new-date watch fires once for unseen exam ids', () {
      final watch = ExamWatches.newDateWatchFor('t', subjectsWith(strength: 1).single);
      var r = ExamWatches.evaluate([watch], 't', subjectsWith(strength: 1), now);
      expect(r.events, isEmpty);

      r = ExamWatches.evaluate(r.watches, 't', subjectsWith(strength: 1, extra: ['n1']), now);
      expect(r.events, hasLength(1));
      expect(r.events.single.exam.examId, 'n1');

      r = ExamWatches.evaluate(r.watches, 't', subjectsWith(strength: 1, extra: ['n1']), now);
      expect(r.events, isEmpty);
    });

    test('notification text is localised', () {
      final subjects = subjectsWith(strength: 299);
      final watch = ExamWatches.seatWatchFor('t', subjects.single, subjects.single.exams.single);
      final event = ExamWatchEvent(watch, subjects.single.exams.single);
      final (huTitle, huBody) = ExamWatches.notificationText(event, hu: true);
      final (enTitle, _) = ExamWatches.notificationText(event, hu: false);
      expect(huTitle, 'Felszabadult egy vizsgahely');
      expect(huBody, contains('A programozás alapjai'));
      expect(huBody, contains('12.21. 10:00'));
      expect(enTitle, 'An exam seat opened up');
    });

    test('background check does no request without watches, two with', () async {
      final calls = <String>[];
      ExamCenterApi.getData = (path) async {
        calls.add(path);
        return [
          offeredSubject('b9f1', 'A programozás alapjai', [
            offeredExam(examId: 'x1', from: '2026-12-21T10:00:00', to: '2026-12-21T12:00:00', strength: 120),
          ]),
        ];
      };
      final sent = <String>[];
      Future<void> notify(String title, String body) async => sent.add(title);

      expect(await ExamWatches.runBackgroundCheck(now: now, notify: notify), isTrue);
      expect(calls, isEmpty);

      final full = subjectsWith(strength: 300);
      await ExamWatches.add(ExamWatches.seatWatchFor('term-1', full.single, full.single.exams.single));
      expect(await ExamWatches.runBackgroundCheck(now: now, notify: notify), isTrue);
      // Offered exams, plus the ones already signed up for (no seat alert for those).
      expect(calls, hasLength(2));
      expect(calls.first, startsWith('ExamRegistration/GetExamsList?request.termId=term-1'));
      expect(calls.last, startsWith('ExamRegisteredExams/GetRegisteredExamsList?request.termId=term-1'));
      expect(sent, hasLength(1));

      // Persisted snapshot: the next run is quiet.
      await ExamWatches.runBackgroundCheck(now: now, notify: notify);
      expect(sent, hasLength(1));
      expect((await ExamWatches.load()).single.lastFull, isFalse);
    });
  });

  group('loading', () {
    test('an empty next term gives way to the one with exams', () async {
      ExamCenterApi.getData = (path) async {
        if (path.startsWith('Exam/GetTerms')) {
          return [
            {'value': 'next', 'text': '2026/27/2'},
            {'value': 'now', 'text': '2026/27/1'},
          ];
        }
        if (path.startsWith('ExamRegistration/GetExamsList') && path.contains('termId=now')) {
          return [
            offeredSubject('b9f1', 'A programozás alapjai', [
              offeredExam(examId: 'x1', from: '2026-12-21T10:00:00', to: '2026-12-21T12:00:00'),
            ]),
          ];
        }
        return path.startsWith('ExamOverview') ? null : [];
      };

      expect((await ExamCenterApi.load())!.termId, 'now');
      expect((await ExamCenterApi.load(termId: 'next'))!.termId, 'next');
    });

    test('pages through 100-row answers, caches, and falls back offline', () async {
      final calls = <String>[];
      ExamCenterApi.getData = (path) async {
        calls.add(path);
        if (path.startsWith('Exam/GetTerms')) {
          return [{'value': 'fa818447', 'text': '2026/27/1'}];
        }
        if (path.startsWith('ExamRegistration/GetExamsList')) {
          final first = int.parse(RegExp(r'firstRow=(\d+)').firstMatch(path)!.group(1)!);
          final count = first == 0 ? 100 : 3;
          return [
            for (var i = 0; i < count; i++)
              offeredSubject('s${first + i}', 'Subject ${first + i}', [
                offeredExam(examId: 'e${first + i}', from: '2026-12-14T10:00:00', to: '2026-12-14T12:00:00'),
              ]),
          ];
        }
        if (path.startsWith('ExamRegisteredExams/GetRegisteredExamsList')) return registeredResponse;
        if (path.startsWith('ExamOverview/GetAvailableExamsCount')) {
          return {'examsCount': 31, 'isThereNowExamPeriod': true, 'upcomingExamPeriodStart': null};
        }
        return null;
      };

      final data = await ExamCenterApi.load();
      expect(data, isNotNull);
      expect(data!.termId, 'fa818447');
      expect(data.subjects, hasLength(103));
      expect(data.registered, hasLength(2));
      expect(data.overview!.examsCount, 31);
      expect(data.fromCache, isFalse);
      expect(calls.where((c) => c.startsWith('ExamRegistration/GetExamsList')), hasLength(2));
      expect(calls.any((c) => c.contains('firstRow=100')), isTrue);

      ExamCenterApi.getData = (path) async => null;
      final offline = await ExamCenterApi.load();
      expect(offline!.fromCache, isTrue);
      expect(offline.subjects, hasLength(103));
      expect(offline.registered.first.subjectName, 'Informatikai rendszerek');
    });

    test('demo account never calls Neptun', () async {
      await storage.DataCache.setIsDemoAccount(1);
      ExamCenterApi.getData = (path) async => fail('demo must not call Neptun ($path)');
      final data = await ExamCenterApi.load(now: DateTime(2026, 12, 13));
      expect(data!.subjects, isNotEmpty);
      expect(data.registered, isNotEmpty);
      expect(data.subjects.expand((s) => s.exams).any((e) => e.isFull), isTrue);
    });

    test('cache and watches are wiped on logout', () async {
      await ExamCenterApi.writeCache(ExamCenterApi.demoData(DateTime(2026, 12, 13)));
      final demo = ExamCenterApi.demoData(DateTime(2026, 12, 13));
      await ExamWatches.add(ExamWatches.newDateWatchFor('t', demo.subjects.first));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ExamCenterApi.cacheKey), isNotNull);
      expect(jsonDecode(prefs.getString(ExamWatches.prefsKey)!), hasLength(1));

      await storage.DataCache.fullCleanReset();

      expect(await ExamCenterApi.readCache(), isNull);
      expect(await ExamWatches.load(), isEmpty);
    });
  });

  testWidgets('ExamCenterPage renders demo exams', (tester) async {
    await storage.DataCache.setIsDemoAccount(1);
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: ExamCenterPage()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final hu = AppStrings.getCurrentLangCode() == 'hu';
    expect(find.text(hu ? 'Vizsgáim' : 'My exams'), findsOneWidget);
    // Registered card plus the subject card.
    expect(find.byWidgetPredicate((w) => w is WholeWords && w.text == 'Analízis I.'), findsNWidgets(2));
    expect(find.text(hu ? 'Betelt' : 'Full'), findsWidgets);
    // Demo never offers the Neptun link.
    expect(find.text(hu ? 'Megnyitás a Neptunban' : 'Open in Neptun'), findsNothing);
  });
}
