import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;
import 'storage.dart' as storage;
import 'subject_graph.dart';

// Next-semester planner: data model, eligibility, timetable solver and the
// read-only Neptun repository behind lib/Pages/semester_planner_page.dart.
//
// Endpoint shapes observed on Pannon (2026-12), paths after /api/:
//   SubjectApplication/Terms, SubjectApplication/SchedulableSubjects,
//   SubjectApplication/GetSubjectsCourses, SubjectApplication/SystemParameters.

String _str(dynamic v) => v == null ? '' : v.toString().trim();

int _int(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num && v.isFinite) return v.round();
  if (v is String) {
    final d = double.tryParse(v.replaceAll(',', '.'));
    if (d != null && d.isFinite) return d.round();
  }
  return fallback;
}

bool _bool(dynamic v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = _str(v).toLowerCase();
  return s == 'true' || s == '1';
}

/// One `SubjectApplication/Terms` entry.
class PlannerTerm {
  /// The numeric `value` (e.g. "70635"); what the other endpoints take as `termId`.
  final String id;

  /// "2026/27/2".
  final String text;
  final bool isActual;

  const PlannerTerm({required this.id, required this.text, this.isActual = false});

  int? get sortKey => api.NeptunTermOrder.sortKey(text);

  Map<String, dynamic> toJson() => {'value': id, 'text': text, 'isActualTerm': isActual};

  factory PlannerTerm.fromJson(Map<dynamic, dynamic> json) => PlannerTerm(
        id: _str(json['value'] ?? json['id']),
        text: _str(json['text'] ?? json['name']),
        isActual: _bool(json['isActualTerm']),
      );

  static List<PlannerTerm> parseList(dynamic payload) {
    if (payload is! List) return const [];
    return payload
        .whereType<Map>()
        .map(PlannerTerm.fromJson)
        .where((t) => t.id.isNotEmpty)
        .toList();
  }

  static PlannerTerm? actualOf(List<PlannerTerm> terms) {
    for (final t in terms) {
      if (t.isActual) return t;
    }
    return null;
  }

  /// The term right after the actual one ("2026/27/1" -> "2026/27/2"), compared
  /// by the "YYYY/YY/N" text; null when Neptun has not opened it yet.
  static PlannerTerm? nextAfterActual(List<PlannerTerm> terms) {
    final actual = actualOf(terms);
    final actualKey = actual?.sortKey;
    if (actualKey == null) return null;
    PlannerTerm? best;
    for (final t in terms) {
      final k = t.sortKey;
      if (k == null || k <= actualKey) continue;
      if (best == null || k < best.sortKey!) best = t;
    }
    return best;
  }

  /// The term to plan by default: the next one, else the actual one, else the first.
  static PlannerTerm? defaultPlanningTerm(List<PlannerTerm> terms) {
    if (terms.isEmpty) return null;
    return nextAfterActual(terms) ?? actualOf(terms) ?? terms.first;
  }
}

/// One `SubjectApplication/SchedulableSubjects` row (a curriculum line of a term).
class PlannerSubject {
  /// The subject GUID (`id`), as `GetSubjectsCourses?subjectId=` wants it.
  final String id;
  final String code;
  final String name;
  final int credits;

  /// Recommended semester; [GraphSubject.electiveSemester] (0) for electives.
  final int semester;

  /// "Kötelező", "Kötelezően választható", ...
  final String type;
  final String requirementType;
  final bool isCompleted;
  final bool isRegistered;
  final bool isInProgress;

  /// GUIDs of the row, needed by `GetSubjectsCourses`.
  final String termGuid;
  final String curriculumTemplateGuid;
  final String curriculumTemplateLineId;

  const PlannerSubject({
    required this.id,
    required this.code,
    required this.name,
    required this.credits,
    required this.semester,
    this.type = '',
    this.requirementType = '',
    this.isCompleted = false,
    this.isRegistered = false,
    this.isInProgress = false,
    this.termGuid = '',
    this.curriculumTemplateGuid = '',
    this.curriculumTemplateLineId = '',
  });

  bool get isElective => semester == GraphSubject.electiveSemester;

  factory PlannerSubject.fromRow(Map<dynamic, dynamic> row) {
    final sem = _int(row['semester'] ?? row['recommendedSemester'], GraphSubject.electiveSemester);
    return PlannerSubject(
      id: _str(row['id'] ?? row['subjectId']),
      code: _str(row['code'] ?? row['subjectCode']),
      name: _str(row['title'] ?? row['name'] ?? row['subjectName']),
      credits: _int(row['credit'] ?? row['credits']),
      semester: sem < 0 ? GraphSubject.electiveSemester : sem,
      type: _str(row['type']),
      requirementType: _str(row['requirementType']),
      isCompleted: _bool(row['isCompleted']),
      isRegistered: _bool(row['isRegistered']),
      isInProgress: _bool(row['isInProgress']),
      termGuid: _str(row['termId']),
      curriculumTemplateGuid: _str(row['curriculumTemplateId']),
      curriculumTemplateLineId: _str(row['curriculumTemplateLineId']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'title': name,
        'credit': credits,
        'semester': semester,
        'type': type,
        'requirementType': requirementType,
        'isCompleted': isCompleted,
        'isRegistered': isRegistered,
        'isInProgress': isInProgress,
        'termId': termGuid,
        'curriculumTemplateId': curriculumTemplateGuid,
        'curriculumTemplateLineId': curriculumTemplateLineId,
      };

  /// Rows without a code are skipped; a code listed twice keeps its first row.
  static List<PlannerSubject> parseRows(dynamic payload) {
    final rows = SubjectGraphRepository.extractSubjectMaps(payload);
    final seen = <String>{};
    final out = <PlannerSubject>[];
    for (final row in rows) {
      final s = PlannerSubject.fromRow(row);
      if (s.code.isEmpty || !seen.add(s.code)) continue;
      out.add(s);
    }
    return out;
  }

  String get coursesPath => 'SubjectApplication/GetSubjectsCourses?subjectId=$id'
      '&termId=$termGuid&curriculumTemplateId=$curriculumTemplateGuid'
      '&curriculumTemplateLineId=$curriculumTemplateLineId';
}

/// A weekly class time of a course. Minutes are counted from midnight.
class ClassSlot {
  /// 1 = Monday ... 7 = Sunday.
  final int day;
  final int start;
  final int end;
  final String room;

  const ClassSlot({required this.day, required this.start, required this.end, this.room = ''});

  bool overlaps(ClassSlot other) => day == other.day && start < other.end && other.start < end;

  static int? parseTime(String raw) {
    final m = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(raw);
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    if (h > 24 || min > 59) return null;
    return h * 60 + min;
  }

  static String formatTime(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  static const Map<String, int> _dayNames = {
    'hétfő': 1, 'kedd': 2, 'szerda': 3, 'csütörtök': 4, 'péntek': 5, 'szombat': 6, 'vasárnap': 7,
    'monday': 1, 'tuesday': 2, 'wednesday': 3, 'thursday': 4, 'friday': 5, 'saturday': 6, 'sunday': 7,
  };

  static int? dayFromText(String text) => _dayNames[text.trim().toLowerCase()];

  String get signature => '$day@$start-$end';

  Map<String, dynamic> toJson() => {'day': day, 'start': start, 'end': end, 'room': room};

  factory ClassSlot.fromJson(Map<dynamic, dynamic> json) => ClassSlot(
        day: _int(json['day']),
        start: _int(json['start']),
        end: _int(json['end']),
        room: _str(json['room']),
      );
}

/// One `SubjectApplication/GetSubjectsCourses` entry.
class PlannerCourse {
  final String id;
  final String subjectId;

  /// "E01", "INVE_08", ...: what the student looks for in Neptun.
  final String code;

  /// "Elmélet", "Gyakorlat", "Labor", "Vizsgakurzus", ...
  final String type;
  final String tutor;
  final String language;
  final int maxLimit;
  final int registered;
  final int waiting;
  final bool isFullFlag;
  final bool isOnline;
  final List<ClassSlot> slots;

  const PlannerCourse({
    required this.id,
    required this.code,
    required this.type,
    this.subjectId = '',
    this.tutor = '',
    this.language = '',
    this.maxLimit = 0,
    this.registered = 0,
    this.waiting = 0,
    this.isFullFlag = false,
    this.isOnline = false,
    this.slots = const [],
  });

  PlannerCourse withId(String newId) => PlannerCourse(
        id: newId,
        code: code,
        type: type,
        subjectId: subjectId,
        tutor: tutor,
        language: language,
        maxLimit: maxLimit,
        registered: registered,
        waiting: waiting,
        isFullFlag: isFullFlag,
        isOnline: isOnline,
        slots: slots,
      );

  /// Pins and exclusions are stored by id, and Neptun's change with every sign-in.
  static List<PlannerCourse> keyedByCode(String subjectCode, List<PlannerCourse> courses) => [
        for (final c in courses) c.code.isEmpty ? c : c.withId('$subjectCode/${c.code}'),
      ];

  /// An exam-only course has no classes and never goes into a timetable.
  bool get isExamOnly {
    final t = type.toLowerCase();
    return t.contains('vizsga') || t.contains('exam');
  }

  bool get isFull => isFullFlag || (maxLimit > 0 && registered >= maxLimit);

  /// Free places, or null when the course has no limit.
  int? get freePlaces => maxLimit > 0 ? (maxLimit - registered).clamp(0, maxLimit) : null;

  /// Grouping key of [type]; courses of one subject with the same key are alternatives.
  String get typeKey => type.trim().toLowerCase();

  String get slotSignature {
    final sigs = slots.map((s) => s.signature).toList()..sort();
    return sigs.join('|');
  }

  factory PlannerCourse.fromJson(Map<dynamic, dynamic> json) {
    final slots = <ClassSlot>[];
    final seen = <String>{};
    void add(ClassSlot s) {
      if (s.day < 1 || s.day > 7 || s.end <= s.start) return;
      if (seen.add(s.signature)) slots.add(s);
    }

    final infos = json['classInstanceInfos'];
    if (infos is List) {
      for (final info in infos.whereType<Map>()) {
        final start = ClassSlot.parseTime(_str(info['startTime']));
        final end = ClassSlot.parseTime(_str(info['endTime']));
        if (start == null || end == null) continue;
        var day = _int(info['dayOfWeek'], 0);
        if (day < 1 || day > 7) day = ClassSlot.dayFromText(_str(info['dayOfWeekText'])) ?? 0;
        add(ClassSlot(day: day, start: start, end: end, room: _str(info['rooms'])));
      }
    }
    // Only the dated list: derive the weekly pattern from it.
    final dated = json['classInstanceTimeTableList'];
    if (slots.isEmpty && dated is List) {
      for (final d in dated.whereType<Map>()) {
        final from = DateTime.tryParse(_str(d['fromTime']));
        final to = DateTime.tryParse(_str(d['toTime']));
        if (from == null || to == null) continue;
        add(ClassSlot(
          day: from.weekday,
          start: from.hour * 60 + from.minute,
          end: to.hour * 60 + to.minute,
          room: _str(json['room']),
        ));
      }
    }
    if (json['slots'] is List) {
      for (final s in (json['slots'] as List).whereType<Map>()) {
        add(ClassSlot.fromJson(s));
      }
    }
    slots.sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : a.start.compareTo(b.start));

    return PlannerCourse(
      id: _str(json['id']),
      subjectId: _str(json['subjectId']),
      code: _str(json['code']),
      type: _str(json['type']),
      tutor: _str(json['tutorName'] ?? json['tutor']),
      language: _str(json['language']),
      maxLimit: _int(json['maxLimit']),
      registered: _int(json['registeredStudentsCount'] ?? json['registered']),
      waiting: _int(json['waitingStudentsCount'] ?? json['waiting']),
      isFullFlag: _bool(json['isFull']),
      isOnline: _bool(json['isOnline']),
      slots: slots,
    );
  }

  /// Compact cache form; [PlannerCourse.fromJson] reads it back.
  Map<String, dynamic> toJson() => {
        'id': id,
        'subjectId': subjectId,
        'code': code,
        'type': type,
        'tutor': tutor,
        'language': language,
        'maxLimit': maxLimit,
        'registered': registered,
        'waiting': waiting,
        'isFull': isFullFlag,
        'isOnline': isOnline,
        'slots': slots.map((s) => s.toJson()).toList(),
      };

  static List<PlannerCourse> parseList(dynamic payload) {
    List<dynamic> list = const [];
    if (payload is List) {
      list = payload;
    } else if (payload is Map) {
      for (final k in const ['data', 'items', 'courses', 'rows']) {
        if (payload[k] is List) {
          list = payload[k] as List;
          break;
        }
      }
    }
    return list
        .whereType<Map>()
        .map(PlannerCourse.fromJson)
        .where((c) => c.id.isNotEmpty || c.code.isNotEmpty)
        .toList();
  }
}

// ---------------------------------------------------------------------------
// Eligibility
// ---------------------------------------------------------------------------

enum PlannerEligibility {
  /// Every prerequisite is met already.
  eligible,

  /// Met once the subjects in progress now are passed.
  eligibleIfPass,

  /// Prerequisites missing even then.
  locked,

  /// In progress in the actual term (hidden when planning the next one).
  inProgress,

  /// Done: hidden.
  completed,
}

class PlannerSubjectView {
  final PlannerSubject subject;
  final PlannerEligibility eligibility;

  /// Names of the prerequisites that are still missing (for [PlannerEligibility.locked]).
  final List<String> missing;

  /// The Subject Graph could not read every rule of this subject.
  final bool hasExtraRules;

  const PlannerSubjectView({
    required this.subject,
    required this.eligibility,
    this.missing = const [],
    this.hasExtraRules = false,
  });

  bool get isVisible =>
      eligibility != PlannerEligibility.completed && eligibility != PlannerEligibility.inProgress;
}

class PlannerEligibilityEngine {
  /// Rates each row against the Subject Graph. With [assumeInProgressPassed]
  /// (planning a future term) subjects in progress now count as passed, and
  /// those subjects themselves are reported as [PlannerEligibility.inProgress].
  static List<PlannerSubjectView> evaluate({
    required List<GraphSubject> graph,
    required List<PlannerSubject> rows,
    required bool assumeInProgressPassed,
  }) {
    final engine = SubjectGraphEngine(graph);
    final now = engine.computeStatuses();
    final inProgress = <String>{
      for (final e in now.entries)
        if (e.value == SubjectStatus.enrolled) e.key,
      if (assumeInProgressPassed)
        for (final r in rows)
          if (r.isInProgress) r.code,
    };
    final whatIf = assumeInProgressPassed
        ? engine.computeStatuses(simulatedPassed: inProgress)
        : now;

    final out = <PlannerSubjectView>[];
    for (final row in rows) {
      final g = engine.byCode(row.code);
      final extra = g?.hasUnparsedRules ?? false;
      PlannerSubjectView view(PlannerEligibility e, [List<String> missing = const []]) =>
          PlannerSubjectView(subject: row, eligibility: e, missing: missing, hasExtraRules: extra);

      if (row.isCompleted || now[row.code] == SubjectStatus.completed) {
        out.add(view(PlannerEligibility.completed));
        continue;
      }
      if (assumeInProgressPassed && inProgress.contains(row.code)) {
        out.add(view(PlannerEligibility.inProgress));
        continue;
      }
      if (g == null) {
        // Not in the graph: nothing known about prerequisites.
        out.add(view(PlannerEligibility.eligible));
        continue;
      }
      final status = now[row.code];
      if (status == SubjectStatus.available || status == SubjectStatus.enrolled) {
        out.add(view(PlannerEligibility.eligible));
        continue;
      }
      if (assumeInProgressPassed && whatIf[row.code] == SubjectStatus.available) {
        out.add(view(PlannerEligibility.eligibleIfPass));
        continue;
      }
      out.add(view(PlannerEligibility.locked, _missing(engine, g, whatIf)));
    }
    return out;
  }

  static List<String> _missing(
    SubjectGraphEngine engine,
    GraphSubject subject,
    Map<String, SubjectStatus> statuses,
  ) {
    bool met(PrerequisiteEdge e) {
      final s = statuses[e.prerequisiteCode];
      if (e.strength == PrerequisiteStrength.strong) return s == SubjectStatus.completed;
      return s == SubjectStatus.completed || s == SubjectStatus.enrolled;
    }

    String name(String code) => engine.byCode(code)?.name ?? code;
    final out = <String>[];
    final orGroups = <int, List<PrerequisiteEdge>>{};
    for (final e in subject.prerequisites) {
      if (engine.byCode(e.prerequisiteCode) == null) continue;
      if (e.orGroup == 0) {
        if (!met(e)) out.add(name(e.prerequisiteCode));
      } else {
        orGroups.putIfAbsent(e.orGroup, () => []).add(e);
      }
    }
    for (final group in orGroups.values) {
      if (group.any(met)) continue;
      out.add(group.map((e) => name(e.prerequisiteCode)).join(' / '));
    }
    return out;
  }
}

// ---------------------------------------------------------------------------
// Solver
// ---------------------------------------------------------------------------

class SolverSubject {
  final String code;
  final String name;
  final int credits;
  final List<PlannerCourse> courses;

  const SolverSubject({
    required this.code,
    required this.name,
    this.credits = 0,
    required this.courses,
  });
}

class SolverRequest {
  final List<SolverSubject> subjects;

  /// `SystemParameters.isAllCourseTypeRequired`: one course of every course type.
  final bool requireAllTypes;
  final bool allowFull;

  /// Course ids the user fixed; within its type only a pinned course is used.
  final Set<String> pinned;
  final Set<String> excluded;
  final int maxPlans;
  final int maxNodes;
  final int timeLimitMs;

  const SolverRequest({
    required this.subjects,
    this.requireAllTypes = true,
    this.allowFull = false,
    this.pinned = const {},
    this.excluded = const {},
    this.maxPlans = 20,
    this.maxNodes = 200000,
    this.timeLimitMs = 1500,
  });
}

enum UnfitReason {
  /// Neptun lists no courses for the subject in this term.
  noCourses,

  /// Every course of [UnfitSubject.courseType] is full.
  allFull,

  /// The user excluded every course of [UnfitSubject.courseType].
  allExcluded,

  /// Its own course types always clash with each other.
  internalClash,

  /// Clashes with every combination of [UnfitSubject.clashesWith].
  clashesWith,
}

class UnfitSubject {
  final String code;
  final String name;
  final UnfitReason reason;
  final String courseType;
  final List<String> clashesWith;

  const UnfitSubject({
    required this.code,
    required this.name,
    required this.reason,
    this.courseType = '',
    this.clashesWith = const [],
  });
}

class PlanChoice {
  final String subjectCode;
  final String subjectName;
  final PlannerCourse course;

  /// Other courses of the same type at exactly the same times.
  final List<PlannerCourse> alternatives;

  const PlanChoice({
    required this.subjectCode,
    required this.subjectName,
    required this.course,
    this.alternatives = const [],
  });
}

class PlanScore implements Comparable<PlanScore> {
  final int days;
  final int gapMinutes;

  /// Latest end of any day.
  final int latestEnd;

  /// Sum of the daily end times: tie-break for "ends early".
  final int endSum;

  const PlanScore({
    required this.days,
    required this.gapMinutes,
    required this.latestEnd,
    required this.endSum,
  });

  static PlanScore of(Iterable<ClassSlot> slots) {
    final byDay = <int, List<ClassSlot>>{};
    for (final s in slots) {
      byDay.putIfAbsent(s.day, () => []).add(s);
    }
    var gaps = 0;
    var latest = 0;
    var endSum = 0;
    for (final list in byDay.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
      var curEnd = list.first.end;
      for (final s in list.skip(1)) {
        if (s.start > curEnd) gaps += s.start - curEnd;
        if (s.end > curEnd) curEnd = s.end;
      }
      if (curEnd > latest) latest = curEnd;
      endSum += curEnd;
    }
    return PlanScore(days: byDay.length, gapMinutes: gaps, latestEnd: latest, endSum: endSum);
  }

  @override
  int compareTo(PlanScore o) {
    if (days != o.days) return days.compareTo(o.days);
    if (gapMinutes != o.gapMinutes) return gapMinutes.compareTo(o.gapMinutes);
    if (latestEnd != o.latestEnd) return latestEnd.compareTo(o.latestEnd);
    return endSum.compareTo(o.endSum);
  }
}

class PlannerPlan {
  final List<PlanChoice> choices;
  final PlanScore score;

  const PlannerPlan({required this.choices, required this.score});

  Iterable<({PlanChoice choice, ClassSlot slot})> get slots sync* {
    for (final c in choices) {
      for (final s in c.course.slots) {
        yield (choice: c, slot: s);
      }
    }
  }
}

class SolverResult {
  final List<PlannerPlan> plans;
  final List<UnfitSubject> unfit;

  /// The search hit its node or time cap: the plans are the best found so far.
  final bool truncated;

  /// Subjects that fit one by one and pairwise, but never all together.
  final bool noCombination;

  const SolverResult({
    required this.plans,
    this.unfit = const [],
    this.truncated = false,
    this.noCombination = false,
  });
}

class _Option {
  final List<PlannerCourse> courses; // same slots; best first
  List<ClassSlot> get slots => courses.first.slots;
  _Option(this.courses);
}

class _Group {
  final int subjectIndex;
  final List<_Option> options;
  _Group(this.subjectIndex, this.options);
}

class _SearchStats {
  int nodes = 0;
  bool truncated = false;
  final Stopwatch watch = Stopwatch()..start();
}

/// Backtracking timetable builder: one course of each required course type of
/// every subject, no two class times overlapping on the same day.
class PlannerSolver {
  /// Top-level entry, usable with `compute`.
  static SolverResult solve(SolverRequest req) {
    final unfit = <UnfitSubject>[];
    final groupsBySubject = <int, List<_Group>>{};

    for (var i = 0; i < req.subjects.length; i++) {
      final s = req.subjects[i];
      final prepared = _prepare(i, s, req);
      if (prepared.unfit != null) {
        unfit.add(prepared.unfit!);
        continue;
      }
      // A subject whose own types always clash can never be placed.
      if (!_exists(prepared.groups, _SearchStats(), req)) {
        unfit.add(UnfitSubject(code: s.code, name: s.name, reason: UnfitReason.internalClash));
        continue;
      }
      groupsBySubject[i] = prepared.groups;
    }

    final all = [for (final g in groupsBySubject.values) ...g];
    final stats = _SearchStats();
    final plans = all.isEmpty ? const <({List<int> picks, PlanScore score})>[] : _search(all, req, stats);

    var noCombination = false;
    if (plans.isEmpty && !stats.truncated && groupsBySubject.length > 1) {
      final keys = groupsBySubject.keys.toList();
      final clashes = <int, List<String>>{};
      for (var a = 0; a < keys.length; a++) {
        for (var b = a + 1; b < keys.length; b++) {
          final pair = [...groupsBySubject[keys[a]]!, ...groupsBySubject[keys[b]]!];
          if (!_exists(pair, _SearchStats(), req)) {
            clashes.putIfAbsent(keys[a], () => []).add(req.subjects[keys[b]].name);
            clashes.putIfAbsent(keys[b], () => []).add(req.subjects[keys[a]].name);
          }
        }
      }
      for (final e in clashes.entries) {
        final s = req.subjects[e.key];
        unfit.add(UnfitSubject(
          code: s.code,
          name: s.name,
          reason: UnfitReason.clashesWith,
          clashesWith: e.value,
        ));
      }
      noCombination = clashes.isEmpty;
    }

    final built = [
      for (final p in plans)
        PlannerPlan(
          score: p.score,
          choices: [
            for (var g = 0; g < all.length; g++)
              PlanChoice(
                subjectCode: req.subjects[all[g].subjectIndex].code,
                subjectName: req.subjects[all[g].subjectIndex].name,
                course: all[g].options[p.picks[g]].courses.first,
                alternatives: all[g].options[p.picks[g]].courses.skip(1).toList(),
              ),
          ]..sort((a, b) {
              final bySubject = req.subjects.indexWhere((s) => s.code == a.subjectCode)
                  .compareTo(req.subjects.indexWhere((s) => s.code == b.subjectCode));
              return bySubject != 0 ? bySubject : a.course.type.compareTo(b.course.type);
            }),
        ),
    ];

    return SolverResult(
      plans: built,
      unfit: unfit,
      truncated: stats.truncated,
      noCombination: noCombination,
    );
  }

  static ({List<_Group> groups, UnfitSubject? unfit}) _prepare(int index, SolverSubject s, SolverRequest req) {
    UnfitSubject fail(UnfitReason r, [String type = '']) =>
        UnfitSubject(code: s.code, name: s.name, reason: r, courseType: type);

    if (s.courses.isEmpty) return (groups: const [], unfit: fail(UnfitReason.noCourses));

    final classCourses = s.courses.where((c) => !c.isExamOnly).toList();
    final Map<String, List<PlannerCourse>> byType = {};
    if (classCourses.isEmpty) {
      // Exam-only subject: a single course to register, no classes.
      byType[s.courses.first.typeKey] = s.courses;
    } else if (req.requireAllTypes) {
      for (final c in classCourses) {
        byType.putIfAbsent(c.typeKey, () => []).add(c);
      }
    } else {
      byType['*'] = classCourses;
    }

    final groups = <_Group>[];
    for (final entry in byType.entries) {
      final label = entry.key == '*' ? '' : entry.value.first.type;
      var cands = entry.value.where((c) => !req.excluded.contains(c.id)).toList();
      if (cands.isEmpty) return (groups: const [], unfit: fail(UnfitReason.allExcluded, label));
      final pinned = cands.where((c) => req.pinned.contains(c.id)).toList();
      if (pinned.isNotEmpty) {
        cands = pinned;
      } else if (!req.allowFull) {
        cands = cands.where((c) => !c.isFull).toList();
        if (cands.isEmpty) return (groups: const [], unfit: fail(UnfitReason.allFull, label));
      }
      if (classCourses.isEmpty) cands = [cands.first];

      // Courses with identical times are interchangeable for the timetable.
      final bySig = <String, List<PlannerCourse>>{};
      for (final c in cands) {
        bySig.putIfAbsent(c.slotSignature, () => []).add(c);
      }
      final options = bySig.values.map((list) {
        list.sort((a, b) {
          if (a.isFull != b.isFull) return a.isFull ? 1 : -1;
          final fa = a.freePlaces ?? 1 << 20;
          final fb = b.freePlaces ?? 1 << 20;
          if (fa != fb) return fb.compareTo(fa);
          return a.code.compareTo(b.code);
        });
        return _Option(list);
      }).where((o) => !_selfClash(o.slots)).toList();
      if (options.isEmpty) return (groups: const [], unfit: fail(UnfitReason.internalClash, label));
      groups.add(_Group(index, options));
    }
    return (groups: groups, unfit: null);
  }

  static bool _selfClash(List<ClassSlot> slots) {
    for (var i = 0; i < slots.length; i++) {
      for (var j = i + 1; j < slots.length; j++) {
        if (slots[i].overlaps(slots[j])) return true;
      }
    }
    return false;
  }

  static bool _fits(List<ClassSlot> slots, List<List<ClassSlot>> busy) {
    for (final s in slots) {
      for (final b in busy[s.day]) {
        if (s.overlaps(b)) return false;
      }
    }
    return true;
  }

  /// Whether any clash-free combination of [groups] exists. A search cut off by
  /// the cap counts as "yes": nothing is reported that was not proven.
  static bool _exists(List<_Group> groups, _SearchStats stats, SolverRequest req) {
    final found = _search(
      groups,
      SolverRequest(subjects: req.subjects, maxPlans: 1, maxNodes: req.maxNodes, timeLimitMs: req.timeLimitMs),
      stats,
      firstOnly: true,
    );
    return found.isNotEmpty || stats.truncated;
  }

  static List<({List<int> picks, PlanScore score})> _search(
    List<_Group> groupsIn,
    SolverRequest req,
    _SearchStats stats, {
    bool firstOnly = false,
  }) {
    final n = groupsIn.length;
    // Fewest options first (and class-less groups early) keeps the tree narrow.
    final order = List<int>.generate(n, (i) => i)
      ..sort((a, b) => groupsIn[a].options.length.compareTo(groupsIn[b].options.length));
    final busy = List<List<ClassSlot>>.generate(8, (_) => <ClassSlot>[]);
    final dayCount = List<int>.filled(8, 0);
    var daysUsed = 0;
    final picks = List<int>.filled(n, 0);
    final best = <({List<int> picks, PlanScore score})>[];

    void record() {
      final slots = <ClassSlot>[for (var g = 0; g < n; g++) ...groupsIn[g].options[picks[g]].slots];
      final score = PlanScore.of(slots);
      if (best.length >= req.maxPlans && score.compareTo(best.last.score) >= 0) return;
      var at = best.length;
      while (at > 0 && score.compareTo(best[at - 1].score) < 0) {
        at--;
      }
      best.insert(at, (picks: List<int>.from(picks), score: score));
      if (best.length > req.maxPlans) best.removeLast();
    }

    bool stop() => stats.truncated || (firstOnly && best.isNotEmpty);

    void visit(int depth) {
      if (stop()) return;
      stats.nodes++;
      if (stats.nodes > req.maxNodes ||
          ((stats.nodes & 1023) == 0 && stats.watch.elapsedMilliseconds > req.timeLimitMs)) {
        stats.truncated = true;
        return;
      }
      // More teaching days than the worst kept plan: nothing below can enter the list.
      if (!firstOnly && best.length >= req.maxPlans && daysUsed > best.last.score.days) return;
      if (depth == n) {
        record();
        return;
      }
      final g = order[depth];
      final options = groupsIn[g].options;
      for (var o = 0; o < options.length; o++) {
        final slots = options[o].slots;
        if (!_fits(slots, busy)) continue;
        for (final s in slots) {
          busy[s.day].add(s);
          if (dayCount[s.day]++ == 0) daysUsed++;
        }
        picks[g] = o;
        visit(depth + 1);
        for (final s in slots) {
          busy[s.day].removeLast();
          if (--dayCount[s.day] == 0) daysUsed--;
        }
        if (stop()) return;
      }
    }

    visit(0);
    return best;
  }
}

/// The plain-text export: what the student types into Neptun.
class PlannerExport {
  static String text(PlannerPlan plan, {required String termText, required bool hu, Map<String, int> credits = const {}}) {
    final b = StringBuffer();
    b.writeln(hu ? 'Félév terv – $termText' : 'Semester plan – $termText');
    final bySubject = <String, List<PlanChoice>>{};
    for (final c in plan.choices) {
      bySubject.putIfAbsent(c.subjectCode, () => []).add(c);
    }
    var total = 0;
    for (final e in bySubject.entries) {
      final cr = credits[e.key];
      if (cr != null) total += cr;
      final courses = e.value.map((c) {
        final alt = c.alternatives.isEmpty
            ? ''
            : ' / ${c.alternatives.map((a) => a.code).join(' / ')}';
        return '${c.course.code}$alt (${c.course.type})';
      }).join(', ');
      b.writeln('${e.key} ${e.value.first.subjectName}${cr != null ? ' ($cr ${hu ? 'kr' : 'cr'})' : ''}: $courses');
    }
    if (credits.isNotEmpty) b.writeln(hu ? 'Összesen: $total kredit' : 'Total: $total credits');
    return b.toString().trimRight();
  }
}

// ---------------------------------------------------------------------------
// Persistence & repository
// ---------------------------------------------------------------------------

/// What the user picked for one term.
class PlannerSelection {
  final Set<String> subjects;
  final Set<String> pinned;
  final Set<String> excluded;
  final bool allowFull;

  const PlannerSelection({
    this.subjects = const {},
    this.pinned = const {},
    this.excluded = const {},
    this.allowFull = false,
  });

  PlannerSelection copyWith({Set<String>? subjects, Set<String>? pinned, Set<String>? excluded, bool? allowFull}) =>
      PlannerSelection(
        subjects: subjects ?? this.subjects,
        pinned: pinned ?? this.pinned,
        excluded: excluded ?? this.excluded,
        allowFull: allowFull ?? this.allowFull,
      );

  Map<String, dynamic> toJson() => {
        'subjects': subjects.toList(),
        'pinned': pinned.toList(),
        'excluded': excluded.toList(),
        'allowFull': allowFull,
      };

  factory PlannerSelection.fromJson(Map<dynamic, dynamic> json) {
    Set<String> set(dynamic v) => v is List ? v.map((e) => e.toString()).toSet() : <String>{};
    return PlannerSelection(
      subjects: set(json['subjects']),
      pinned: set(json['pinned']),
      excluded: set(json['excluded']),
      allowFull: json['allowFull'] == true,
    );
  }
}

class PlannerLoad<T> {
  final T data;
  final bool fromCache;
  const PlannerLoad(this.data, {this.fromCache = false});
}

class SemesterPlannerRepository {
  /// Every key starts with this; the training switcher clears them.
  static const String keyPrefix = 'SemesterPlanner_';
  static const String _termsKey = '${keyPrefix}Terms';
  static const String _allTypesKey = '${keyPrefix}AllTypesRequired';
  static const String _templateKey = '${keyPrefix}TemplateId';
  static String _subjectsKey(String termId) => '${keyPrefix}Subjects_$termId';
  static String _coursesKey(String termId) => '${keyPrefix}Courses_$termId';
  static String _selectionKey(String termId) => '${keyPrefix}Selection_$termId';

  static const Duration courseDelay = Duration(milliseconds: 250);
  static const int maxConcurrentCourseRequests = 2;

  static bool get isDemo => storage.DataCache.getIsDemoAccount() ?? false;

  static Future<dynamic> _safe(NeptunDataFetcher getData, String path) async {
    try {
      return await getData(path);
    } catch (_) {
      return null;
    }
  }

  static Future<PlannerLoad<List<PlannerTerm>>> loadTerms({NeptunDataFetcher? fetcher}) async {
    if (isDemo) return PlannerLoad(SemesterPlannerDemo.terms());
    final prefs = await SharedPreferences.getInstance();
    final fresh = PlannerTerm.parseList(await _safe(fetcher ?? api.NeptunModernClient.getData, 'SubjectApplication/Terms'));
    if (fresh.isNotEmpty) {
      await prefs.setString(_termsKey, jsonEncode(fresh.map((t) => t.toJson()).toList()));
      return PlannerLoad(fresh);
    }
    try {
      return PlannerLoad(PlannerTerm.parseList(jsonDecode(prefs.getString(_termsKey) ?? '[]')), fromCache: true);
    } catch (_) {
      return const PlannerLoad([], fromCache: true);
    }
  }

  /// `SystemParameters.isAllCourseTypeRequired`; true when unknown (the stricter rule).
  static Future<bool> loadAllTypesRequired({NeptunDataFetcher? fetcher}) async {
    if (isDemo) return true;
    final prefs = await SharedPreferences.getInstance();
    final payload = await _safe(fetcher ?? api.NeptunModernClient.getData, 'SubjectApplication/SystemParameters');
    if (payload is Map && payload.containsKey('isAllCourseTypeRequired')) {
      final v = _bool(payload['isAllCourseTypeRequired']);
      await prefs.setBool(_allTypesKey, v);
      return v;
    }
    return prefs.getBool(_allTypesKey) ?? true;
  }

  static Future<String?> _templateId(NeptunDataFetcher getData) async {
    final prefs = await SharedPreferences.getInstance();
    final templates = await _safe(getData, 'Advancement/GetStudentCurriculumTemplates');
    if (templates is List && templates.isNotEmpty && templates.first is Map) {
      final id = _str((templates.first as Map)['curriculumTemplateId']);
      if (id.isNotEmpty) {
        await prefs.setString(_templateKey, id);
        return id;
      }
    }
    return prefs.getString(_templateKey);
  }

  static Future<PlannerLoad<List<PlannerSubject>>> loadSubjects(
    String termId, {
    bool force = false,
    NeptunDataFetcher? fetcher,
  }) async {
    if (isDemo) return PlannerLoad(SemesterPlannerDemo.subjects());
    final prefs = await SharedPreferences.getInstance();
    List<PlannerSubject> cached() {
      try {
        return PlannerSubject.parseRows(jsonDecode(prefs.getString(_subjectsKey(termId)) ?? '[]'));
      } catch (_) {
        return const [];
      }
    }

    // The cached rows carry ids that only work in the sign-in that fetched them.
    final session = await api.sessionStamp();
    final sessionKey = '${_subjectsKey(termId)}_session';
    if (!force && (prefs.getString(sessionKey) ?? '') == session) {
      final c = cached();
      if (c.isNotEmpty) return PlannerLoad(c, fromCache: true);
    }
    final getData = fetcher ?? api.NeptunModernClient.getData;
    List<PlannerSubject> fresh = const [];
    final generation = SubjectGraphRepository.dataGeneration;
    try {
      final templateId = await _templateId(getData);
      final rows = await SubjectGraphRepository.fetchCurriculumSubjects(
        getData,
        curriculumTemplateId: templateId,
        termId: termId,
      );
      fresh = PlannerSubject.parseRows(rows);
    } catch (_) {}
    if (SubjectGraphRepository.dataGeneration != generation) return const PlannerLoad([]);
    if (fresh.isNotEmpty) {
      await prefs.setString(_subjectsKey(termId), jsonEncode(fresh.map((s) => s.toJson()).toList()));
      await prefs.setString(sessionKey, session);
      return PlannerLoad(fresh);
    }
    return PlannerLoad(cached(), fromCache: true);
  }

  static Future<Map<String, List<PlannerCourse>>> loadCachedCourses(String termId) async {
    if (isDemo) return SemesterPlannerDemo.courses();
    final prefs = await SharedPreferences.getInstance();
    try {
      final decoded = jsonDecode(prefs.getString(_coursesKey(termId)) ?? '{}');
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.value is List)
            e.key.toString():
                PlannerCourse.keyedByCode(e.key.toString(), PlannerCourse.parseList(e.value)),
      };
    } catch (_) {
      return {};
    }
  }

  /// Fetches courses for [subjects] missing from the cache (all of them with
  /// [force]), politely: [maxConcurrentCourseRequests] at a time with a pause.
  /// Returns the whole cache of the term. Subjects whose fetch failed keep
  /// their cached courses, or stay absent.
  static Future<Map<String, List<PlannerCourse>>> loadCourses(
    String termId,
    List<PlannerSubject> subjects, {
    bool force = false,
    NeptunDataFetcher? fetcher,
    Duration? delay,
    void Function(int done, int total)? onProgress,
    void Function(String code)? onFetched,
  }) async {
    final cache = await loadCachedCourses(termId);
    if (isDemo) return cache;
    final todo = subjects
        .where((s) => s.id.isNotEmpty && (force || (cache[s.code]?.isEmpty ?? true)))
        .toList();
    if (todo.isEmpty) return cache;
    final getData = fetcher ?? api.NeptunModernClient.getData;
    final pause = delay ?? courseDelay;
    var done = 0;
    final generation = SubjectGraphRepository.dataGeneration;
    onProgress?.call(0, todo.length);
    for (var i = 0; i < todo.length; i += maxConcurrentCourseRequests) {
      if (SubjectGraphRepository.dataGeneration != generation) return {};
      final chunk = todo.sublist(i, (i + maxConcurrentCourseRequests).clamp(0, todo.length));
      await Future.wait(chunk.map((s) async {
        final payload = await _safe(getData, s.coursesPath);
        if (payload != null) {
          cache[s.code] = PlannerCourse.keyedByCode(s.code, PlannerCourse.parseList(payload));
          onFetched?.call(s.code);
        }
        done++;
        onProgress?.call(done, todo.length);
      }));
      if (i + maxConcurrentCourseRequests < todo.length && pause > Duration.zero) {
        await Future<void>.delayed(pause);
      }
    }
    if (SubjectGraphRepository.dataGeneration != generation) return {};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _coursesKey(termId),
      jsonEncode({for (final e in cache.entries) e.key: e.value.map((c) => c.toJson()).toList()}),
    );
    return cache;
  }

  static Future<PlannerSelection> loadSelection(String termId) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final decoded = jsonDecode(prefs.getString(_selectionKey(termId)) ?? '{}');
      if (decoded is Map) return PlannerSelection.fromJson(decoded);
    } catch (_) {}
    return const PlannerSelection();
  }

  static Future<void> saveSelection(String termId, PlannerSelection selection) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_selectionKey(termId), jsonEncode(selection.toJson()));
  }
}

/// Demo account data, built on [SubjectGraphLoader.sampleCurriculum].
class SemesterPlannerDemo {
  static List<PlannerTerm> terms() => const [
        PlannerTerm(id: 'demo-next', text: '2026/27/2'),
        PlannerTerm(id: 'demo-actual', text: '2026/27/1', isActual: true),
        PlannerTerm(id: 'demo-prev', text: '2025/26/2'),
      ];

  static List<PlannerSubject> subjects() => [
        for (final g in SubjectGraphLoader.sampleCurriculum())
          PlannerSubject(
            id: 'demo-${g.code}',
            code: g.code,
            name: g.name,
            credits: g.credits,
            semester: g.recommendedSemester,
            type: 'Kötelező',
            isCompleted: g.baseStatus == SubjectStatus.completed,
            isInProgress: g.baseStatus == SubjectStatus.enrolled,
          ),
      ];

  // (course code, type, day, start hour, full); every class is two hours.
  static const Map<String, List<(String, String, int, int, bool)>> _table = {
    'IP-ALGO2': [('E01', 'Elmélet', 1, 8, false), ('GY01', 'Gyakorlat', 2, 10, false), ('GY02', 'Gyakorlat', 3, 12, true)],
    'IP-DB1': [
      ('E01', 'Elmélet', 1, 10, false),
      ('GY01', 'Gyakorlat', 1, 12, false),
      ('GY02', 'Gyakorlat', 4, 8, false),
      ('L01', 'Labor', 2, 8, false),
      ('L02', 'Labor', 3, 14, false),
    ],
    'IP-OPR': [('E01', 'Elmélet', 2, 12, false), ('GY01', 'Gyakorlat', 1, 14, false), ('GY02', 'Gyakorlat', 3, 10, false)],
    'IP-VALSZ': [('E01', 'Elmélet', 3, 8, false), ('GY01', 'Gyakorlat', 2, 14, false), ('GY02', 'Gyakorlat', 4, 10, false)],
    'IP-SZOFT': [('E01', 'Elmélet', 4, 12, false), ('GY01', 'Gyakorlat', 5, 8, false)],
    'IP-HALO': [('E01', 'Elmélet', 1, 8, false), ('L01', 'Labor', 4, 14, false), ('L02', 'Labor', 5, 10, false)],
    'IP-MI': [('E01', 'Elmélet', 3, 16, false), ('GY01', 'Gyakorlat', 4, 16, false)],
    'IP-SEC': [('E01', 'Elmélet', 5, 12, false)],
    'IP-ML': [('E01', 'Elmélet', 2, 16, false), ('GY01', 'Gyakorlat', 5, 14, false)],
    'IP-ANA2': [('E01', 'Elmélet', 1, 8, false), ('GY01', 'Gyakorlat', 3, 10, false)],
    'IP-ALGO1': [('E01', 'Elmélet', 2, 8, false), ('GY01', 'Gyakorlat', 4, 10, false)],
  };

  static Map<String, List<PlannerCourse>> courses() {
    final out = <String, List<PlannerCourse>>{};
    final list = SubjectGraphLoader.sampleCurriculum();
    for (var i = 0; i < list.length; i++) {
      final code = list[i].code;
      if (code == 'IP-SZAKD') {
        out[code] = const [PlannerCourse(id: 'demo-IP-SZAKD-V01', code: 'V01', type: 'Vizsgakurzus')];
        continue;
      }
      final rows = _table[code] ?? const [('E01', 'Elmélet', 5, 8, false)];
      out[code] = [
        for (final r in rows)
          PlannerCourse(
            id: 'demo-$code-${r.$1}',
            subjectId: 'demo-$code',
            code: r.$1,
            type: r.$2,
            tutor: 'Demó Oktató',
            maxLimit: 30,
            registered: r.$5 ? 30 : 8 + i,
            isFullFlag: r.$5,
            slots: [ClassSlot(day: r.$3, start: r.$4 * 60, end: (r.$4 + 2) * 60, room: 'A${100 + i}')],
          ),
      ];
    }
    return out;
  }
}
