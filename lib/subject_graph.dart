import 'dart:collection';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;
import 'storage.dart' as storage;

enum PrerequisiteStrength { strong, weak }

enum SubjectStatus { completed, enrolled, available, locked }

class PrerequisiteEdge {
  final String prerequisiteCode;
  final PrerequisiteStrength strength;

  /// 0 means a standalone required (AND) edge.
  /// Values > 0 group alternative prerequisites (OR): satisfying any edge in the
  /// same group satisfies the group.
  final int orGroup;

  const PrerequisiteEdge({
    required this.prerequisiteCode,
    this.strength = PrerequisiteStrength.strong,
    this.orGroup = 0,
  });

  Map<String, dynamic> toJson() => {
        'prerequisiteCode': prerequisiteCode,
        'strength': strength.name,
        'orGroup': orGroup,
      };

  factory PrerequisiteEdge.fromJson(Map<String, dynamic> json) => PrerequisiteEdge(
        prerequisiteCode: (json['prerequisiteCode'] ?? '').toString(),
        strength: json['strength'] == 'weak'
            ? PrerequisiteStrength.weak
            : PrerequisiteStrength.strong,
        orGroup: (json['orGroup'] as num?)?.toInt() ?? 0,
      );
}

class GraphSubject {
  final String code;
  final String name;
  final int credits;
  /// 1-based; [electiveSemester] for curriculum subjects with no recommended term.
  final int recommendedSemester;

  /// Neptun lists elective curriculum lines with semester 0.
  static const int electiveSemester = 0;

  /// Orders semesters 1, 2, 3, ... with electives last.
  static int compareSemesters(int a, int b) {
    int key(int v) => v == electiveSemester ? 1 << 30 : v;
    return key(a).compareTo(key(b));
  }
  final SubjectStatus baseStatus;
  final int grade;
  final String? subjectId;
  final String? termId;
  final String requirementType;
  final List<PrerequisiteEdge> prerequisites;
  final String rawPrerequisiteText;
  final bool hasUnparsedRules;

  const GraphSubject({
    required this.code,
    required this.name,
    required this.credits,
    required this.recommendedSemester,
    this.baseStatus = SubjectStatus.available,
    this.grade = 0,
    this.subjectId,
    this.termId,
    this.requirementType = '',
    this.prerequisites = const [],
    this.rawPrerequisiteText = '',
    this.hasUnparsedRules = false,
  });

  GraphSubject copyWith({
    String? code,
    String? name,
    int? credits,
    int? recommendedSemester,
    SubjectStatus? baseStatus,
    int? grade,
    String? subjectId,
    String? termId,
    String? requirementType,
    List<PrerequisiteEdge>? prerequisites,
    String? rawPrerequisiteText,
    bool? hasUnparsedRules,
  }) {
    return GraphSubject(
      code: code ?? this.code,
      name: name ?? this.name,
      credits: credits ?? this.credits,
      recommendedSemester: recommendedSemester ?? this.recommendedSemester,
      baseStatus: baseStatus ?? this.baseStatus,
      grade: grade ?? this.grade,
      subjectId: subjectId ?? this.subjectId,
      termId: termId ?? this.termId,
      requirementType: requirementType ?? this.requirementType,
      prerequisites: prerequisites ?? this.prerequisites,
      rawPrerequisiteText: rawPrerequisiteText ?? this.rawPrerequisiteText,
      hasUnparsedRules: hasUnparsedRules ?? this.hasUnparsedRules,
    );
  }

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'credits': credits,
        'recommendedSemester': recommendedSemester,
        'baseStatus': baseStatus.name,
        'grade': grade,
        'subjectId': subjectId,
        'termId': termId,
        'requirementType': requirementType,
        'prerequisites': prerequisites.map((e) => e.toJson()).toList(),
        'rawPrerequisiteText': rawPrerequisiteText,
        'hasUnparsedRules': hasUnparsedRules,
      };

  factory GraphSubject.fromJson(Map<String, dynamic> json) {
    final statusName = (json['baseStatus'] ?? 'available').toString();
    final status = SubjectStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => SubjectStatus.available,
    );
    return GraphSubject(
      code: (json['code'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      credits: (json['credits'] as num?)?.toInt() ?? 0,
      recommendedSemester: (json['recommendedSemester'] as num?)?.toInt() ?? 1,
      baseStatus: status,
      grade: (json['grade'] as num?)?.toInt() ?? 0,
      subjectId: json['subjectId'] as String?,
      termId: json['termId'] as String?,
      requirementType: (json['requirementType'] ?? '').toString(),
      prerequisites: (json['prerequisites'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map((e) => PrerequisiteEdge.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.prerequisiteCode.isNotEmpty)
          .toList(),
      rawPrerequisiteText: (json['rawPrerequisiteText'] ?? '').toString(),
      hasUnparsedRules: json['hasUnparsedRules'] as bool? ?? false,
    );
  }
}

class ParsedPrerequisiteResult {
  final List<PrerequisiteEdge> edges;
  final bool hasUnparsedRules;

  const ParsedPrerequisiteResult({
    required this.edges,
    required this.hasUnparsedRules,
  });
}

class SubjectGraphSyncProgress {
  final int completed;
  final int total;
  final String stage;

  const SubjectGraphSyncProgress({
    required this.completed,
    required this.total,
    required this.stage,
  });

  double? get fraction => total > 0 ? (completed / total).clamp(0.0, 1.0) : null;
}

class SubjectGraphResult {
  final List<GraphSubject> subjects;
  final DateTime? syncedAt;
  final bool fromCache;
  final bool isDemo;
  final String? curriculumName;

  const SubjectGraphResult({
    required this.subjects,
    this.syncedAt,
    this.fromCache = false,
    this.isDemo = false,
    this.curriculumName,
  });
}

/// Parses raw Neptun `preRequirement` text into typed strong/weak AND/OR edges,
/// flagging complex or unmatched rules gracefully instead of throwing.
class PrerequisiteParser {
  static String normalize(String input) {
    return input
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[^a-z0-9áéíóöőúüű]'), '');
  }

  static final RegExp _weakMarker = RegExp(
    r'(gyenge|weak|párhuzamos|concurrent|\(gy\)|\[gy\]|\*|~)',
    caseSensitive: false,
  );

  static final RegExp _emptyRule = RegExp(
    r'^(-|nincs(\s+előkövetelmény)?|none|no\s+prerequisite[s]?)$',
    caseSensitive: false,
  );

  static Map<String, String> buildLookupMap(Iterable<GraphSubject> subjects) {
    final map = <String, String>{};
    for (final s in subjects) {
      final normCode = normalize(s.code);
      if (normCode.isNotEmpty) map[normCode] = s.code;
      final normName = normalize(s.name);
      if (normName.isNotEmpty) map[normName] = s.code;
    }
    return map;
  }

  static List<String> _rejoinNames(List<String> pieces, Map<String, String> known) {
    final out = <String>[];
    var i = 0;
    while (i < pieces.length) {
      var end = i + 1;
      for (var j = pieces.length; j > i + 1; j--) {
        if (known.containsKey(normalize(pieces.sublist(i, j).join(' és ')))) {
          end = j;
          break;
        }
      }
      out.add(pieces.sublist(i, end).join(' és '));
      i = end;
    }
    return out;
  }

  static ParsedPrerequisiteResult parse(
    String rawText, {
    required Map<String, String> codeByNormalizedKey,
    String? selfCode,
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || _emptyRule.hasMatch(trimmed)) {
      return const ParsedPrerequisiteResult(edges: [], hasUnparsedRules: false);
    }

    final edges = <PrerequisiteEdge>[];
    var hasUnparsed = false;
    var nextOrGroup = 1;

    // Split top-level AND clauses. "és" also occurs inside subject names
    // ("Algoritmusok és adatszerkezetek"), so pieces that together spell a known
    // subject are put back together first.
    final andClauses = trimmed
        .split(RegExp(r'\s*(?:,|;)\s*'))
        // Not \bÉS\b: Dart's \b is ASCII-only, so it never matches before "É".
        .expand((part) => _rejoinNames(
            part.split(RegExp(r'\s*(?:(?<![\p{L}\p{N}])ÉS(?![\p{L}\p{N}])|\bAND\b|&|\+)\s*',
                caseSensitive: false, unicode: true)),
            codeByNormalizedKey))
        .where((s) => s.trim().isNotEmpty);

    for (final clause in andClauses) {
      final orParts = clause
          .split(RegExp(r'\s*(?:\bVAGY\b|\bOR\b|\||/)\s*', caseSensitive: false))
          .where((s) => s.trim().isNotEmpty)
          .toList();

      final isOrGroup = orParts.length > 1;
      final groupId = isOrGroup ? nextOrGroup++ : 0;
      var matchedAnyInClause = false;

      for (final rawPart in orParts) {
        // "Párhuzamos algoritmusok" is a subject, not a weak prerequisite.
        final isName = codeByNormalizedKey.containsKey(normalize(rawPart));
        final isWeak = !isName && _weakMarker.hasMatch(rawPart);
        final cleaned = rawPart
            .replaceAll(isName ? RegExp(r'(?!)') : _weakMarker, ' ')
            .replaceAll(RegExp(r'[\(\)\[\]]'), ' ')
            .trim();
        final matchedCode = _matchSubjectCode(cleaned, codeByNormalizedKey);
        if (matchedCode != null && matchedCode != selfCode) {
          edges.add(PrerequisiteEdge(
            prerequisiteCode: matchedCode,
            strength: isWeak ? PrerequisiteStrength.weak : PrerequisiteStrength.strong,
            orGroup: groupId,
          ));
          matchedAnyInClause = true;
        } else if (cleaned.isNotEmpty) {
          hasUnparsed = true;
        }
      }

      if (!matchedAnyInClause) {
        hasUnparsed = true;
      }
    }

    return ParsedPrerequisiteResult(edges: edges, hasUnparsedRules: hasUnparsed);
  }

  static String? _matchSubjectCode(
    String fragment,
    Map<String, String> codeByNormalizedKey,
  ) {
    final norm = normalize(fragment);
    if (norm.isEmpty) return null;
    if (codeByNormalizedKey.containsKey(norm)) {
      return codeByNormalizedKey[norm];
    }
    // Check individual tokens (e.g. "Analízis I. IP-18ANA1")
    for (final token in fragment.split(RegExp(r'\s+'))) {
      final tokNorm = normalize(token);
      if (tokNorm.length >= 3 && codeByNormalizedKey.containsKey(tokNorm)) {
        return codeByNormalizedKey[tokNorm];
      }
    }
    // Substring match against known subject names/codes (longest key first).
    String? bestMatch;
    var bestLen = 0;
    for (final entry in codeByNormalizedKey.entries) {
      if (entry.key.length >= 4 && norm.contains(entry.key) && entry.key.length > bestLen) {
        bestLen = entry.key.length;
        bestMatch = entry.value;
      }
    }
    return bestMatch;
  }
}

/// Neptun's own requirement expressions (`SubjectCourse/GetGeneralRequirements`),
/// for example
/// `NEM (TárgyTeljesítve_Képzésen("OLD1") VAGY TárgyTeljesítve_Képzésen("OLD2")) ÉS TárgyTeljesítve_Képzésen("A")`.
/// Observed on Pannon (2026-12): type 1 is the curriculum prerequisite (plain AND
/// chains), type 0 the registration rule (adds `NEM` exclusions of equivalent
/// subjects and `VAGY` alternatives), type 2 a limit on the number of grades.
class NeptunRequirementExpression {
  static const int _prerequisiteType = 1;
  static const int _registrationType = 0;

  static final RegExp _completed =
      RegExp(r'TárgyTeljesítve(?:_Képzésen)?\s*\(\s*"([^"]+)"\s*\)', caseSensitive: false);
  // A function is written `Name(`; `ÉS (`, `VAGY (` and `NEM (` are operators.
  static final RegExp _otherCall = RegExp(
      r'(?<![A-Za-zÁÉÍÓÖŐÚÜŰáéíóöőúüű_])(?!(?:ÉS|VAGY|NEM)\()[A-Za-zÁÉÍÓÖŐÚÜŰáéíóöőúüű_]+\([^()]*\)(?:\s*[<>=!]+\s*\d+)?');
  static final RegExp _negatedCall = RegExp(r'\bNEM\s+[A-Za-zÁÉÍÓÖŐÚÜŰáéíóöőúüű_]+\s*\([^()]*\)');

  /// The prerequisite rule of one subject as text [PrerequisiteParser] reads
  /// (`A, B VAGY C`), or '' when Neptun lists none.
  static String prerequisiteTextFrom(dynamic payload) {
    final list = payload is List
        ? payload
        : (payload is Map && payload['data'] is List ? payload['data'] as List : const []);
    String? pick(int type) {
      for (final item in list) {
        if (item is! Map) continue;
        if (item['requirementType'] != type) continue;
        final expr = (item['metaExpression'] ?? '').toString().trim();
        if (expr.isNotEmpty) return expr;
      }
      return null;
    }

    final expr = pick(_prerequisiteType) ?? pick(_registrationType);
    return expr == null ? '' : toPrerequisiteText(expr);
  }

  static String toPrerequisiteText(String expression) {
    var s = expression.replaceAll(RegExp(r'\s+'), ' ');

    // An exclusion ("not if you completed the old equivalent") is not a prerequisite.
    s = _removeNegatedGroups(s).replaceAll(_negatedCall, ' ');
    s = s.replaceAllMapped(_completed, (m) => ' ${m.group(1)} ');
    // Anything else Neptun can express (subject-group counts, ...) stays visible as a rule.
    s = s.replaceAll(_otherCall, ' egyéb feltétel ');

    // Flatten: "(A VAGY B) ÉS C" -> "A VAGY B, C". The parser splits AND first, which
    // matches how Neptun writes these (OR groups inside, AND outside).
    s = s.replaceAll(RegExp(r'[()]'), ' ');
    final tokens = s
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .map((t) => t.toUpperCase() == 'ÉS' ? ',' : (t.toUpperCase() == 'VAGY' ? 'VAGY' : t))
        .toList();

    final out = <String>[];
    for (final t in tokens) {
      final isOp = t == ',' || t == 'VAGY';
      if (isOp) {
        if (out.isEmpty) continue;
        if (out.last == ',' || out.last == 'VAGY') {
          // "A, VAGY B" after removing a group: keep the weaker AND unless both are OR.
          if (t == ',') out[out.length - 1] = ',';
          continue;
        }
      }
      out.add(t);
    }
    while (out.isNotEmpty && (out.last == ',' || out.last == 'VAGY')) {
      out.removeLast();
    }
    return out.join(' ').replaceAll(' , ', ', ').trim();
  }

  static String _removeNegatedGroups(String s) {
    final start = RegExp(r'\bNEM\s*\(');
    var out = s;
    while (true) {
      final m = start.firstMatch(out);
      if (m == null) return out;
      var depth = 0;
      var end = -1;
      for (var i = m.end - 1; i < out.length; i++) {
        if (out[i] == '(') depth++;
        if (out[i] == ')') {
          depth--;
          if (depth == 0) {
            end = i;
            break;
          }
        }
      }
      if (end < 0) return out.substring(0, m.start);
      out = '${out.substring(0, m.start)} ${out.substring(end + 1)}';
    }
  }
}

/// Directed Acyclic Graph (DAG) dependency resolver and What-if simulation engine.
class SubjectGraphEngine {
  final List<GraphSubject> subjects;
  late final Map<String, GraphSubject> _byCode;
  late final Map<String, List<String>> _downstreamMap;

  SubjectGraphEngine(this.subjects) {
    _byCode = {for (final s in subjects) s.code: s};
    _downstreamMap = {for (final s in subjects) s.code: <String>[]};
    for (final subject in subjects) {
      for (final edge in subject.prerequisites) {
        if (_byCode.containsKey(edge.prerequisiteCode)) {
          _downstreamMap[edge.prerequisiteCode]!.add(subject.code);
        }
      }
    }
  }

  GraphSubject? byCode(String code) => _byCode[code];

  /// Groups subjects into ordered semester columns (1, 2, 3, ...), with electives
  /// ([GraphSubject.electiveSemester]) in a last column of their own.
  Map<int, List<GraphSubject>> columnsBySemester() {
    final map = SplayTreeMap<int, List<GraphSubject>>(GraphSubject.compareSemesters);
    for (final s in subjects) {
      final sem = s.recommendedSemester < 0 ? 1 : s.recommendedSemester;
      map.putIfAbsent(sem, () => <GraphSubject>[]).add(s);
    }
    return map;
  }

  /// Resolves the live or simulated [SubjectStatus] for every subject in the graph.
  Map<String, SubjectStatus> computeStatuses({
    Set<String> simulatedPassed = const {},
  }) {
    final result = <String, SubjectStatus>{};

    // First pass: mark completed (real or simulated) and enrolled.
    for (final s in subjects) {
      if (s.baseStatus == SubjectStatus.completed || simulatedPassed.contains(s.code)) {
        result[s.code] = SubjectStatus.completed;
      } else if (s.baseStatus == SubjectStatus.enrolled) {
        result[s.code] = SubjectStatus.enrolled;
      }
    }

    // Second pass: resolve remaining subjects to available or locked.
    for (final s in subjects) {
      if (result.containsKey(s.code)) continue;
      final unlocked = _arePrerequisitesMet(s, result);
      result[s.code] = unlocked ? SubjectStatus.available : SubjectStatus.locked;
    }

    return result;
  }

  bool _arePrerequisitesMet(GraphSubject subject, Map<String, SubjectStatus> resolved) {
    if (subject.prerequisites.isEmpty) return true;

    final andEdges = <PrerequisiteEdge>[];
    final orGroups = <int, List<PrerequisiteEdge>>{};

    for (final edge in subject.prerequisites) {
      if (!_byCode.containsKey(edge.prerequisiteCode)) continue;
      if (edge.orGroup == 0) {
        andEdges.add(edge);
      } else {
        orGroups.putIfAbsent(edge.orGroup, () => <PrerequisiteEdge>[]).add(edge);
      }
    }

    for (final edge in andEdges) {
      if (!_isEdgeSatisfied(edge, resolved)) return false;
    }

    for (final group in orGroups.values) {
      if (!group.any((edge) => _isEdgeSatisfied(edge, resolved))) {
        return false;
      }
    }

    return true;
  }

  bool _isEdgeSatisfied(PrerequisiteEdge edge, Map<String, SubjectStatus> resolved) {
    final status = resolved[edge.prerequisiteCode];
    if (edge.strength == PrerequisiteStrength.strong) {
      return status == SubjectStatus.completed;
    }
    // Weak prerequisite: satisfied by completed OR currently enrolled.
    return status == SubjectStatus.completed || status == SubjectStatus.enrolled;
  }

  /// All transitive upstream prerequisites of [code] (cycle-safe BFS).
  Set<String> upstreamPrerequisites(String code) {
    final visited = <String>{};
    final queue = Queue<String>()..add(code);
    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      final subj = _byCode[current];
      if (subj == null) continue;
      for (final edge in subj.prerequisites) {
        final pre = edge.prerequisiteCode;
        if (_byCode.containsKey(pre) && pre != code && visited.add(pre)) {
          queue.add(pre);
        }
      }
    }
    return visited;
  }

  /// All transitive downstream courses that depend on [code] (critical path / delay impact).
  Set<String> downstreamDependents(String code) {
    final visited = <String>{};
    final queue = Queue<String>()..add(code);
    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      for (final dep in _downstreamMap[current] ?? const <String>[]) {
        if (dep != code && visited.add(dep)) {
          queue.add(dep);
        }
      }
    }
    return visited;
  }

  /// Subjects that are [SubjectStatus.locked] in reality but become [SubjectStatus.available]
  /// when [simulatedPassed] subjects are toggled as planned/passed.
  Set<String> newlyUnlockedBySimulation(Set<String> simulatedPassed) {
    if (simulatedPassed.isEmpty) return const {};
    final baseline = computeStatuses();
    final simulated = computeStatuses(simulatedPassed: simulatedPassed);
    return {
      for (final s in subjects)
        if (baseline[s.code] == SubjectStatus.locked &&
            simulated[s.code] == SubjectStatus.available)
          s.code,
    };
  }
}

typedef NeptunDataFetcher = Future<dynamic> Function(String path);

/// API-driven Neptun prerequisite graph repository with rate-limited detail fetching
/// and local SharedPreferences caching for instant offline loading.
class SubjectGraphRepository {
  static const String _cacheKey = 'SubjectGraphCache_v1';
  static const String _cacheTimeKey = 'SubjectGraphCacheTime_v1';
  static const String _cacheCurriculumNameKey = 'SubjectGraphCurriculumName_v1';

  /// Maximum concurrent `SubjectCourse/GetSubjectDetails` calls to stay polite to Neptun.
  static const int maxConcurrentDetailRequests = 3;
  static const Duration batchDelay = Duration(milliseconds: 120);

  static String _str(dynamic v) => v == null ? '' : v.toString().trim();

  static int _int(dynamic v, [int fallback = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) {
      final m = RegExp(r'-?\d+').firstMatch(v);
      if (m != null) return int.tryParse(m.group(0)!) ?? fallback;
    }
    return fallback;
  }

  static bool _bool(dynamic v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = _str(v).toLowerCase();
    return s == 'true' || s == '1' || s == 'igen' || s == 'yes' || s == 'teljesített';
  }

  static int _parseGrade(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    final text = _str(raw);
    if (text.isEmpty) return 0;
    final parsed = api.MarkbookRequest.parseTextToGrade(text);
    if (parsed > 0) return parsed;
    return _int(text, 0);
  }

  /// Flattens nested Neptun curriculum/grid/tree payloads into raw subject maps.
  static List<Map<String, dynamic>> extractSubjectMaps(dynamic payload) {
    final out = <Map<String, dynamic>>[];

    void visit(dynamic node) {
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
        return;
      }
      if (node is! Map) return;
      final map = Map<String, dynamic>.from(node);

      final hasSubjectIdentity =
          _str(map['subjectCode']).isNotEmpty ||
          _str(map['subjectName']).isNotEmpty ||
          _str(map['code']).isNotEmpty && (_str(map['name']).isNotEmpty || _str(map['title']).isNotEmpty);

      if (hasSubjectIdentity) {
        out.add(map);
      }

      for (final containerKey in const [
        'data',
        'gridData',
        'items',
        'subjects',
        'curriculumSubjects',
        'subjectGroups',
        'children',
        'rows',
        'list',
      ]) {
        final child = map[containerKey];
        if (child is List || child is Map) {
          visit(child);
        }
      }
    }

    visit(payload);
    return out;
  }

  /// Extracts a raw prerequisite string from either flat Neptun text fields or
  /// structured prerequisite arrays if an institution returns them inline.
  static String extractRawPrerequisiteText(Map<String, dynamic> item) {
    for (final key in const [
      'preRequirement',
      'preRequirements',
      'prerequisite',
      'prerequisites',
      'requirementDescription',
      'elokovetelmeny',
    ]) {
      final val = item[key];
      if (val is String && val.trim().isNotEmpty) {
        return val.trim();
      }
      if (val is List && val.isNotEmpty) {
        final parts = <String>[];
        for (final entry in val) {
          if (entry is String && entry.trim().isNotEmpty) {
            parts.add(entry.trim());
          } else if (entry is Map) {
            final code = _str(entry['subjectCode'] ?? entry['code'] ?? entry['name']);
            if (code.isEmpty) continue;
            final isWeak = _bool(entry['isWeak'] ?? entry['weak']) ||
                _str(entry['type'] ?? entry['strength']).toLowerCase().contains('gyenge') ||
                _str(entry['type'] ?? entry['strength']).toLowerCase().contains('weak');
            parts.add(isWeak ? '$code (gyenge)' : code);
          }
        }
        if (parts.isNotEmpty) return parts.join(', ');
      }
    }
    return '';
  }

  static const int _curriculumPageSize = 100;
  static const int _curriculumMaxPages = 10;

  /// Every subject line of the student's curriculum, from the subject registration
  /// module. `SubjectApplication/Curriculum` on its own only names the curriculum
  /// (and answers 400 without `subjectType` and `termId`); the lines come from
  /// `SchedulableSubjects` filtered to that curriculum, subject type 1
  /// ("Mintatantervi"). Observed on Pannon, 2026-12.
  ///
  /// [termId] is a `SubjectApplication/Terms` value; without it the actual term
  /// (`isActualTerm`) is used.
  static Future<List<dynamic>> fetchCurriculumSubjects(
    Future<dynamic> Function(String path) getData, {
    String? curriculumTemplateId,
    String? termId,
  }) async {
    if (termId == null || termId.isEmpty) {
      final terms = await getData('SubjectApplication/Terms');
      if (terms is! List || terms.isEmpty) return const [];
      final termMaps = terms.whereType<Map>().toList();
      if (termMaps.isEmpty) return const [];
      final actual = termMaps.firstWhere(
        (t) => _bool(t['isActualTerm']),
        orElse: () => termMaps.first,
      );
      termId = _str(actual['value']);
    }
    if (termId.isEmpty) return const [];

    var templateId = curriculumTemplateId;
    if (templateId == null || templateId.isEmpty) {
      final curricula = await getData('SubjectApplication/Curriculum?subjectType=1&termId=$termId');
      if (curricula is List && curricula.isNotEmpty && curricula.first is Map) {
        templateId = _str((curricula.first as Map)['value']);
      }
    }
    if (templateId == null || templateId.isEmpty) return const [];

    final rows = <dynamic>[];
    for (var page = 0; page < _curriculumMaxPages; page++) {
      final first = page * _curriculumPageSize;
      final payload = await getData(
        'SubjectApplication/SchedulableSubjects?request.termId=$termId'
        '&request.subjectType=1&request.curriculumTemplateId=$templateId'
        '&sortAndPage.firstRow=$first&sortAndPage.lastRow=${first + _curriculumPageSize}',
      );
      // A failed later page is not the end of the list: half a curriculum is none.
      if (payload == null && page > 0) return const [];
      final batch = extractSubjectMaps(payload);
      rows.addAll(batch);
      if (batch.length < _curriculumPageSize) break;
    }
    return rows;
  }

  /// Parses Neptun `SubjectApplication/SchedulableSubjects` (or similar curriculum list) JSON.
  static List<GraphSubject> parseCurriculumResponse(dynamic payload) {
    final rows = extractSubjectMaps(payload);
    final byCode = <String, GraphSubject>{};

    for (final row in rows) {
      final name = _str(row['subjectName'] ?? row['name'] ?? row['title']);
      final rawCode = _str(row['subjectCode'] ?? row['code']);
      if (name.isEmpty && rawCode.isEmpty) continue;
      final code = rawCode.isNotEmpty ? rawCode : PrerequisiteParser.normalize(name);
      if (code.isEmpty) continue;

      final credits = _int(row['credit'] ?? row['credits'] ?? row['subjectCredit'] ?? row['creditValue'], 0);
      final semester = _int(
        row['recommendedTerm'] ??
            row['suggestedTerm'] ??
            row['recommendedSemester'] ??
            row['semester'] ??
            row['termNumber'],
        1,
      );
      final completed = _bool(row['completed'] ?? row['isCompleted'] ?? row['isPassed']);
      // SchedulableSubjects marks this term's subjects with isInProgress / isRegistered.
      final enrolled = _bool(row['isTaken'] ?? row['taken'] ?? row['isEnrolled'] ?? row['enrolled']) ||
          _bool(row['isInProgress']) ||
          _bool(row['isRegistered']);
      final grade = _parseGrade(row['grade'] ?? row['mark'] ?? row['result']);
      final status = completed || grade >= 2
          ? SubjectStatus.completed
          : (enrolled ? SubjectStatus.enrolled : SubjectStatus.available);

      final rawPrereq = extractRawPrerequisiteText(row);
      final subjectId = _str(row['subjectId'] ?? row['id']);
      final termId = _str(row['termId']);
      final reqType = _str(row['requirementType']);

      byCode[code] = GraphSubject(
        code: code,
        name: name.isNotEmpty ? name : code,
        credits: credits,
        recommendedSemester: semester < 0 ? 1 : semester,
        baseStatus: status,
        grade: grade,
        subjectId: subjectId.isEmpty ? null : subjectId,
        termId: termId.isEmpty ? null : termId,
        requirementType: reqType,
        rawPrerequisiteText: rawPrereq,
      );
    }

    return byCode.values.toList();
  }

  /// Parses Neptun `TakenSubjects` response for a single term into [GraphSubject]s.
  static List<GraphSubject> parseTakenSubjectsResponse(
    dynamic payload, {
    required String termId,
    required int termOrder,
    required bool isLatestTerm,
  }) {
    final rows = extractSubjectMaps(payload);
    final out = <GraphSubject>[];

    for (final row in rows) {
      final name = _str(row['subjectName'] ?? row['name']);
      final rawCode = _str(row['subjectCode'] ?? row['code']);
      if (name.isEmpty && rawCode.isEmpty) continue;
      final code = rawCode.isNotEmpty ? rawCode : PrerequisiteParser.normalize(name);
      if (code.isEmpty) continue;

      // TakenSubjects sends 'subjectCredit'.
      final credits = _int(row['credit'] ?? row['credits'] ?? row['subjectCredit'], 0);
      final grade = _parseGrade(row['grade'] ?? row['result'] ?? row['mark']);
      final completed = _bool(row['isCompleted'] ?? row['completed']) || grade >= 2;
      final failed = grade == 1 || _str(row['status']).toLowerCase().contains('nem teljes');
      final status = completed
          ? SubjectStatus.completed
          : (isLatestTerm && !failed ? SubjectStatus.enrolled : SubjectStatus.available);

      final subjectId = _str(row['subjectId']);
      final reqType = _str(row['requirementType']);
      final rawPrereq = extractRawPrerequisiteText(row);

      out.add(GraphSubject(
        code: code,
        name: name.isNotEmpty ? name : code,
        credits: credits,
        recommendedSemester: termOrder < 1 ? 1 : termOrder,
        baseStatus: status,
        grade: grade,
        subjectId: subjectId.isEmpty ? null : subjectId,
        termId: termId.isEmpty ? null : termId,
        requirementType: reqType,
        rawPrerequisiteText: rawPrereq,
      ));
    }

    return out;
  }

  static Future<SubjectGraphResult?> loadCached() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final subjects = decoded
          .whereType<Map>()
          .map((e) => GraphSubject.fromJson(Map<String, dynamic>.from(e)))
          .where((s) => s.code.isNotEmpty)
          .toList();
      if (subjects.isEmpty) return null;
      final tsMs = prefs.getInt(_cacheTimeKey);
      final curriculumName = prefs.getString(_cacheCurriculumNameKey);
      return SubjectGraphResult(
        subjects: subjects,
        syncedAt: tsMs != null && tsMs > 0 ? DateTime.fromMillisecondsSinceEpoch(tsMs) : null,
        fromCache: true,
        curriculumName: curriculumName,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveCache(
    List<GraphSubject> subjects, {
    String? curriculumName,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(subjects.map((e) => e.toJson()).toList()));
    await prefs.setInt(_cacheTimeKey, DateTime.now().millisecondsSinceEpoch);
    if (curriculumName != null && curriculumName.isNotEmpty) {
      await prefs.setString(_cacheCurriculumNameKey, curriculumName);
    }
  }

  static Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
    await prefs.remove(_cacheTimeKey);
    await prefs.remove(_cacheCurriculumNameKey);
  }

  static int _trainingGeneration = 0;

  /// Called on a training switch: a fetch still running belongs to the old one.
  static void trainingChanged() => _trainingGeneration++;

  /// Changes with the signed-in account and the chosen training.
  static (int, int) get dataGeneration =>
      (storage.DataCache.accountGeneration, _trainingGeneration);

  static Future<SubjectGraphResult>? _running;
  static (int, int)? _runningFor;
  static final _listeners = <void Function(SubjectGraphSyncProgress)>[];

  /// Loads cached graph immediately unless [force] is true; otherwise fetches from
  /// real Neptun API endpoints (`SubjectApplication/Curriculum`, `TakenSubjects`,
  /// and rate-limited `SubjectCourse/GetSubjectDetails`), parses prerequisites,
  /// and persists the result locally.
  static Future<SubjectGraphResult> loadOrSync({
    bool force = false,
    void Function(SubjectGraphSyncProgress progress)? onProgress,
    NeptunDataFetcher? fetcher,
    Duration? throttleDelay,
  }) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return SubjectGraphResult(
        subjects: SubjectGraphLoader.sampleCurriculum(),
        syncedAt: DateTime.now(),
        isDemo: true,
        curriculumName: 'Programtervező informatikus BSc (Demó)',
      );
    }

    if (!force) {
      final cached = await loadCached();
      if (cached != null && cached.subjects.isNotEmpty) {
        return cached;
      }
    }

    // One sync at a time: a page reopened while it runs waits for the same one
    // instead of asking Neptun for everything again.
    final generation = dataGeneration;
    if (onProgress != null) _listeners.add(onProgress);
    final running = _running;
    if (running != null && _runningFor == generation) return running;
    final sync = _sync(generation, fetcher, throttleDelay);
    _running = sync;
    _runningFor = generation;
    try {
      return await sync;
    } finally {
      if (identical(_running, sync)) {
        _running = null;
        _listeners.clear();
      }
    }
  }

  static Future<SubjectGraphResult> _sync(
    (int, int) generation,
    NeptunDataFetcher? fetcher,
    Duration? throttleDelay,
  ) async {
    void onProgress(SubjectGraphSyncProgress progress) {
      for (final listener in [..._listeners]) {
        listener(progress);
      }
    }

    final getData = fetcher ?? api.NeptunModernClient.getData;
    final delay = throttleDelay ?? batchDelay;
    final byCode = <String, GraphSubject>{};
    String? curriculumName;

    // 1. Fetch curriculum metadata & full curriculum subject list (recommended semesters + future courses).
    onProgress(const SubjectGraphSyncProgress(completed: 0, total: 0, stage: 'curriculum'));
    String? curriculumTemplateId;
    try {
      final templates = await getData('Advancement/GetStudentCurriculumTemplates');
      if (templates is List && templates.isNotEmpty && templates.first is Map) {
        final first = templates.first as Map;
        curriculumName = _str(first['curriculumTemplateName']);
        final id = _str(first['curriculumTemplateId']);
        if (id.isNotEmpty) curriculumTemplateId = id;
      }
    } catch (_) {}

    // Curriculum line ids per subject code: GetGeneralRequirements needs them.
    final curriculumLines = <String, ({String templateId, String lineId})>{};
    var fromNetwork = false;
    var fromCurriculum = false;
    try {
      final rows = await fetchCurriculumSubjects(getData, curriculumTemplateId: curriculumTemplateId);
      for (final row in extractSubjectMaps(rows)) {
        final code = _str(row['code'] ?? row['subjectCode']);
        final templateId = _str(row['curriculumTemplateId']);
        final lineId = _str(row['curriculumTemplateLineId']);
        if (code.isNotEmpty && templateId.isNotEmpty && lineId.isNotEmpty) {
          curriculumLines[code] = (templateId: templateId, lineId: lineId);
        }
      }
      for (final s in parseCurriculumResponse(rows)) {
        byCode[s.code] = s;
        fromNetwork = true;
        fromCurriculum = true;
      }
    } catch (_) {}

    // 2. Fetch real TakenSubjects across all terms to overlay authoritative grades, status, and IDs.
    onProgress(const SubjectGraphSyncProgress(completed: 0, total: 0, stage: 'taken'));
    var takenComplete = true;
    try {
      final termsPayload = await getData('TakenSubjects/Terms');
      if (termsPayload is! List) takenComplete = false;
      final rawTerms = termsPayload is List ? termsPayload : const [];
      final sortedTerms = api.NeptunTermOrder.sortOldestFirst(rawTerms);
      for (int i = 0; i < sortedTerms.length; i++) {
        final term = sortedTerms[i];
        final termId = _str(term is Map ? term['value'] : term);
        if (termId.isEmpty) continue;
        final isLatest = i == sortedTerms.length - 1;
        final takenPayload = await getData(
          'TakenSubjects?request.termId=$termId&sortAndPage.firstRow=0&sortAndPage.lastRow=100',
        );
        if (takenPayload == null) takenComplete = false;
        final takenList = parseTakenSubjectsResponse(
          takenPayload,
          termId: termId,
          termOrder: i + 1,
          isLatestTerm: isLatest,
        );
        if (takenList.isNotEmpty) fromNetwork = true;
        for (final taken in takenList) {
          final existing = byCode[taken.code];
          if (existing == null) {
            byCode[taken.code] = taken;
          } else {
            // Preserve curriculum's recommended semester, but upgrade status/grade/IDs from real TakenSubjects.
            final upgradedStatus = taken.baseStatus == SubjectStatus.completed
                ? SubjectStatus.completed
                : (existing.baseStatus == SubjectStatus.completed
                    ? SubjectStatus.completed
                    // Once next term is listed this one is no longer "latest",
                    // which must not undo what the curriculum says is in progress.
                    : (existing.baseStatus == SubjectStatus.enrolled &&
                            taken.baseStatus == SubjectStatus.available &&
                            taken.grade != 1
                        ? SubjectStatus.enrolled
                        : taken.baseStatus));
            byCode[taken.code] = existing.copyWith(
              baseStatus: upgradedStatus,
              grade: taken.grade > 0 ? taken.grade : existing.grade,
              credits: taken.credits > 0 ? taken.credits : existing.credits,
              subjectId: taken.subjectId ?? existing.subjectId,
              termId: taken.termId ?? existing.termId,
              requirementType:
                  taken.requirementType.isNotEmpty ? taken.requirementType : existing.requirementType,
              rawPrerequisiteText: existing.rawPrerequisiteText.isNotEmpty
                  ? existing.rawPrerequisiteText
                  : taken.rawPrerequisiteText,
            );
          }
        }
      }
    } catch (_) {
      takenComplete = false;
    }

    final saved = await loadCached();

    // Part of this sync failed: what it could not see comes from the graph saved
    // earlier, with whatever did arrive laid over it, so it never freezes.
    if (saved != null && fromNetwork && !(fromCurriculum && takenComplete)) {
      for (final old in saved.subjects) {
        final fresh = byCode[old.code];
        if (fresh == null) {
          // Missing from a complete list means dropped, if it was in progress.
          byCode[old.code] = takenComplete && old.baseStatus == SubjectStatus.enrolled
              ? old.copyWith(baseStatus: SubjectStatus.available)
              : old;
          continue;
        }
        // Keep "in progress" when the term that would say so is missing, or once
        // a newer term is listed. A fail in a complete list does end it.
        final keepEnrolled = old.baseStatus == SubjectStatus.enrolled &&
            fresh.baseStatus != SubjectStatus.completed &&
            (!takenComplete || fresh.grade != 1);
        final status = old.baseStatus == SubjectStatus.completed
            ? SubjectStatus.completed
            : (keepEnrolled ? SubjectStatus.enrolled : fresh.baseStatus);
        // A fresh curriculum row is current; otherwise the saved one knows more.
        final base = fromCurriculum ? fresh : old;
        byCode[old.code] = base.copyWith(
          baseStatus: status,
          grade: fresh.grade > 0 ? fresh.grade : old.grade,
          credits: fresh.credits > 0 ? fresh.credits : old.credits,
          subjectId: fresh.subjectId ?? old.subjectId,
          termId: fresh.termId ?? old.termId,
        );
      }
      curriculumName ??= saved.curriculumName;
    }

    // 2b. Neither the curriculum nor TakenSubjects carries this term's results
    // (isCompleted stays false, no grade field), so a subject finished this term would
    // show as in progress. The cached markbook has them.
    if (byCode.isNotEmpty) {
      try {
        for (final m in await SubjectGraphLoader.loadCachedMarkbookSubjects()) {
          final existing = byCode[m.code];
          if (existing == null || m.baseStatus != SubjectStatus.completed) continue;
          byCode[m.code] = existing.copyWith(
            baseStatus: SubjectStatus.completed,
            grade: m.grade > 0 ? m.grade : existing.grade,
          );
        }
      } catch (_) {}
    }

    // Nothing answered. Legacy accounts never get network rows, so the saved
    // graph only wins when it holds more than the markbook can rebuild.
    if (saved != null && !fromNetwork) {
      final markbook = await SubjectGraphLoader.loadCachedMarkbookSubjects();
      if (saved.subjects.length > markbook.length ||
          saved.subjects.any((s) => s.prerequisites.isNotEmpty)) {
        return saved;
      }
    }

    // 3. Fallback to locally cached markbook subjects if offline or legacy Neptun API returned empty.
    if (byCode.isEmpty) {
      for (final s in await SubjectGraphLoader.loadCachedMarkbookSubjects()) {
        byCode[s.code] = s;
      }
    }

    // 4. Rate-limited batch fetch of `SubjectCourse/GetSubjectDetails` for courses missing prerequisites.
    final needsDetails = byCode.values
        .where((s) =>
            s.rawPrerequisiteText.isEmpty &&
            (s.subjectId?.isNotEmpty ?? false) &&
            (s.termId?.isNotEmpty ?? false))
        .toList();

    if (needsDetails.isNotEmpty) {
      var done = 0;
      onProgress(SubjectGraphSyncProgress(
        completed: 0,
        total: needsDetails.length,
        stage: 'details',
      ));

      for (int i = 0; i < needsDetails.length; i += maxConcurrentDetailRequests) {
        // Another account's or training's token must not answer the rest.
        if (dataGeneration != generation) break;
        final chunk = needsDetails.sublist(
          i,
          (i + maxConcurrentDetailRequests).clamp(0, needsDetails.length),
        );

        await Future.wait(chunk.map((subject) async {
          try {
            // Curriculum subjects: Neptun keeps prerequisites as rule expressions;
            // GetSubjectDetails.preRequirement is empty for them.
            final line = curriculumLines[subject.code];
            if (line != null) {
              final reqs = await getData(
                'SubjectCourse/GetGeneralRequirements?subjectId=${subject.subjectId}'
                '&curriculumTemplateId=${line.templateId}&curriculumTemplateLineId=${line.lineId}',
              );
              if (reqs == null) {
                final old = saved?.subjects.where((s) => s.code == subject.code).firstOrNull;
                if (old != null) {
                  byCode[subject.code] =
                      byCode[subject.code]!.copyWith(rawPrerequisiteText: old.rawPrerequisiteText);
                }
                return;
              }
              final text = NeptunRequirementExpression.prerequisiteTextFrom(reqs);
              if (text.isNotEmpty) {
                byCode[subject.code] = byCode[subject.code]!.copyWith(rawPrerequisiteText: text);
              }
              return;
            }
            final detailData = await getData(
              'SubjectCourse/GetSubjectDetails?subjectId=${subject.subjectId}&termId=${subject.termId}',
            );
            if (detailData is! Map) {
              final old = saved?.subjects.where((s) => s.code == subject.code).firstOrNull;
              if (old != null) {
                byCode[subject.code] = byCode[subject.code]!.copyWith(
                  rawPrerequisiteText: old.rawPrerequisiteText,
                  requirementType: old.requirementType,
                );
              }
            } else {
              final details = api.SubjectDetails.fromJson(Map<String, dynamic>.from(detailData));
              if (details.preRequirement.isNotEmpty || details.requirementType.isNotEmpty) {
                byCode[subject.code] = byCode[subject.code]!.copyWith(
                  rawPrerequisiteText: details.preRequirement.isNotEmpty
                      ? details.preRequirement
                      : byCode[subject.code]!.rawPrerequisiteText,
                  requirementType: details.requirementType.isNotEmpty
                      ? details.requirementType
                      : byCode[subject.code]!.requirementType,
                );
              }
            }
          } catch (_) {
          } finally {
            done++;
            onProgress(SubjectGraphSyncProgress(
              completed: done,
              total: needsDetails.length,
              stage: 'details',
            ));
          }
        }));

        if (i + maxConcurrentDetailRequests < needsDetails.length && delay > Duration.zero) {
          await Future<void>.delayed(delay);
        }
      }
    }

    // 5. Parse all raw prerequisite strings into structured strong/weak AND/OR edges.
    final lookup = PrerequisiteParser.buildLookupMap(byCode.values);
    final resolvedSubjects = byCode.values.map((s) {
      if (s.rawPrerequisiteText.isEmpty) return s;
      final parsed = PrerequisiteParser.parse(
        s.rawPrerequisiteText,
        codeByNormalizedKey: lookup,
        selfCode: s.code,
      );
      return s.copyWith(
        prerequisites: parsed.edges,
        hasUnparsedRules: parsed.hasUnparsedRules,
      );
    }).toList()
      ..sort((a, b) {
        final semCmp = GraphSubject.compareSemesters(a.recommendedSemester, b.recommendedSemester);
        return semCmp != 0 ? semCmp : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    if (resolvedSubjects.isNotEmpty) {
      // A modern account that got nothing back must not store the bare stub.
      if (dataGeneration == generation && (fromNetwork || !(storage.DataCache.getIsModernApi()))) await saveCache(resolvedSubjects, curriculumName: curriculumName);
      return SubjectGraphResult(
        subjects: resolvedSubjects,
        syncedAt: DateTime.now(),
        fromCache: false,
        curriculumName: curriculumName,
      );
    }

    // If sync failed completely (e.g. offline), return stale cache if available.
    final stale = await loadCached();
    if (stale != null) return stale;

    return const SubjectGraphResult(subjects: [], fromCache: false);
  }
}

/// Helper for reading cached markbook subjects and Demo Mode curriculum.
class SubjectGraphLoader {
  static Future<List<GraphSubject>> loadCachedMarkbookSubjects() async {
    final cachedSubjects = <api.Subject>[];
    try {
      final len = await storage.getInt('CachedMarkbookLength') ?? 0;
      for (int i = 0; i < len; i++) {
        final raw = await storage.getString('CachedMarkbook_$i');
        if (raw != null && raw.isNotEmpty) {
          cachedSubjects.add(api.Subject(false, 0, 'NULL', 0, 0, 0).fillWithExisting(raw));
        }
      }
    } catch (_) {}

    if (cachedSubjects.isEmpty) {
      return const [];
    }

    final byCode = <String, GraphSubject>{};
    for (int i = 0; i < cachedSubjects.length; i++) {
      final sub = cachedSubjects[i];
      if (sub.name == 'ERROR' || sub.name == 'NULL' || sub.name.trim().isEmpty) continue;
      final code = sub.code.trim().isNotEmpty
          ? sub.code.trim()
          : PrerequisiteParser.normalize(sub.name);
      if (code.isEmpty) continue;

      final status = sub.completed
          ? SubjectStatus.completed
          : (sub.failState == 0 ? SubjectStatus.enrolled : SubjectStatus.available);

      byCode[code] = GraphSubject(
        code: code,
        name: sub.name,
        credits: sub.credit,
        recommendedSemester: (i ~/ 5) + 1,
        baseStatus: status,
        grade: sub.grade,
        subjectId: sub.subjectId,
        termId: sub.termId,
        requirementType: sub.requirementType,
      );
    }

    return byCode.values.toList();
  }

  /// Demo Mode curriculum (used ONLY when logged into the built-in DEMO account).
  static List<GraphSubject> sampleCurriculum() {
    return const [
      // Semester 1
      GraphSubject(
        code: 'IP-ANA1',
        name: 'Analízis I.',
        credits: 6,
        recommendedSemester: 1,
        baseStatus: SubjectStatus.completed,
        grade: 5,
        rawPrerequisiteText: 'Nincs előkövetelmény',
      ),
      GraphSubject(
        code: 'IP-PROG',
        name: 'Programozás',
        credits: 6,
        recommendedSemester: 1,
        baseStatus: SubjectStatus.completed,
        grade: 5,
        rawPrerequisiteText: 'Nincs előkövetelmény',
      ),
      GraphSubject(
        code: 'IP-DMAT1',
        name: 'Diszkrét matematika I.',
        credits: 5,
        recommendedSemester: 1,
        baseStatus: SubjectStatus.completed,
        grade: 4,
        rawPrerequisiteText: 'Nincs előkövetelmény',
      ),
      GraphSubject(
        code: 'IP-SZAM',
        name: 'Számítógépes rendszerek',
        credits: 5,
        recommendedSemester: 1,
        baseStatus: SubjectStatus.completed,
        grade: 4,
        rawPrerequisiteText: 'Nincs előkövetelmény',
      ),

      // Semester 2
      GraphSubject(
        code: 'IP-ANA2',
        name: 'Analízis II.',
        credits: 6,
        recommendedSemester: 2,
        baseStatus: SubjectStatus.enrolled,
        prerequisites: [PrerequisiteEdge(prerequisiteCode: 'IP-ANA1')],
        rawPrerequisiteText: 'Analízis I. (erős)',
      ),
      GraphSubject(
        code: 'IP-OEP',
        name: 'Objektumelvű programozás',
        credits: 6,
        recommendedSemester: 2,
        baseStatus: SubjectStatus.completed,
        grade: 5,
        prerequisites: [PrerequisiteEdge(prerequisiteCode: 'IP-PROG')],
        rawPrerequisiteText: 'Programozás (erős)',
      ),
      GraphSubject(
        code: 'IP-ALGO1',
        name: 'Algoritmusok és adatszerkezetek I.',
        credits: 5,
        recommendedSemester: 2,
        baseStatus: SubjectStatus.enrolled,
        prerequisites: [
          PrerequisiteEdge(prerequisiteCode: 'IP-PROG'),
          PrerequisiteEdge(prerequisiteCode: 'IP-DMAT1'),
        ],
        rawPrerequisiteText: 'Programozás, Diszkrét matematika I.',
      ),
      GraphSubject(
        code: 'IP-WEB1',
        name: 'Webfejlesztés',
        credits: 4,
        recommendedSemester: 2,
        baseStatus: SubjectStatus.completed,
        grade: 5,
        prerequisites: [
          PrerequisiteEdge(
            prerequisiteCode: 'IP-PROG',
            strength: PrerequisiteStrength.weak,
          ),
        ],
        rawPrerequisiteText: 'Programozás (gyenge)',
      ),

      // Semester 3
      GraphSubject(
        code: 'IP-ALGO2',
        name: 'Algoritmusok és adatszerkezetek II.',
        credits: 5,
        recommendedSemester: 3,
        prerequisites: [PrerequisiteEdge(prerequisiteCode: 'IP-ALGO1')],
        rawPrerequisiteText: 'Algoritmusok és adatszerkezetek I. (erős)',
      ),
      GraphSubject(
        code: 'IP-DB1',
        name: 'Adatbázisok I.',
        credits: 5,
        recommendedSemester: 3,
        prerequisites: [
          PrerequisiteEdge(prerequisiteCode: 'IP-OEP'),
          PrerequisiteEdge(
            prerequisiteCode: 'IP-ALGO1',
            strength: PrerequisiteStrength.weak,
          ),
        ],
        rawPrerequisiteText: 'Objektumelvű programozás (erős), Algoritmusok I. (gyenge)',
      ),
      GraphSubject(
        code: 'IP-OPR',
        name: 'Operációs rendszerek',
        credits: 5,
        recommendedSemester: 3,
        prerequisites: [
          PrerequisiteEdge(prerequisiteCode: 'IP-SZAM'),
          PrerequisiteEdge(prerequisiteCode: 'IP-OEP'),
        ],
        rawPrerequisiteText: 'Számítógépes rendszerek, Objektumelvű programozás',
      ),
      GraphSubject(
        code: 'IP-VALSZ',
        name: 'Valószínűségszámítás',
        credits: 4,
        recommendedSemester: 3,
        prerequisites: [PrerequisiteEdge(prerequisiteCode: 'IP-ANA2')],
        rawPrerequisiteText: 'Analízis II. (erős)',
      ),

      // Semester 4
      GraphSubject(
        code: 'IP-SZOFT',
        name: 'Szoftvertechnológia',
        credits: 6,
        recommendedSemester: 4,
        prerequisites: [
          PrerequisiteEdge(prerequisiteCode: 'IP-OEP'),
          PrerequisiteEdge(prerequisiteCode: 'IP-DB1'),
        ],
        rawPrerequisiteText: 'Objektumelvű programozás, Adatbázisok I.',
      ),
      GraphSubject(
        code: 'IP-HALO',
        name: 'Számítógépes hálózatok',
        credits: 5,
        recommendedSemester: 4,
        prerequisites: [PrerequisiteEdge(prerequisiteCode: 'IP-OPR')],
        rawPrerequisiteText: 'Operációs rendszerek (erős)',
      ),
      GraphSubject(
        code: 'IP-MI',
        name: 'Mesterséges intelligencia',
        credits: 5,
        recommendedSemester: 4,
        prerequisites: [
          PrerequisiteEdge(prerequisiteCode: 'IP-ALGO2'),
          PrerequisiteEdge(
            prerequisiteCode: 'IP-VALSZ',
            strength: PrerequisiteStrength.weak,
          ),
        ],
        rawPrerequisiteText: 'Algoritmusok II. (erős), Valószínűségszámítás (gyenge)',
      ),

      // Semester 5
      GraphSubject(
        code: 'IP-SEC',
        name: 'IT Biztonság',
        credits: 4,
        recommendedSemester: 5,
        prerequisites: [
          PrerequisiteEdge(prerequisiteCode: 'IP-HALO', orGroup: 1),
          PrerequisiteEdge(prerequisiteCode: 'IP-OPR', orGroup: 1),
        ],
        rawPrerequisiteText: 'Számítógépes hálózatok VAGY Operációs rendszerek',
      ),
      GraphSubject(
        code: 'IP-ML',
        name: 'Gépi tanulás',
        credits: 5,
        recommendedSemester: 5,
        prerequisites: [
          PrerequisiteEdge(prerequisiteCode: 'IP-MI'),
          PrerequisiteEdge(prerequisiteCode: 'IP-VALSZ'),
        ],
        rawPrerequisiteText: 'Mesterséges intelligencia, Valószínűségszámítás',
      ),
      GraphSubject(
        code: 'IP-SZAKD',
        name: 'Szakdolgozat konzultáció',
        credits: 10,
        recommendedSemester: 6,
        prerequisites: [PrerequisiteEdge(prerequisiteCode: 'IP-SZOFT')],
        rawPrerequisiteText: 'Szoftvertechnológia + min. 120 teljesített kredit',
        hasUnparsedRules: true,
      ),
    ];
  }
}
