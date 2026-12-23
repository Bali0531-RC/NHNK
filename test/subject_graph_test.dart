import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/subject_graph_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:nhnk/subject_graph.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('subject names containing "és" or "párhuzamos" are not torn apart', () {
    const known = {
      'algoritmusokésadatszerkezetek': 'ALG',
      'párhuzamosprogramozás': 'PAR',
      'analízis': 'AN',
    };
    final result = PrerequisiteParser.parse(
      'Algoritmusok és adatszerkezetek és Analízis, Párhuzamos programozás',
      codeByNormalizedKey: known,
    );
    expect(result.edges.map((e) => e.prerequisiteCode), ['ALG', 'AN', 'PAR']);
    expect(result.edges.every((e) => e.strength == PrerequisiteStrength.strong), isTrue);
    expect(result.hasUnparsedRules, isFalse);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();
    AppStrings.initialize();
  });

  test('PrerequisiteParser handles strong, weak, AND, OR, and unparsed fallback rules', () {
    final lookup = <String, String>{
      PrerequisiteParser.normalize('IP-ANA1'): 'IP-ANA1',
      PrerequisiteParser.normalize('Analízis I.'): 'IP-ANA1',
      PrerequisiteParser.normalize('IP-PROG'): 'IP-PROG',
      PrerequisiteParser.normalize('Programozás'): 'IP-PROG',
      PrerequisiteParser.normalize('IP-DMAT1'): 'IP-DMAT1',
      PrerequisiteParser.normalize('Diszkrét matematika I.'): 'IP-DMAT1',
    };

    final none = PrerequisiteParser.parse('Nincs előkövetelmény', codeByNormalizedKey: lookup);
    expect(none.edges, isEmpty);
    expect(none.hasUnparsedRules, isFalse);

    final parsed = PrerequisiteParser.parse(
      'Analízis I. (gyenge), Programozás VAGY Diszkrét matematika I., min. 90 kredit',
      codeByNormalizedKey: lookup,
    );

    expect(parsed.hasUnparsedRules, isTrue);
    expect(parsed.edges, hasLength(3));
    expect(parsed.edges[0].prerequisiteCode, 'IP-ANA1');
    expect(parsed.edges[0].strength, PrerequisiteStrength.weak);
    expect(parsed.edges[0].orGroup, 0);

    expect(parsed.edges[1].prerequisiteCode, 'IP-PROG');
    expect(parsed.edges[1].strength, PrerequisiteStrength.strong);
    expect(parsed.edges[1].orGroup, greaterThan(0));
    expect(parsed.edges[2].prerequisiteCode, 'IP-DMAT1');
    expect(parsed.edges[2].orGroup, parsed.edges[1].orGroup);
  });

  test('SubjectGraphEngine resolves strong/weak/OR prerequisites and What-if simulation', () {
    final engine = SubjectGraphEngine(SubjectGraphLoader.sampleCurriculum());

    final baseline = engine.computeStatuses();
    // IP-ANA1 is completed, IP-ANA2 is enrolled -> IP-VALSZ (strong IP-ANA2) is locked.
    expect(baseline['IP-ANA1'], SubjectStatus.completed);
    expect(baseline['IP-ANA2'], SubjectStatus.enrolled);
    expect(baseline['IP-VALSZ'], SubjectStatus.locked);

    // IP-DB1 requires IP-OEP (strong, completed) + IP-ALGO1 (weak, enrolled) -> available!
    expect(baseline['IP-DB1'], SubjectStatus.available);

    // IP-ALGO2 requires IP-ALGO1 (strong, enrolled) -> locked until IP-ALGO1 is completed.
    expect(baseline['IP-ALGO2'], SubjectStatus.locked);

    // IP-SEC has OR group (IP-HALO OR IP-OPR); neither completed -> locked.
    expect(baseline['IP-SEC'], SubjectStatus.locked);

    // What-if: simulate passing IP-ALGO1 and IP-OPR -> unlocks IP-ALGO2, IP-HALO, and IP-SEC (via OR!).
    final sim = {'IP-ALGO1', 'IP-OPR'};
    final simulatedStatuses = engine.computeStatuses(simulatedPassed: sim);
    expect(simulatedStatuses['IP-ALGO2'], SubjectStatus.available);
    expect(simulatedStatuses['IP-HALO'], SubjectStatus.available);
    expect(simulatedStatuses['IP-SEC'], SubjectStatus.available);

    final unlocked = engine.newlyUnlockedBySimulation(sim);
    expect(unlocked, containsAll(['IP-ALGO2', 'IP-HALO', 'IP-SEC']));
  });

  test('SubjectGraphEngine computes transitive upstream prerequisites and downstream impact', () {
    final engine = SubjectGraphEngine(SubjectGraphLoader.sampleCurriculum());

    // Downstream of IP-ALGO1 includes IP-ALGO2, IP-DB1, IP-SZOFT, IP-SZAKD, IP-MI, IP-ML.
    final downstream = engine.downstreamDependents('IP-ALGO1');
    expect(downstream, containsAll(['IP-ALGO2', 'IP-DB1', 'IP-SZOFT', 'IP-MI', 'IP-ML']));
    expect(downstream.contains('IP-ALGO1'), isFalse);

    // Upstream of IP-ML includes IP-MI, IP-ALGO2, IP-ALGO1, IP-PROG, IP-DMAT1, IP-VALSZ, IP-ANA2, IP-ANA1.
    final upstream = engine.upstreamPrerequisites('IP-ML');
    expect(upstream, containsAll(['IP-MI', 'IP-ALGO2', 'IP-ALGO1', 'IP-PROG', 'IP-VALSZ', 'IP-ANA2', 'IP-ANA1']));
  });

  testWidgets('SubjectGraphPage renders semester columns and supports What-if bottom sheet toggle', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SubjectGraphPage(initialSubjects: SubjectGraphLoader.sampleCurriculum()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Analízis I.'), findsOneWidget);
    expect(find.text('Analízis II.'), findsOneWidget);

    // Tap currently enrolled subject IP-ANA2 to open its bottom sheet and simulate passing it.
    await tester.tap(find.text('Analízis II.'));
    await tester.pumpAndSettle();

    expect(find.byType(SwitchListTile), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    // Dismiss bottom sheet and verify the What-if simulation banner is active.
    Navigator.of(tester.element(find.byType(SwitchListTile))).pop();
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.auto_awesome_rounded), findsWidgets);
  });

  test('SubjectGraphRepository fetches Neptun curriculum, batches GetSubjectDetails, and caches locally', () async {
    await storage.DataCache.setIsDemoAccount(0);
    await SubjectGraphRepository.clearCache();

    final requestedPaths = <String>[];
    Future<dynamic> mockFetcher(String path) async {
      requestedPaths.add(path);
      if (path == 'Advancement/GetStudentCurriculumTemplates') {
        return [
          {'curriculumTemplateId': 1, 'curriculumTemplateName': 'Programtervező informatikus BSc'},
        ];
      }
      if (path == 'SubjectApplication/Terms') {
        return [
          {'value': 70634, 'text': '2026/27/1', 'isActualTerm': true},
        ];
      }
      if (path.startsWith('SubjectApplication/SchedulableSubjects')) {
        return {
          'gridData': [
            {
              'subjectId': 'sub-1',
              'subjectCode': 'IP-PROG',
              'subjectName': 'Programozás',
              'credit': 6,
              'recommendedTerm': 1,
            },
            {
              'subjectId': 'sub-2',
              'subjectCode': 'IP-ALGO1',
              'subjectName': 'Algoritmusok I.',
              'credit': 5,
              'recommendedTerm': 2,
            },
            {
              'subjectId': 'sub-3',
              'subjectCode': 'IP-ALGO2',
              'subjectName': 'Algoritmusok II.',
              'credit': 5,
              'recommendedTerm': 3,
              'preRequirement': 'IP-ALGO1 (erős)',
            },
          ],
        };
      }
      if (path == 'TakenSubjects/Terms') {
        return [
          {'value': 'term-1', 'text': '2025/26/1'},
          {'value': 'term-2', 'text': '2025/26/2'},
        ];
      }
      if (path.startsWith('TakenSubjects?request.termId=term-1')) {
        return [
          {
            'subjectId': 'sub-1',
            'subjectCode': 'IP-PROG',
            'subjectName': 'Programozás',
            'credit': 6,
            'isCompleted': true,
            'grade': 5,
          },
        ];
      }
      if (path.startsWith('TakenSubjects?request.termId=term-2')) {
        return [
          {
            'subjectId': 'sub-2',
            'subjectCode': 'IP-ALGO1',
            'subjectName': 'Algoritmusok I.',
            'credit': 5,
            'isCompleted': false,
            'grade': 0,
          },
        ];
      }
      if (path.startsWith('SubjectCourse/GetSubjectDetails?subjectId=sub-2')) {
        return {
          'requirementType': 'Vizsga',
          'preRequirement': 'IP-PROG (gyenge)',
        };
      }
      return null;
    }

    final progressEvents = <SubjectGraphSyncProgress>[];
    final first = await SubjectGraphRepository.loadOrSync(
      force: true,
      fetcher: mockFetcher,
      throttleDelay: Duration.zero,
      onProgress: progressEvents.add,
    );

    expect(first.fromCache, isFalse);
    expect(first.curriculumName, 'Programtervező informatikus BSc');
    expect(first.subjects, hasLength(3));
    expect(progressEvents.any((p) => p.stage == 'details' && p.completed > 0), isTrue);

    final engine = SubjectGraphEngine(first.subjects);
    final statuses = engine.computeStatuses();
    expect(statuses['IP-PROG'], SubjectStatus.completed);
    expect(engine.byCode('IP-PROG')?.grade, 5);
    expect(statuses['IP-ALGO1'], SubjectStatus.enrolled);
    expect(engine.byCode('IP-ALGO1')?.prerequisites.single.strength, PrerequisiteStrength.weak);
    expect(statuses['IP-ALGO2'], SubjectStatus.locked);

    // Second call with force: false must load instantaneously from cache without hitting API.
    final callCountBefore = requestedPaths.length;
    final cached = await SubjectGraphRepository.loadOrSync(
      force: false,
      fetcher: mockFetcher,
    );
    expect(cached.fromCache, isTrue);
    expect(cached.subjects, hasLength(3));
    expect(requestedPaths.length, callCountBefore);
  });

  test('TakenSubjects rows read credits from subjectCredit', () {
    // Shape observed from Pannon's TakenSubjects endpoint (2026-12).
    final subjects = SubjectGraphRepository.parseTakenSubjectsResponse(
      [
        {
          'subjectId': 'bc8be6b1',
          'subjectName': 'Információs technológia',
          'subjectCode': 'VEMIVIB113IN',
          'subjectCredit': 3,
          'requirementType': 'Folyamatos számonkérés',
          'termId': 't1',
        },
      ],
      termId: 't1',
      termOrder: 1,
      isLatestTerm: true,
    );
    expect(subjects.single.credits, 3);
  });

  test('curriculum lines come from SchedulableSubjects with term and curriculum ids', () async {
    // Response shapes observed on Pannon (2026-12).
    final requested = <String>[];
    Future<dynamic> fake(String path) async {
      requested.add(path);
      if (path == 'SubjectApplication/Terms') {
        return [
          {'value': 70635, 'text': '2026/27/2', 'isActualTerm': false},
          {'value': 70634, 'text': '2026/27/1', 'isActualTerm': true},
        ];
      }
      if (path.startsWith('SubjectApplication/SchedulableSubjects')) {
        return [
          {'id': 'a', 'title': 'Mobil programozás', 'code': 'VEMIAIB256MO', 'credit': 6, 'semester': 4,
           'isCompleted': false, 'isInProgress': false, 'termId': 'g'},
          {'id': 'b', 'title': 'IoT biztonság', 'code': 'VEMIINB253T', 'credit': 3, 'semester': 0,
           'isCompleted': false, 'termId': 'g'},
          {'id': 'c', 'title': 'Információs technológia', 'code': 'VEMIVIB113IN', 'credit': 3, 'semester': 1,
           'isCompleted': false, 'isInProgress': true, 'termId': 'g'},
        ];
      }
      return null;
    }

    final rows = await SubjectGraphRepository.fetchCurriculumSubjects(fake, curriculumTemplateId: '932151769');
    expect(requested.last, contains('request.termId=70634'));
    expect(requested.last, contains('request.subjectType=1'));
    expect(requested.last, contains('request.curriculumTemplateId=932151769'));

    final subjects = {for (final s in SubjectGraphRepository.parseCurriculumResponse(rows)) s.code: s};
    expect(subjects['VEMIAIB256MO']!.credits, 6);
    expect(subjects['VEMIAIB256MO']!.recommendedSemester, 4);
    expect(subjects['VEMIINB253T']!.recommendedSemester, GraphSubject.electiveSemester);
    expect(subjects['VEMIVIB113IN']!.baseStatus, SubjectStatus.enrolled);

    final columns = SubjectGraphEngine(subjects.values.toList()).columnsBySemester();
    expect(columns.keys.toList(), [1, 4, GraphSubject.electiveSemester]);
  });

  test('a sync without the curriculum keeps future subjects and takes the new grades', () async {
    SharedPreferences.setMockInitialValues({});
    await storage.DataCache.setIsDemoAccount(0);
    await SubjectGraphRepository.clearCache();
    GraphSubject subject(String code, SubjectStatus status) => GraphSubject(
        code: code, name: code, credits: 5, recommendedSemester: 1, baseStatus: status);
    await SubjectGraphRepository.saveCache([
      subject('NOW', SubjectStatus.enrolled),
      subject('DROPPED', SubjectStatus.enrolled),
      subject('LATER', SubjectStatus.locked),
    ]);

    final result = await SubjectGraphRepository.loadOrSync(
      force: true,
      throttleDelay: Duration.zero,
      fetcher: (path) async {
        if (path == 'TakenSubjects/Terms') return [{'value': 'term-1', 'text': '2026/27/1'}];
        if (path.startsWith('TakenSubjects?')) {
          return [{'subjectCode': 'NOW', 'subjectName': 'NOW', 'subjectCredit': 5, 'grade': 5}];
        }
        return null;
      },
    );

    final status = {for (final s in result.subjects) s.code: s.baseStatus};
    expect(status, {
      'NOW': SubjectStatus.completed,
      'DROPPED': SubjectStatus.available,
      'LATER': SubjectStatus.locked,
    });
  });

  for (final (name, newestTerm) in [
    ('the newest term request fails', null),
    ('next term is already listed', <dynamic>[]),
  ]) {
    test('a subject stays in progress when $name', () async {
      SharedPreferences.setMockInitialValues({});
      await storage.DataCache.setIsDemoAccount(0);
      await SubjectGraphRepository.clearCache();
      await SubjectGraphRepository.saveCache([
        GraphSubject(
            code: 'NOW', name: 'NOW', credits: 5, recommendedSemester: 1, baseStatus: SubjectStatus.enrolled),
      ]);

      final result = await SubjectGraphRepository.loadOrSync(
        force: true,
        throttleDelay: Duration.zero,
        fetcher: (path) async {
          if (path == 'TakenSubjects/Terms') {
            return [
              {'value': 'term-1', 'text': '2026/27/1'},
              {'value': 'term-2', 'text': '2026/27/2'},
            ];
          }
          // This term's row carries no result yet; an older one is there either way.
          if (path.startsWith('TakenSubjects?request.termId=term-1')) {
            return [{'subjectCode': 'NOW', 'subjectName': 'NOW', 'subjectCredit': 5}];
          }
          if (path.startsWith('TakenSubjects?')) return newestTerm;
          return null;
        },
      );

      expect(result.subjects.single.baseStatus, SubjectStatus.enrolled);
    });
  }

  test('a subject finished this term is completed from the cached markbook', () async {
    // completed, credit, id, name, grade, failState, subjectId, termId, requirementType, code
    SharedPreferences.setMockInitialValues({
      'CachedMarkbookLength': 1,
      'CachedMarkbook_0': 'true\n6\nidx\nA programozás alapjai\n4\n0\nsub-1\nt1\nVizsga\nVEMISAB146AP',
    });
    await storage.DataCache.setIsDemoAccount(0);
    await SubjectGraphRepository.clearCache();

    Future<dynamic> fetcher(String path) async {
      if (path == 'TakenSubjects/Terms') {
        return [
          {'value': 't1', 'text': '2026/27/1'},
        ];
      }
      if (path.startsWith('TakenSubjects?')) {
        return [
          {'subjectId': 'sub-1', 'subjectName': 'A programozás alapjai', 'subjectCode': 'VEMISAB146AP',
           'subjectCredit': 6, 'requirementType': 'Vizsga', 'termId': 't1'},
        ];
      }
      return null;
    }

    final result = await SubjectGraphRepository.loadOrSync(
      force: true,
      fetcher: fetcher,
      throttleDelay: Duration.zero,
    );
    final subject = result.subjects.singleWhere((s) => s.code == 'VEMISAB146AP');
    expect(subject.baseStatus, SubjectStatus.completed);
    expect(subject.grade, 4);
    expect(subject.credits, 6);
  });

  group('Neptun requirement expressions (Pannon, 2026-12)', () {
    String conv(String e) => NeptunRequirementExpression.toPrerequisiteText(e);

    test('plain AND chain', () {
      expect(conv('TárgyTeljesítve_Képzésen("VEMIMAB346MA") ÉS TárgyTeljesítve_Képzésen("VEMIMAB344LI")'),
          'VEMIMAB346MA, VEMIMAB344LI');
    });

    test('NEM exclusions of equivalent subjects are dropped', () {
      expect(
          conv('(NEM (TárgyTeljesítve_Képzésen("VEMISAB254C") VAGY TárgyTeljesítve_Képzésen("VEMISAF256P"))) '
              'ÉS TárgyTeljesítve_Képzésen("VEMISAB146AP") ÉS TárgyTeljesítve_Képzésen("VEMISAB156PI")'),
          'VEMISAB146AP, VEMISAB156PI');
      expect(conv('NEM (TárgyTeljesítve_Képzésen("VEMISAB152A") VAGY TárgyTeljesítve_Képzésen("VEMISAP152A"))'), '');
    });

    test('OR alternatives inside AND, also without _Képzésen', () {
      expect(
          conv('NEM (TárgyTeljesítve_Képzésen("VEMISA3242M")) ÉS (TárgyTeljesítve_Képzésen("VEMISAB244DF") '
              'VAGY TárgyTeljesítve("VEMISAB243A"))'),
          'VEMISAB244DF VAGY VEMISAB243A');
      expect(
          conv('(TárgyTeljesítve_Képzésen("VEMIVIB153WB") VAGY TárgyTeljesítve_Képzésen("VEMIVIB256GB")) ÉS '
              '(TárgyTeljesítve_Képzésen("VEMISAB256PF") VAGY TárgyTeljesítve_Képzésen("VEMIMAB133CF"))'),
          'VEMIVIB153WB VAGY VEMIVIB256GB, VEMISAB256PF VAGY VEMIMAB133CF');
    });

    test('other conditions stay visible as an unparsed rule', () {
      expect(
          conv('TárgyTeljesítve_Képzésen("VEPETO3122A") VAGY TargycsoportFelvettTargyakSzama_Kepzesen("TCSTESTNEV", True) >= 3'),
          'VEPETO3122A VAGY egyéb feltétel');
    });

    test('type 1 wins over the registration rule, type 2 grade limits are ignored', () {
      final payload = [
        {'requirementType': 2, 'requirementSubType': 2, 'metaExpression': 'BeirtJegyekSzama_T("2026/27/1") < 6'},
        {'requirementType': 1, 'requirementSubType': 0, 'metaExpression': 'TárgyTeljesítve_Képzésen("VEMIMAB144IN")'},
        {'requirementType': 0, 'requirementSubType': 0,
         'metaExpression': ' NEM (TárgyTeljesítve_Képzésen("VEMISAB243E")) ÉS TárgyTeljesítve_Képzésen("VEMIMAB144IN")'},
      ];
      expect(NeptunRequirementExpression.prerequisiteTextFrom(payload), 'VEMIMAB144IN');
      expect(NeptunRequirementExpression.prerequisiteTextFrom(payload.sublist(0, 1)), '');
      expect(NeptunRequirementExpression.prerequisiteTextFrom([payload[2]]), 'VEMIMAB144IN');
    });

    test('converted text becomes graph edges', () {
      final subjects = [
        const GraphSubject(code: 'VEMISAB244DF', name: 'Adatstruktúrák és algoritmusok I.', credits: 4, recommendedSemester: 2),
        const GraphSubject(code: 'VEMISAB243A', name: 'Régi tárgy', credits: 4, recommendedSemester: 2),
        const GraphSubject(code: 'VEMIMAB144IN', name: 'Logika', credits: 4, recommendedSemester: 1),
      ];
      final parsed = PrerequisiteParser.parse(
        conv('TárgyTeljesítve_Képzésen("VEMIMAB144IN") ÉS (TárgyTeljesítve_Képzésen("VEMISAB244DF") VAGY TárgyTeljesítve("VEMISAB243A"))'),
        codeByNormalizedKey: PrerequisiteParser.buildLookupMap(subjects),
      );
      expect(parsed.hasUnparsedRules, isFalse);
      expect(parsed.edges.where((e) => e.orGroup == 0).map((e) => e.prerequisiteCode), ['VEMIMAB144IN']);
      final orCodes = parsed.edges.where((e) => e.orGroup > 0).map((e) => e.prerequisiteCode).toSet();
      expect(orCodes, {'VEMISAB244DF', 'VEMISAB243A'});
    });
  });

  test('free-text prerequisites split on the Hungarian ÉS', () {
    final subjects = [
      const GraphSubject(code: 'IP-ALGO1', name: 'Algoritmusok I.', credits: 5, recommendedSemester: 2),
      const GraphSubject(code: 'IP-PROG', name: 'Programozás', credits: 6, recommendedSemester: 1),
    ];
    final parsed = PrerequisiteParser.parse('IP-ALGO1 ÉS IP-PROG',
        codeByNormalizedKey: PrerequisiteParser.buildLookupMap(subjects));
    expect(parsed.edges.map((e) => e.prerequisiteCode).toSet(), {'IP-ALGO1', 'IP-PROG'});
    expect(parsed.edges.every((e) => e.orGroup == 0), isTrue);
  });

  testWidgets('electives sit in rows under the semester columns, ordered by their prerequisites', (tester) async {
    const subjects = [
      GraphSubject(code: 'S1', name: 'Első félév', credits: 4, recommendedSemester: 1),
      GraphSubject(code: 'S2', name: 'Második félév', credits: 4, recommendedSemester: 2),
      GraphSubject(code: 'S3', name: 'Harmadik félév', credits: 4, recommendedSemester: 3),
      // Builds on another elective: must come after it.
      GraphSubject(code: 'E3', name: 'Haladó választható', credits: 3, recommendedSemester: GraphSubject.electiveSemester,
          prerequisites: [PrerequisiteEdge(prerequisiteCode: 'E2')]),
      GraphSubject(code: 'E2', name: 'Harmadikra épülő', credits: 3, recommendedSemester: GraphSubject.electiveSemester,
          prerequisites: [PrerequisiteEdge(prerequisiteCode: 'S3')]),
      GraphSubject(code: 'E1', name: 'Elsőre épülő', credits: 3, recommendedSemester: GraphSubject.electiveSemester,
          prerequisites: [PrerequisiteEdge(prerequisiteCode: 'S1')]),
    ];
    await tester.pumpWidget(const MaterialApp(home: SubjectGraphPage(initialSubjects: subjects)));
    await tester.pumpAndSettle();

    final s1 = tester.getTopLeft(find.text('Első félév'));
    final s3 = tester.getTopLeft(find.text('Harmadik félév'));
    final e1 = tester.getTopLeft(find.text('Elsőre épülő'));
    final e2 = tester.getTopLeft(find.text('Harmadikra épülő'));
    final e3 = tester.getTopLeft(find.text('Haladó választható'));

    // Below the columns, not a column to their right.
    for (final e in [e1, e2, e3]) {
      expect(e.dy, greaterThan(s1.dy));
      expect(e.dx, lessThan(s3.dx + 1));
    }
    // Under semester 1's prerequisite first, then semester 3's, then the one building on it.
    expect(e1.dx, lessThan(e2.dx));
    expect(e2.dx, lessThan(e3.dx));
    expect(find.text('Választható').evaluate().length + find.text('Electives').evaluate().length, 1);
  });
}
