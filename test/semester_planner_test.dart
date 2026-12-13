import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/semester_planner_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/semester_planner.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:nhnk/subject_graph.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Shapes observed on Pannon, 2026-12.
const _termsJson = '''
[{"creditSum":0,"value":70635,"text":"2026/27/2","isActualTerm":false},
 {"creditSum":33,"value":70634,"text":"2026/27/1","isActualTerm":true},
 {"value":70633,"text":"2025/26/2","isActualTerm":false}]
''';

const _subjectRowJson = '''
{"id":"97e0c9b5-0000-0000-0000-000000000001","title":"Programozás II.","code":"VEMISAB256PF","credit":6.0,
 "isCompleted":false,"isRegistered":false,"isInProgress":false,"requirementType":"Folyamatos számonkérés",
 "termId":"b4a17d65-0000-0000-0000-000000000002","curriculumTemplateLineId":"d6f70000-0000-0000-0000-000000000003",
 "curriculumTemplateId":"c4cb0000-0000-0000-0000-000000000004","subjectGroup":null,"type":"Kötelező","semester":2,
 "scheduledCourseIds":[],"uiDisplayState":{"type":0,"reasons":[]}}
''';

const _courseJson = '''
{"subjectId":"97e0c9b5-0000-0000-0000-000000000001","id":"358c6199-0000-0000-0000-000000000005","type":"Labor",
 "typeIdentifier":"","code":"INVE_08","tutorName":"Éles András","title":"Programozás II.","note":null,"description":null,
 "language":"angol","waitingStudentsCount":0,"maxLimit":20,"registeredStudentsCount":0,
 "classInstanceInfos":[{"startTime":"08:00","endTime":"10:00","dayOfWeek":4,"dayOfWeekText":"Csütörtök",
   "rooms":"I.1.I104 (I.1.I104)","repetition":true}],
 "classInstanceTimeTableList":[{"substituteDate":"2027-02-11T00:00:00","fromTime":"2027-02-11T08:00:00",
   "toTime":"2027-02-11T10:00:00","dayOfWeekText":"Csütörtök"}],
 "isFull":false,"isOnline":false,"room":""}
''';

/// A course in the real `GetSubjectsCourses` shape.
Map<String, dynamic> course(
  String id,
  String type,
  List<(int day, String start, String end)> times, {
  bool isFull = false,
  int max = 20,
  int registered = 0,
}) =>
    {
      'subjectId': 'sub',
      'id': id,
      'type': type,
      'typeIdentifier': '',
      'code': id,
      'tutorName': 'Oktató',
      'title': 'x',
      'language': 'magyar',
      'waitingStudentsCount': 0,
      'maxLimit': max,
      'registeredStudentsCount': registered,
      'classInstanceInfos': [
        for (final t in times)
          {'startTime': t.$2, 'endTime': t.$3, 'dayOfWeek': t.$1, 'dayOfWeekText': '', 'rooms': 'R', 'repetition': true},
      ],
      'classInstanceTimeTableList': [],
      'isFull': isFull,
      'isOnline': false,
      'room': '',
    };

List<PlannerCourse> courses(List<Map<String, dynamic>> raw) => PlannerCourse.parseList(raw);

SolverSubject subject(String code, List<Map<String, dynamic>> raw) =>
    SolverSubject(code: code, name: code, credits: 5, courses: courses(raw));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();
    AppStrings.initialize();
    await storage.DataCache.setIsDemoAccount(0);
  });

  group('parsing', () {
    test('terms: the next term after the actual one is planned by default', () {
      final terms = PlannerTerm.parseList(jsonDecode(_termsJson));
      expect(terms, hasLength(3));
      expect(PlannerTerm.actualOf(terms)!.id, '70634');
      expect(PlannerTerm.nextAfterActual(terms)!.id, '70635');
      expect(PlannerTerm.defaultPlanningTerm(terms)!.text, '2026/27/2');

      // Next term not open yet: fall back to the actual one.
      final onlyActual = terms.where((t) => t.id != '70635').toList();
      expect(PlannerTerm.nextAfterActual(onlyActual), isNull);
      expect(PlannerTerm.defaultPlanningTerm(onlyActual)!.id, '70634');
    });

    test('SchedulableSubjects row', () {
      final rows = PlannerSubject.parseRows([jsonDecode(_subjectRowJson)]);
      expect(rows, hasLength(1));
      final s = rows.single;
      expect(s.code, 'VEMISAB256PF');
      expect(s.name, 'Programozás II.');
      expect(s.credits, 6);
      expect(s.semester, 2);
      expect(s.isElective, isFalse);
      expect(s.coursesPath, contains('subjectId=97e0c9b5-0000-0000-0000-000000000001'));
      expect(s.coursesPath, contains('termId=b4a17d65-0000-0000-0000-000000000002'));
      expect(s.coursesPath, contains('curriculumTemplateId=c4cb0000-0000-0000-0000-000000000004'));
      expect(s.coursesPath, contains('curriculumTemplateLineId=d6f70000-0000-0000-0000-000000000003'));

      final elective = PlannerSubject.fromRow({...jsonDecode(_subjectRowJson) as Map, 'semester': 0});
      expect(elective.isElective, isTrue);

      // Round trip through the cache form.
      final again = PlannerSubject.parseRows([s.toJson()]).single;
      expect(again.coursesPath, s.coursesPath);
    });

    test('GetSubjectsCourses entry: Thursday 08:00-10:00 lab', () {
      final c = PlannerCourse.parseList([jsonDecode(_courseJson)]).single;
      expect(c.code, 'INVE_08');
      expect(c.type, 'Labor');
      expect(c.tutor, 'Éles András');
      expect(c.isExamOnly, isFalse);
      expect(c.isFull, isFalse);
      expect(c.freePlaces, 20);
      expect(c.slots, hasLength(1));
      expect(c.slots.single.day, 4);
      expect(c.slots.single.start, 8 * 60);
      expect(c.slots.single.end, 10 * 60);

      final cached = PlannerCourse.fromJson(c.toJson());
      expect(cached.slotSignature, c.slotSignature);
      expect(cached.code, 'INVE_08');
    });

    test('course without classInstanceInfos uses the dated list; exam courses and full limits', () {
      final raw = jsonDecode(_courseJson) as Map<String, dynamic>;
      final dated = PlannerCourse.fromJson({...raw, 'classInstanceInfos': []});
      expect(dated.slots.single.day, DateTime.thursday);
      expect(dated.slots.single.start, 480);

      final exam = PlannerCourse.fromJson({...raw, 'type': 'Vizsgakurzus', 'classInstanceInfos': []});
      expect(exam.isExamOnly, isTrue);

      final byCount = PlannerCourse.fromJson({...raw, 'maxLimit': 20, 'registeredStudentsCount': 20});
      expect(byCount.isFull, isTrue);
      expect(PlannerCourse.fromJson({...raw, 'isFull': true}).isFull, isTrue);
    });
  });

  group('eligibility', () {
    List<PlannerSubject> rowsFor(List<GraphSubject> graph) => [
          for (final g in graph)
            PlannerSubject(id: g.code, code: g.code, name: g.name, credits: g.credits, semester: g.recommendedSemester),
        ];

    test('future term assumes current subjects pass', () {
      final graph = SubjectGraphLoader.sampleCurriculum();
      final views = {
        for (final v in PlannerEligibilityEngine.evaluate(graph: graph, rows: rowsFor(graph), assumeInProgressPassed: true))
          v.subject.code: v,
      };
      expect(views['IP-ANA1']!.eligibility, PlannerEligibility.completed);
      expect(views['IP-ANA1']!.isVisible, isFalse);
      expect(views['IP-ALGO1']!.eligibility, PlannerEligibility.inProgress);
      // IP-DB1: strong IP-OEP (completed), weak IP-ALGO1 (in progress): eligible now.
      expect(views['IP-DB1']!.eligibility, PlannerEligibility.eligible);
      // IP-ALGO2 needs IP-ALGO1, in progress now.
      expect(views['IP-ALGO2']!.eligibility, PlannerEligibility.eligibleIfPass);
      expect(views['IP-VALSZ']!.eligibility, PlannerEligibility.eligibleIfPass);
      // IP-MI needs IP-ALGO2 (not taken yet): locked, and names it.
      expect(views['IP-MI']!.eligibility, PlannerEligibility.locked);
      expect(views['IP-MI']!.missing, contains('Algoritmusok és adatszerkezetek II.'));
      // OR group listed as one alternative.
      expect(views['IP-SEC']!.missing.single, contains(' / '));
      expect(views['IP-SZAKD']!.hasExtraRules, isTrue);
    });

    test('actual term does not assume anything', () {
      final graph = SubjectGraphLoader.sampleCurriculum();
      final views = {
        for (final v in PlannerEligibilityEngine.evaluate(graph: graph, rows: rowsFor(graph), assumeInProgressPassed: false))
          v.subject.code: v,
      };
      expect(views['IP-ALGO1']!.eligibility, PlannerEligibility.eligible);
      expect(views['IP-ALGO2']!.eligibility, PlannerEligibility.locked);
      expect(views['IP-ALGO2']!.missing, ['Algoritmusok és adatszerkezetek I.']);
    });

    test('a subject unknown to the graph is eligible', () {
      final views = PlannerEligibilityEngine.evaluate(
        graph: const [],
        rows: PlannerSubject.parseRows([jsonDecode(_subjectRowJson)]),
        assumeInProgressPassed: true,
      );
      expect(views.single.eligibility, PlannerEligibility.eligible);
    });
  });

  group('solver', () {
    test('one course of each type, no overlaps, best plan first', () {
      final result = PlannerSolver.solve(SolverRequest(subjects: [
        subject('A', [
          course('A_E', 'Elmélet', [(1, '08:00', '10:00')]),
          course('A_GY1', 'Gyakorlat', [(1, '10:00', '12:00')]),
          course('A_GY2', 'Gyakorlat', [(3, '10:00', '12:00')]),
          course('A_V', 'Vizsgakurzus', []),
        ]),
        subject('B', [
          course('B_E', 'Elmélet', [(1, '12:00', '14:00')]),
          course('B_L1', 'Labor', [(1, '09:00', '11:00')]), // clashes with A_E
          course('B_L2', 'Labor', [(2, '08:00', '10:00')]),
          course('B_L3', 'Labor', [(1, '14:00', '16:00')]),
        ]),
      ]));
      expect(result.unfit, isEmpty);
      expect(result.truncated, isFalse);
      expect(result.plans, isNotEmpty);

      for (final plan in result.plans) {
        // Exam course never used; every type present once.
        final codes = plan.choices.map((c) => c.course.code).toSet();
        expect(codes.contains('A_V'), isFalse);
        expect(codes.contains('B_L1'), isFalse);
        expect(plan.choices, hasLength(4));
        final slots = plan.slots.map((e) => e.slot).toList();
        for (var i = 0; i < slots.length; i++) {
          for (var j = i + 1; j < slots.length; j++) {
            expect(slots[i].overlaps(slots[j]), isFalse);
          }
        }
      }
      // Monday only, back to back 08-16: one day, no gap.
      final best = result.plans.first;
      expect(best.score.days, 1);
      expect(best.score.gapMinutes, 0);
      expect(best.choices.map((c) => c.course.code), containsAll(['A_GY1', 'B_L3']));
      // Ranked.
      for (var i = 1; i < result.plans.length; i++) {
        expect(result.plans[i - 1].score.compareTo(result.plans[i].score), lessThanOrEqualTo(0));
      }
    });

    test('touching classes do not clash; overlapping ones do', () {
      const a = ClassSlot(day: 1, start: 480, end: 600);
      expect(a.overlaps(const ClassSlot(day: 1, start: 600, end: 720)), isFalse);
      expect(a.overlaps(const ClassSlot(day: 1, start: 590, end: 720)), isTrue);
      expect(a.overlaps(const ClassSlot(day: 2, start: 480, end: 600)), isFalse);
    });

    test('ranking: fewer days, then fewer gap hours, then earlier end', () {
      final days = PlanScore.of(const [ClassSlot(day: 1, start: 480, end: 600), ClassSlot(day: 1, start: 900, end: 960)]);
      final twoDays = PlanScore.of(const [ClassSlot(day: 1, start: 480, end: 600), ClassSlot(day: 2, start: 480, end: 600)]);
      expect(days.compareTo(twoDays), lessThan(0));
      expect(days.gapMinutes, 300);
      final noGapLate = PlanScore.of(const [ClassSlot(day: 1, start: 600, end: 720), ClassSlot(day: 1, start: 720, end: 840)]);
      final noGapEarly = PlanScore.of(const [ClassSlot(day: 1, start: 480, end: 600), ClassSlot(day: 1, start: 600, end: 720)]);
      expect(noGapLate.compareTo(days), lessThan(0));
      expect(noGapEarly.compareTo(noGapLate), lessThan(0));
    });

    test('full courses are skipped unless allowed; pins and exclusions', () {
      final subjects = [
        subject('A', [
          course('A1', 'Gyakorlat', [(1, '08:00', '10:00')], isFull: true),
          course('A2', 'Gyakorlat', [(2, '08:00', '10:00')], max: 10, registered: 10),
          course('A3', 'Gyakorlat', [(3, '08:00', '10:00')]),
          course('A4', 'Gyakorlat', [(4, '08:00', '10:00')]),
        ]),
      ];
      final plain = PlannerSolver.solve(SolverRequest(subjects: subjects));
      expect(plain.plans.map((p) => p.choices.single.course.code).toSet(), {'A3', 'A4'});

      final withFull = PlannerSolver.solve(SolverRequest(subjects: subjects, allowFull: true));
      expect(withFull.plans, hasLength(4));

      final pinned = PlannerSolver.solve(SolverRequest(subjects: subjects, pinned: {'A4'}));
      expect(pinned.plans.single.choices.single.course.code, 'A4');

      // A pinned full course is the user's explicit choice.
      final pinnedFull = PlannerSolver.solve(SolverRequest(subjects: subjects, pinned: {'A1'}));
      expect(pinnedFull.plans.single.choices.single.course.code, 'A1');

      final excluded = PlannerSolver.solve(SolverRequest(subjects: subjects, excluded: {'A3'}));
      expect(excluded.plans.single.choices.single.course.code, 'A4');

      final none = PlannerSolver.solve(SolverRequest(subjects: subjects, excluded: {'A3', 'A4'}));
      expect(none.plans, isEmpty);
      expect(none.unfit.single.reason, UnfitReason.allFull);
      expect(none.unfit.single.courseType, 'Gyakorlat');

      final allOut = PlannerSolver.solve(SolverRequest(subjects: subjects, excluded: {'A1', 'A2', 'A3', 'A4'}));
      expect(allOut.unfit.single.reason, UnfitReason.allExcluded);
    });

    test('reports subjects that cannot fit and why', () {
      final result = PlannerSolver.solve(SolverRequest(subjects: [
        subject('EMPTY', []),
        subject('SELF', [
          course('S_E', 'Elmélet', [(1, '08:00', '10:00')]),
          course('S_GY', 'Gyakorlat', [(1, '09:00', '11:00')]),
        ]),
        subject('X', [course('X_E', 'Elmélet', [(2, '08:00', '10:00')])]),
        subject('Y', [course('Y_E', 'Elmélet', [(2, '09:00', '11:00')])]),
      ]));
      final reasons = {for (final u in result.unfit) u.code: u};
      expect(reasons['EMPTY']!.reason, UnfitReason.noCourses);
      expect(reasons['SELF']!.reason, UnfitReason.internalClash);
      expect(reasons['X']!.reason, UnfitReason.clashesWith);
      expect(reasons['X']!.clashesWith, ['Y']);
      expect(reasons['Y']!.clashesWith, ['X']);
      expect(result.plans, isEmpty);
      expect(result.noCombination, isFalse);
    });

    test('three subjects fitting pairwise but never together', () {
      // Two slots on Monday; three subjects each needing one of them.
      final result = PlannerSolver.solve(SolverRequest(subjects: [
        for (final code in ['P', 'Q', 'R'])
          subject(code, [
            course('${code}1', 'Elmélet', [(1, '08:00', '10:00')]),
            course('${code}2', 'Elmélet', [(1, '10:00', '12:00')]),
          ]),
      ]));
      expect(result.plans, isEmpty);
      expect(result.noCombination, isTrue);
      expect(result.unfit, isEmpty);
    });

    test('one course per subject when not every type is required', () {
      final result = PlannerSolver.solve(SolverRequest(requireAllTypes: false, subjects: [
        subject('A', [
          course('A_E', 'Elmélet', [(1, '08:00', '10:00')]),
          course('A_GY', 'Gyakorlat', [(2, '08:00', '10:00')]),
        ]),
      ]));
      expect(result.plans, hasLength(2));
      expect(result.plans.every((p) => p.choices.length == 1), isTrue);
    });

    test('same-time courses are folded into alternatives; exam-only subject keeps its exam course', () {
      final result = PlannerSolver.solve(SolverRequest(subjects: [
        subject('A', [
          course('A_GY1', 'Gyakorlat', [(1, '08:00', '10:00')], registered: 15),
          course('A_GY2', 'Gyakorlat', [(1, '08:00', '10:00')], registered: 2),
        ]),
        subject('THESIS', [course('T_V', 'Vizsgakurzus', [])]),
      ]));
      expect(result.plans, hasLength(1));
      final a = result.plans.single.choices.firstWhere((c) => c.subjectCode == 'A');
      expect(a.course.code, 'A_GY2'); // more free places first
      expect(a.alternatives.single.code, 'A_GY1');
      final t = result.plans.single.choices.firstWhere((c) => c.subjectCode == 'THESIS');
      expect(t.course.code, 'T_V');
    });

    test('caps the search and keeps at most maxPlans', () {
      // 8 subjects x 6 non-clashing options = 1.6M combinations.
      final subjects = [
        for (var s = 0; s < 8; s++)
          subject('S$s', [
            for (var o = 0; o < 6; o++)
              course('S${s}_$o', 'Elmélet', [(1 + o % 5, '${(8 + s).toString().padLeft(2, '0')}:00', '${(8 + s).toString().padLeft(2, '0')}:45')]),
          ]),
      ];
      final result = PlannerSolver.solve(SolverRequest(subjects: subjects, maxNodes: 5000));
      expect(result.truncated, isTrue);
      expect(result.plans, isNotEmpty);
      expect(result.plans.length, lessThanOrEqualTo(20));
      expect(result.unfit, isEmpty);
    });

    test('export lists subject codes with the chosen course codes', () {
      final result = PlannerSolver.solve(SolverRequest(subjects: [
        SolverSubject(
          code: 'VEMISAB256PF',
          name: 'Programozás II.',
          credits: 6,
          courses: PlannerCourse.parseList([
            jsonDecode(_courseJson),
            course('E01', 'Elmélet', [(1, '08:00', '10:00')]),
          ]),
        ),
      ]));
      final text = PlannerExport.text(result.plans.first, termText: '2026/27/2', hu: true, credits: {'VEMISAB256PF': 6});
      expect(text, contains('2026/27/2'));
      expect(text, contains('VEMISAB256PF Programozás II. (6 kr):'));
      expect(text, contains('INVE_08 (Labor)'));
      expect(text, contains('E01 (Elmélet)'));
      expect(text, contains('Összesen: 6 kredit'));
    });
  });

  group('repository', () {
    test('fetchCurriculumSubjects takes the planned term id', () async {
      final requested = <String>[];
      Future<dynamic> fake(String path) async {
        requested.add(path);
        if (path.startsWith('SubjectApplication/SchedulableSubjects')) return [jsonDecode(_subjectRowJson)];
        return null;
      }

      final rows = await SubjectGraphRepository.fetchCurriculumSubjects(
        fake,
        curriculumTemplateId: '932151769',
        termId: '70635',
      );
      expect(rows, hasLength(1));
      expect(requested.any((p) => p.startsWith('SubjectApplication/Terms')), isFalse);
      expect(requested.single, contains('request.termId=70635'));
      expect(requested.single, contains('request.curriculumTemplateId=932151769'));
    });

    test('subjects, courses and selection are cached per term', () async {
      final requested = <String>[];
      Future<dynamic> fake(String path) async {
        requested.add(path);
        if (path == 'Advancement/GetStudentCurriculumTemplates') {
          return [
            {'curriculumTemplateId': 932151769, 'curriculumTemplateName': 'Mérnökinformatikus BSc'},
          ];
        }
        if (path.startsWith('SubjectApplication/SchedulableSubjects')) return [jsonDecode(_subjectRowJson)];
        if (path.startsWith('SubjectApplication/GetSubjectsCourses')) return [jsonDecode(_courseJson)];
        if (path == 'SubjectApplication/SystemParameters') {
          return {'isAllCourseTypeRequired': false, 'isCourseRegistrationForSubjectRequired': true};
        }
        return null;
      }

      final subjects = await SemesterPlannerRepository.loadSubjects('70635', fetcher: fake);
      expect(subjects.fromCache, isFalse);
      expect(subjects.data.single.code, 'VEMISAB256PF');
      expect(requested.any((p) => p.contains('request.curriculumTemplateId=932151769')), isTrue);

      // Offline: served from the cache.
      Future<dynamic> offline(String path) async => null;
      final again = await SemesterPlannerRepository.loadSubjects('70635', force: true, fetcher: offline);
      expect(again.fromCache, isTrue);
      expect(again.data.single.code, 'VEMISAB256PF');

      final c1 = await SemesterPlannerRepository.loadCourses('70635', subjects.data, fetcher: fake, delay: Duration.zero);
      expect(c1['VEMISAB256PF']!.single.code, 'INVE_08');
      final courseCalls = requested.where((p) => p.startsWith('SubjectApplication/GetSubjectsCourses')).length;
      expect(courseCalls, 1);
      final c2 = await SemesterPlannerRepository.loadCourses('70635', subjects.data, fetcher: fake, delay: Duration.zero);
      expect(c2['VEMISAB256PF']!.single.slots.single.day, 4);
      expect(requested.where((p) => p.startsWith('SubjectApplication/GetSubjectsCourses')).length, courseCalls);
      expect(await SemesterPlannerRepository.loadCachedCourses('70634'), isEmpty);

      expect(await SemesterPlannerRepository.loadAllTypesRequired(fetcher: fake), isFalse);
      expect(await SemesterPlannerRepository.loadAllTypesRequired(fetcher: offline), isFalse);

      await SemesterPlannerRepository.saveSelection(
        '70635',
        const PlannerSelection(subjects: {'VEMISAB256PF'}, pinned: {'358c'}, allowFull: true),
      );
      final sel = await SemesterPlannerRepository.loadSelection('70635');
      expect(sel.subjects, {'VEMISAB256PF'});
      expect(sel.pinned, {'358c'});
      expect(sel.allowFull, isTrue);
      expect((await SemesterPlannerRepository.loadSelection('70634')).subjects, isEmpty);
    });

    test('demo data plans without network', () async {
      await storage.DataCache.setIsDemoAccount(1);
      final terms = (await SemesterPlannerRepository.loadTerms()).data;
      expect(PlannerTerm.defaultPlanningTerm(terms)!.text, '2026/27/2');
      final rows = (await SemesterPlannerRepository.loadSubjects('demo-next')).data;
      final courses = await SemesterPlannerRepository.loadCourses('demo-next', rows);
      final pick = ['IP-DB1', 'IP-OPR', 'IP-ALGO2', 'IP-VALSZ', 'IP-SZAKD'];
      final result = PlannerSolver.solve(SolverRequest(subjects: [
        for (final code in pick) SolverSubject(code: code, name: code, courses: courses[code] ?? const []),
      ]));
      expect(result.plans, isNotEmpty);
      expect(result.plans.first.choices.any((c) => c.course.code == 'V01'), isTrue);
      await storage.DataCache.setIsDemoAccount(0);
    });
  });

  testWidgets('planner page lists demo subjects and counts credits', (tester) async {
    await storage.DataCache.setIsDemoAccount(1);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: SemesterPlannerPage(graphSubjects: SubjectGraphLoader.sampleCurriculum(), isDemo: true),
    ));
    await tester.pumpAndSettle();

    expect(find.text('2026/27/2'), findsOneWidget);
    // Completed and in-progress subjects are hidden; next-term candidates are listed.
    expect(find.text('Analízis I.'), findsNothing);
    expect(find.text('Adatbázisok I.'), findsOneWidget);

    await tester.tap(find.text('Adatbázisok I.'));
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'^5 (kredit|credits)$')), findsOneWidget);
    final sel = await tester.runAsync(() => SemesterPlannerRepository.loadSelection('demo-next'));
    expect(sel!.subjects, contains('IP-DB1'));

    await tester.tap(find.text('Operációs rendszerek'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.calendar_view_week_rounded).last);
    await tester.pump();
    // The solver runs off the UI thread.
    for (var i = 0; i < 50 && find.byIcon(Icons.copy_rounded).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
    // Two lectures, each once in the week grid and once in the list.
    expect(find.text('E01 · Elmélet'), findsNWidgets(4));
    expect(tester.takeException(), isNull);
    await storage.DataCache.setIsDemoAccount(0);
  });
}
