import 'package:nhnk/subject_graph.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../language.dart';
import '../storage.dart' as storage;
import 'api_coms.dart';

/// Represents one academic program / training returned by Neptun (`MyTrainings`
/// or `Calendar/GetStudentTrainings`).
class StudentTraining {
  final String id;
  final String name;
  final String code;
  final String level;
  final String faculty;
  final String enrolmentYear;
  final bool isActual;

  const StudentTraining({
    required this.id,
    required this.name,
    this.code = '',
    this.level = '',
    this.faculty = '',
    this.enrolmentYear = '',
    this.isActual = false,
  });

  /// Stable key across sessions because Neptun regenerates `studentTrainingId`
  /// on every login.
  String get stableKey =>
      '${code.trim().toUpperCase()}|${name.trim().toLowerCase()}';

  String get subtitle => [code, level, faculty, enrolmentYear]
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .join(' · ');

  StudentTraining copyWith({bool? isActual}) => StudentTraining(
        id: id,
        name: name,
        code: code,
        level: level,
        faculty: faculty,
        enrolmentYear: enrolmentYear,
        isActual: isActual ?? this.isActual,
      );

  static String _pick(Map<String, dynamic> map, List<String> keys) {
    for (final k in keys) {
      final v = map[k];
      if (v != null) {
        final s = v.toString().trim();
        if (s.isNotEmpty) return s;
      }
    }
    return '';
  }

  static List<StudentTraining> parseList(dynamic decoded) {
    dynamic rawList = decoded;
    if (decoded is Map) {
      rawList = decoded['data'];
    }
    if (rawList is! List) return const [];

    final out = <StudentTraining>[];
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final map = Map<String, dynamic>.from(entry);
      final id = _pick(map, const ['studentTrainingId', 'id']);
      if (id.isEmpty) continue;

      final name = _pick(map, const ['trainingName', 'name', 'title']);
      final code = _pick(map, const ['code', 'trainingCode']);
      final level = _pick(map, const ['trainingLevel', 'level']);
      final faculty = _pick(map, const ['faculty', 'facultyName']);
      final enrolmentYear = _pick(map, const ['enrolmentYear', 'admissionYear']);
      final isActual = map['actualStudentTraining'] == true ||
          map['isActual'] == true ||
          map['isSelected'] == true;

      out.add(StudentTraining(
        id: id,
        name: name.isNotEmpty ? name : (code.isNotEmpty ? code : id),
        code: code,
        level: level,
        faculty: faculty,
        enrolmentYear: enrolmentYear,
        isActual: isActual,
      ));
    }
    return out;
  }
}

/// Manages fetching and switching between multiple parallel university programs
/// (`MyTrainings`) on the active modern Neptun session.
class TrainingSwitcher {
  static const String preferredTrainingKeyPref = 'PreferredTrainingKey';

  static List<StudentTraining>? _cachedTrainings;
  static int _cachedGeneration = -1;
  static bool? _cachedDemoSecond;

  static void invalidateCache() {
    _cachedTrainings = null;
    _cachedGeneration = -1;
    _cachedDemoSecond = null;
  }

  static List<StudentTraining> _demoTrainings() {
    final isHu = AppStrings.getCurrentLangCode() == 'hu';
    return [
      StudentTraining(
        id: 'demo-bsc',
        name: isHu
            ? 'Programtervező informatikus BSc'
            : 'Computer Science BSc',
        code: 'BSc-PTI',
        level: isHu ? 'Nappali' : 'Full-time',
        faculty: 'IK',
        enrolmentYear: '2024/25/1',
        isActual: true,
      ),
      StudentTraining(
        id: 'demo-msc',
        name: isHu
            ? 'Mérnökinformatikus MSc'
            : 'Computer Engineering MSc',
        code: 'MSc-MI',
        level: isHu ? 'Levelező (hétvégi)' : 'Part-time (Weekend)',
        faculty: 'VIK',
        enrolmentYear: '2026/27/1',
        isActual: false,
      ),
    ];
  }

  static StudentTraining? resolveActive(
    List<StudentTraining> trainings, {
    String? preferredKey,
  }) {
    if (trainings.isEmpty) return null;
    if (preferredKey != null && preferredKey.isNotEmpty) {
      for (final t in trainings) {
        if (t.stableKey == preferredKey) return t;
      }
      final sepIdx = preferredKey.indexOf('|');
      final codePrefix =
          (sepIdx > 0 ? preferredKey.substring(0, sepIdx) : '').trim().toUpperCase();
      if (codePrefix.isNotEmpty) {
        for (final t in trainings) {
          if (t.code.trim().toUpperCase() == codePrefix) return t;
        }
      }
    }
    for (final t in trainings) {
      if (t.isActual) return t;
    }
    return trainings.first;
  }

  static Future<bool> isDemoSecondTraining() async {
    if (!(storage.DataCache.getIsDemoAccount() ?? false)) return false;
    if (_cachedDemoSecond != null) return _cachedDemoSecond!;
    final preferredKey = await getPreferredTrainingKey();
    final active = resolveActive(_demoTrainings(), preferredKey: preferredKey);
    _cachedDemoSecond = active?.id == 'demo-msc';
    return _cachedDemoSecond!;
  }

  static Future<String?> getPreferredTrainingKey() =>
      storage.getString(preferredTrainingKeyPref);

  static Future<List<StudentTraining>> fetchTrainings({
    bool forceRefresh = false,
    Future<dynamic> Function(String path)? getDataOverride,
  }) async {
    final gen = CalendarRequest.sessionGeneration;
    if (!forceRefresh &&
        _cachedTrainings != null &&
        _cachedGeneration == gen) {
      return _cachedTrainings!;
    }

    final preferredKey = await getPreferredTrainingKey();
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      final base = _demoTrainings();
      final active = resolveActive(base, preferredKey: preferredKey);
      _cachedDemoSecond = active?.id == 'demo-msc';
      final marked = [
        for (final t in base) t.copyWith(isActual: active?.id == t.id),
      ];
      _cachedTrainings = marked;
      _cachedGeneration = gen;
      return marked;
    }

    if (!storage.DataCache.getIsModernApi()) return const [];

    final fetcher = getDataOverride ?? NeptunModernClient.getData;
    var trainings = StudentTraining.parseList(await fetcher('MyTrainings'));
    if (trainings.isEmpty) {
      trainings = StudentTraining.parseList(
        await fetcher('Calendar/GetStudentTrainings'),
      );
    }

    // `MyTrainings` does not always flag which entry is active; fall back to
    // `Calendar/GetStudentTrainings` only when there are multiple programs and
    // no entry is flagged yet.
    if (trainings.length > 1 && !trainings.any((t) => t.isActual)) {
      final calList = StudentTraining.parseList(
        await fetcher('Calendar/GetStudentTrainings'),
      );
      String? actualId;
      for (final c in calList) {
        if (c.isActual) {
          actualId = c.id;
          break;
        }
      }
      if (actualId != null) {
        trainings = [
          for (final t in trainings) t.copyWith(isActual: t.id == actualId),
        ];
      }
    }

    if (preferredKey != null && preferredKey.isNotEmpty) {
      final match = resolveActive(trainings, preferredKey: preferredKey);
      if (match != null && trainings.any((t) => t.stableKey == preferredKey)) {
        trainings = [
          for (final t in trainings) t.copyWith(isActual: t.id == match.id),
        ];
      }
    }

    _cachedTrainings = trainings;
    _cachedGeneration = CalendarRequest.sessionGeneration;
    return trainings;
  }

  static Future<bool> switchTo(
    StudentTraining training, {
    Future<bool> Function(String path)? postEmptyOverride,
  }) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      await storage.saveString(preferredTrainingKeyPref, training.stableKey);
      await clearTrainingCaches();
      invalidateCache();
      _cachedDemoSecond = training.id == 'demo-msc';
      return true;
    }

    if (!storage.DataCache.getIsModernApi()) return false;

    final poster = postEmptyOverride ?? NeptunModernClient.postEmpty;
    final ok = await poster('MyTrainings/${Uri.encodeComponent(training.id)}');
    if (!ok) return false;

    await storage.saveString(preferredTrainingKeyPref, training.stableKey);
    CalendarRequest.setActiveTrainingId(training.id);
    await clearTrainingCaches();
    invalidateCache();
    return true;
  }

  /// Re-applies the student's previously chosen program after a fresh login /
  /// session renewal so background sync and UI stay on the selected program.
  static Future<void> restorePreferredTrainingIfNeeded() async {
    try {
      if (!storage.DataCache.getIsModernApi()) return;
      if (storage.DataCache.getIsDemoAccount() ?? false) return;

      final preferredKey = await getPreferredTrainingKey();
      if (preferredKey == null || preferredKey.isEmpty) return;

      final trainings = await fetchTrainings(forceRefresh: true);
      if (trainings.isEmpty) return;

      final match = resolveActive(trainings, preferredKey: preferredKey);
      if (match == null || match.stableKey != preferredKey) return;

      final ok = await NeptunModernClient.postEmpty(
        'MyTrainings/${Uri.encodeComponent(match.id)}',
      );
      if (ok) {
        CalendarRequest.setActiveTrainingId(match.id);
        invalidateCache();
      }
    } catch (_) {}
  }

  /// Clears program-specific cached academic views while keeping login
  /// credentials, preferences, themes, manual exams, and hidden classes intact.
  static Future<void> clearTrainingCaches() async {
    CalendarRequest.invalidateUpcomingCache();
    SubjectGraphRepository.trainingChanged();

    await storage.DataCache.setHasCachedCalendar(0);
    await storage.DataCache.setHasCachedMarkbook(0);
    await storage.DataCache.setHasCachedPayments(0);
    await storage.DataCache.setHasCachedPeriods(0);

    final prefs = await SharedPreferences.getInstance();
    const keysToRemove = <String>[
      'CalendarCacheTime',
      'HomeWidgetCumulativeCredits',
      'MarkbookCacheTime',
      'PaymentsCacheTime',
      'PeriodsCacheTime',
      'UpcomingCacheTime',
      'UpcomingChecked',
      'UpcomingCacheEntries',
      'ExamCenterCache_v1',
      // Fees and scholarships on the money timeline.
      'CachedScholarshipsJson',
      'CachedItemsToPayJson',
      'TimelineSourcesCacheTime',
      'OfferedGrades_cache',
      'HasCachedCalendar',
      'HasCachedMarkbook',
      'HasCachedPayments',
      'HasCachedPeriods',
      // Read without looking at the flags, so the rows have to go with them.
      'CachedMarkbookLength',
      'CachedPaymentsLength',
      'CachedPeriodsLength',
      'TermHistoryIds',
      'TermHistoryNames',
      // Subject graph: curriculum and prerequisites belong to the training.
      'SubjectGraphCache_v1',
      'SubjectGraphCacheTime_v1',
      'SubjectGraphCurriculumName_v1',
    ];
    for (final k in keysToRemove) {
      await prefs.remove(k);
    }
    for (final k in prefs.getKeys().toList()) {
      // The planner's terms, subjects and courses belong to the training too.
      // Documents, requests and questionnaires too; the profile is the person's.
      if (k.startsWith('TermCache_') ||
          k.startsWith('SemesterPlanner_') ||
          (k.startsWith('ExtrasCache_') && k != 'ExtrasCache_profile')) {
        await prefs.remove(k);
      }
    }
  }
}
