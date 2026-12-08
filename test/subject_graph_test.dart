import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/subject_graph_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:nhnk/subject_graph.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
      if (path == 'SubjectApplication/Curriculum') {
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
}
