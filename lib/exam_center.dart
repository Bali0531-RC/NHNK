import 'dart:convert';
import 'dart:developer' as debug;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;
import 'language.dart';
import 'manual_exams.dart';
import 'notifications.dart';
import 'storage.dart' as storage;

// ---------------------------------------------------------------------------
// Parsing helpers. Neptun pads some names with tabs and sends numbers either as
// numbers or strings depending on the institute, so everything goes through here.
// ---------------------------------------------------------------------------

String _str(dynamic value) => value == null ? '' : value.toString().trim();

int? _int(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString().trim());
}

DateTime? _date(dynamic value) {
  final raw = _str(value);
  if (raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toLocal();
}

DateTime? _fromMs(dynamic value) {
  final ms = _int(value);
  return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
}

List<Map<String, dynamic>> _maps(dynamic value) {
  if (value is! List) return const [];
  return value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

bool _overlaps(DateTime aFrom, DateTime aTo, DateTime bFrom, DateTime bTo) =>
    aFrom.isBefore(bTo) && bFrom.isBefore(aTo);

DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

class ExamTerm {
  final String id;
  final String name;

  const ExamTerm(this.id, this.name);

  Map<String, dynamic> toJson() => {'value': id, 'text': name};

  factory ExamTerm.fromJson(Map<String, dynamic> json) =>
      ExamTerm(_str(json['value'] ?? json['id']), _str(json['text'] ?? json['name']));
}

/// One date offered for a subject (`ExamRegistration/GetExamsList` → `examList`).
class OfferedExam {
  final String examId;
  final String courseExamId;
  final String type;
  final DateTime? from;
  final DateTime? to;
  final String courseCode;
  final int strength;
  final int? maxStrength;
  final int waitingStrength;
  final String tutors;
  final String description;
  final String rooms;
  final bool registered;

  const OfferedExam({
    required this.examId,
    this.courseExamId = '',
    this.type = '',
    this.from,
    this.to,
    this.courseCode = '',
    this.strength = 0,
    this.maxStrength,
    this.waitingStrength = 0,
    this.tutors = '',
    this.description = '',
    this.rooms = '',
    this.registered = false,
  });

  /// A null or zero capacity means Neptun sets no limit.
  bool get isFull => maxStrength != null && maxStrength! > 0 && strength >= maxStrength!;

  bool isPast(DateTime now) => (to ?? from)?.isBefore(now) ?? false;

  String get seatsLabel => maxStrength == null || maxStrength == 0
      ? '$strength/∞'
      : '$strength/$maxStrength';

  /// `uiDisplayState` `{"type":1,"reasons":["Felvéve"]}` marks a date the student
  /// already took; `examSignin`/`examSignInId` say the same on some versions.
  static bool _isRegistered(Map<String, dynamic> json) {
    if (json['examSignin'] == true) return true;
    if (_str(json['examSignInId']).isNotEmpty) return true;
    final state = json['uiDisplayState'];
    if (state is Map) {
      final reasons = state['reasons'];
      if (reasons is List) {
        for (final reason in reasons) {
          final text = reason.toString().toLowerCase();
          if (text.contains('felvéve') || text.contains('registered') || text.contains('signed up')) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Neptun's own payload and the cache share this parser, so `registered` is kept
  /// as an explicit field in the cached form.
  /// Identifies a date across sign-ins, unlike [examId].
  String get watchKey => from == null
      ? examId
      : '${from!.millisecondsSinceEpoch}|$courseCode|$type';

  factory OfferedExam.fromJson(Map<String, dynamic> json) => OfferedExam(
        examId: _str(json['examId']),
        courseExamId: _str(json['courseExamId']),
        type: _str(json['examType']).isNotEmpty ? _str(json['examType']) : _str(json['courseExamType']),
        from: _date(json['fromDate']),
        to: _date(json['toDate']),
        courseCode: _str(json['courseCode']),
        strength: _int(json['strength']) ?? 0,
        maxStrength: _int(json['maxStrength']),
        waitingStrength: _int(json['waitingStrength']) ?? 0,
        tutors: _str(json['examTutors']),
        description: _str(json['description']),
        rooms: _str(json['examRooms']),
        registered: json['registered'] == true || _isRegistered(json),
      );

  Map<String, dynamic> toJson() => {
        'examId': examId,
        'courseExamId': courseExamId,
        'examType': type,
        'fromDate': from?.toIso8601String(),
        'toDate': to?.toIso8601String(),
        'courseCode': courseCode,
        'strength': strength,
        'maxStrength': maxStrength,
        'waitingStrength': waitingStrength,
        'examTutors': tutors,
        'description': description,
        'examRooms': rooms,
        'registered': registered,
      };
}

class ExamSubject {
  final String subjectId;
  final String subjectCode;
  final String subjectName;
  final List<OfferedExam> exams;

  const ExamSubject({
    required this.subjectId,
    required this.subjectCode,
    required this.subjectName,
    required this.exams,
  });

  /// Stable key for watches. Neptun's GUIDs change with every sign-in, so the code.
  String get key => subjectCode.isNotEmpty ? subjectCode : subjectId;

  factory ExamSubject.fromJson(Map<String, dynamic> json) {
    final exams = _maps(json['examList'])
        .map(OfferedExam.fromJson)
        .where((e) => e.examId.isNotEmpty || e.from != null)
        .toList()
      ..sort((a, b) => (a.from ?? DateTime(9999)).compareTo(b.from ?? DateTime(9999)));
    return ExamSubject(
      subjectId: _str(json['subjectId']),
      subjectCode: _str(json['subjectCode']),
      subjectName: _str(json['subjectName']),
      exams: exams,
    );
  }

  Map<String, dynamic> toJson() => {
        'subjectId': subjectId,
        'subjectCode': subjectCode,
        'subjectName': subjectName,
        'examList': exams.map((e) => e.toJson()).toList(),
      };
}

/// A date the student is signed up for (`ExamRegisteredExams/GetRegisteredExamsList`).
class RegisteredExam {
  final String examId;
  final String courseExamId;
  final String subjectCode;
  final String subjectName;
  final String type;
  final DateTime from;
  final DateTime to;
  final String rooms;
  final String tutors;
  final String description;
  final int strength;
  final int? maxStrength;
  final bool isWaiting;

  const RegisteredExam({
    required this.examId,
    this.courseExamId = '',
    required this.subjectCode,
    required this.subjectName,
    this.type = '',
    required this.from,
    required this.to,
    this.rooms = '',
    this.tutors = '',
    this.description = '',
    this.strength = 0,
    this.maxStrength,
    this.isWaiting = false,
  });

  static RegisteredExam? tryParse(Map<String, dynamic> json, String subjectCode, String subjectName) {
    final from = _date(json['fromDate']);
    if (from == null) return null;
    final to = _date(json['toDate']);
    return RegisteredExam(
      examId: _str(json['examId']),
      courseExamId: _str(json['courseExamId']),
      subjectCode: _str(json['subjectCode']).isNotEmpty ? _str(json['subjectCode']) : subjectCode,
      subjectName: _str(json['subjectName']).isNotEmpty ? _str(json['subjectName']) : subjectName,
      type: _str(json['examType']),
      from: from,
      // A missing or broken end gets a two-hour slot so clash detection still works.
      to: to != null && to.isAfter(from) ? to : from.add(const Duration(hours: 2)),
      rooms: _str(json['examRooms']),
      tutors: _str(json['examTutors']),
      description: _str(json['description']),
      strength: _int(json['strength'] ?? json['courseExamStrength']) ?? 0,
      maxStrength: _int(json['maxStrength'] ?? json['courseExamMaxStrength']),
      isWaiting: json['isWaiting'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'examId': examId,
        'courseExamId': courseExamId,
        'subjectCode': subjectCode,
        'subjectName': subjectName,
        'examType': type,
        'fromDate': from.toIso8601String(),
        'toDate': to.toIso8601String(),
        'examRooms': rooms,
        'examTutors': tutors,
        'description': description,
        'strength': strength,
        'maxStrength': maxStrength,
        'isWaiting': isWaiting,
      };
}

class ExamOverview {
  final int examsCount;
  final bool isThereNowExamPeriod;

  const ExamOverview({this.examsCount = 0, this.isThereNowExamPeriod = false});

  static ExamOverview? tryParse(dynamic json) {
    if (json is! Map) return null;
    return ExamOverview(
      examsCount: _int(json['examsCount']) ?? 0,
      isThereNowExamPeriod: json['isThereNowExamPeriod'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'examsCount': examsCount,
        'isThereNowExamPeriod': isThereNowExamPeriod,
      };
}

class ExamCenterData {
  final List<ExamTerm> terms;
  final String termId;
  final List<ExamSubject> subjects;
  final List<RegisteredExam> registered;
  final ExamOverview? overview;
  final DateTime fetchedAt;

  /// True when this came from the stored copy because Neptun could not be reached.
  final bool fromCache;

  /// Set when that half could not be loaded and nothing stored stands in for it,
  /// so an empty list must not read as "none".
  final bool offeredFailed, registeredFailed;

  const ExamCenterData({
    required this.terms,
    required this.termId,
    required this.subjects,
    required this.registered,
    this.overview,
    required this.fetchedAt,
    this.fromCache = false,
    this.offeredFailed = false,
    this.registeredFailed = false,
  });

  String get termName =>
      terms.firstWhere((t) => t.id == termId, orElse: () => ExamTerm(termId, '')).name;

  ExamCenterData copyWith({bool? fromCache}) => ExamCenterData(
        terms: terms,
        termId: termId,
        subjects: subjects,
        registered: registered,
        overview: overview,
        fetchedAt: fetchedAt,
        fromCache: fromCache ?? this.fromCache,
      );

  Map<String, dynamic> toJson() => {
        'terms': terms.map((t) => t.toJson()).toList(),
        'termId': termId,
        'subjects': subjects.map((s) => s.toJson()).toList(),
        'registered': registered.map((r) => r.toJson()).toList(),
        'overview': overview?.toJson(),
        'fetchedAt': fetchedAt.millisecondsSinceEpoch,
      };

  factory ExamCenterData.fromJson(Map<String, dynamic> json) => ExamCenterData(
        terms: _maps(json['terms']).map(ExamTerm.fromJson).toList(),
        termId: _str(json['termId']),
        subjects: _maps(json['subjects']).map(ExamSubject.fromJson).toList(),
        registered: _maps(json['registered'])
            .map((r) => RegisteredExam.tryParse(r, '', ''))
            .whereType<RegisteredExam>()
            .toList(),
        overview: ExamOverview.tryParse(json['overview']),
        fetchedAt: _fromMs(json['fetchedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      );
}

// ---------------------------------------------------------------------------
// Pure parsing of Neptun responses (unit tested against real shapes).
// ---------------------------------------------------------------------------

class ExamCenterParser {
  static List<ExamTerm> terms(dynamic data) =>
      _maps(data).map(ExamTerm.fromJson).where((t) => t.id.isNotEmpty).toList();

  /// Newest term first: names look like `2026/27/1`, which sort correctly as text.
  static ExamTerm? newestTerm(List<ExamTerm> terms) {
    if (terms.isEmpty) return null;
    final sorted = [...terms]..sort((a, b) => b.name.compareTo(a.name));
    return sorted.first;
  }

  static List<ExamSubject> subjects(dynamic data) =>
      _maps(data).map(ExamSubject.fromJson).toList();

  static List<RegisteredExam> registered(dynamic data) {
    final out = <RegisteredExam>[];
    for (final subject in _maps(data)) {
      final code = _str(subject['subjectCode']);
      final name = _str(subject['subjectName']);
      for (final exam in _maps(subject['registeredExamList'])) {
        final parsed = RegisteredExam.tryParse(exam, code, name);
        if (parsed != null) out.add(parsed);
      }
    }
    out.sort((a, b) => a.from.compareTo(b.from));
    return out;
  }

  /// Offered dates the student is on, even if the offered list did not flag them.
  static List<ExamSubject> markRegistered(List<ExamSubject> subjects, List<RegisteredExam> registered) {
    final ids = registered.map((r) => r.examId).where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) return subjects;
    return subjects
        .map((s) => ExamSubject(
              subjectId: s.subjectId,
              subjectCode: s.subjectCode,
              subjectName: s.subjectName,
              exams: s.exams
                  .map((e) => e.registered || !ids.contains(e.examId)
                      ? e
                      : OfferedExam.fromJson({...e.toJson(), 'registered': true}))
                  .toList(),
            ))
        .toList();
  }
}

// ---------------------------------------------------------------------------
// Clash and gap analysis.
// ---------------------------------------------------------------------------

class ExamClash {
  final String title;
  final DateTime from;
  final bool isManual;

  const ExamClash(this.title, this.from, {this.isManual = false});
}

class ExamAnalysis {
  /// A manual ZH only has a start time; assume it takes this long.
  static const Duration manualExamLength = Duration(minutes: 90);

  /// For every registered exam (by index in [registered]) what it overlaps with.
  static Map<int, List<ExamClash>> clashes(
    List<RegisteredExam> registered,
    List<ManualExam> manual,
  ) {
    final out = <int, List<ExamClash>>{};
    for (var i = 0; i < registered.length; i++) {
      final a = registered[i];
      for (var j = 0; j < registered.length; j++) {
        if (i == j) continue;
        final b = registered[j];
        if (_overlaps(a.from, a.to, b.from, b.to)) {
          out.putIfAbsent(i, () => []).add(ExamClash(b.subjectName, b.from));
        }
      }
      for (final m in manual) {
        final from = DateTime.fromMillisecondsSinceEpoch(m.dateMs);
        if (_overlaps(a.from, a.to, from, from.add(manualExamLength))) {
          out.putIfAbsent(i, () => []).add(ExamClash(m.title, from, isManual: true));
        }
      }
    }
    return out;
  }

  /// Free calendar days between an exam and the previous one ([registered] sorted).
  /// Index 0 has no predecessor and gets null; same-day exams get -1.
  static List<int?> gapsInDays(List<RegisteredExam> registered) {
    final out = <int?>[];
    for (var i = 0; i < registered.length; i++) {
      if (i == 0) {
        out.add(null);
        continue;
      }
      final days = _day(registered[i].from).difference(_day(registered[i - 1].from)).inDays;
      out.add(days == 0 ? -1 : days - 1);
    }
    return out;
  }

  /// Whole calendar days from [now] until [when] (0 = today).
  static int daysUntil(DateTime when, DateTime now) => _day(when).difference(_day(now)).inDays;
}

// ---------------------------------------------------------------------------
// Fetching and caching.
// ---------------------------------------------------------------------------

class ExamCenterApi {
  static const String cacheKey = 'ExamCenterCache_v1';
  static const int pageSize = 100;
  static const int _maxPages = 5;

  /// Overridable in tests; production goes through [api.NeptunModernClient.getData].
  @visibleForTesting
  static Future<dynamic> Function(String path) getData = api.NeptunModernClient.getData;

  static Future<List<Map<String, dynamic>>?> _paged(String endpoint, String termId) async {
    final out = <Map<String, dynamic>>[];
    var first = 0;
    for (var page = 0; page < _maxPages; page++) {
      final data = await getData(
          '$endpoint?request.termId=${Uri.encodeQueryComponent(termId)}&sortAndPage.firstRow=$first&sortAndPage.lastRow=${first + pageSize}');
      if (data == null) return page == 0 ? null : out;
      final rows = _maps(data);
      out.addAll(rows);
      if (rows.length < pageSize) break;
      first += rows.length;
    }
    return out;
  }

  /// Whether `lastRow` is inclusive is not documented, so a row may come back on
  /// two pages; keep the first of each.
  static List<Map<String, dynamic>> _dedupe(List<Map<String, dynamic>> rows, String Function(Map<String, dynamic>) key) {
    final seen = <String>{};
    return rows.where((r) {
      final k = key(r);
      return k.isEmpty || seen.add(k);
    }).toList();
  }

  static Future<List<ExamSubject>?> fetchOffered(String termId) async {
    final rows = await _paged('ExamRegistration/GetExamsList', termId);
    if (rows == null) return null;
    return ExamCenterParser.subjects(
        _dedupe(rows, (r) => '${_str(r['subjectId'])}|${_str(r['subjectCode'])}'));
  }

  static Future<List<RegisteredExam>?> fetchRegistered(String termId) async {
    final rows = await _paged('ExamRegisteredExams/GetRegisteredExamsList', termId);
    if (rows == null) return null;
    return ExamCenterParser.registered(_dedupe(rows, (r) => _str(r['subjectCode'])));
  }

  static Future<ExamCenterData?> readCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return ExamCenterData.fromJson(Map<String, dynamic>.from(decoded)).copyWith(fromCache: true);
    } catch (_) {
      return null;
    }
  }

  static Future<void> writeCache(ExamCenterData data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(cacheKey, jsonEncode(data.toJson()));
  }

  /// Fresh data for [termId] (or the newest term), falling back to the cached copy
  /// when Neptun does not answer. Null only when there is nothing at all to show.
  static Future<ExamCenterData?> load({String? termId, DateTime? now}) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return demoData(now ?? DateTime.now(), termId: termId);
    }
    final cached = await readCache();
    try {
      final terms = ExamCenterParser.terms(await getData('Exam/GetTerms'));
      final chosen = termId != null ? terms.where((t) => t.id == termId).firstOrNull : null;
      var term = chosen ?? ExamCenterParser.newestTerm(terms);
      if (term == null) return cached;

      var results = await Future.wait<dynamic>([
        fetchOffered(term.id),
        fetchRegistered(term.id),
        getData('ExamOverview/GetAvailableExamsCount').catchError((_) => null),
      ]);
      var offered = results[0] as List<ExamSubject>?;
      var registered = results[1] as List<RegisteredExam>?;
      // Next term can be listed while this one's exam period is still running.
      if (chosen == null && (offered?.isEmpty ?? false) && (registered?.isEmpty ?? false)) {
        final previous = ExamCenterParser.newestTerm(
            [for (final t in terms) if (t.id != term.id) t]);
        if (previous != null) {
          final olderOffered = await fetchOffered(previous.id);
          final olderRegistered = await fetchRegistered(previous.id);
          if ((olderOffered?.isNotEmpty ?? false) || (olderRegistered?.isNotEmpty ?? false)) {
            term = previous;
            offered = olderOffered;
            registered = olderRegistered;
          }
        }
      }
      if (offered == null && registered == null) return cached;

      // One failed request must not read as "nothing registered", and must not
      // replace a good cache with that.
      final complete = offered != null && registered != null;
      if (cached != null && cached.termId == term.id) {
        offered ??= cached.subjects;
        registered ??= cached.registered;
      }

      final data = ExamCenterData(
        offeredFailed: offered == null,
        registeredFailed: registered == null,
        terms: terms,
        termId: term.id,
        subjects: ExamCenterParser.markRegistered(offered ?? const [], registered ?? const []),
        registered: registered ?? const [],
        overview: ExamOverview.tryParse(results[2]),
        fetchedAt: now ?? DateTime.now(),
      );
      if (complete) {
        await writeCache(data);
        await ExamWatches.refreshSnapshots(term.id, data.subjects, now: now);
      }
      return data;
    } catch (error) {
      debug.log('Exam center fetch failed (${error.runtimeType})');
      return cached;
    }
  }

  /// Plausible numbers around [now] for the demo account.
  static ExamCenterData demoData(DateTime now, {String? termId}) {
    DateTime at(int days, int hour) => DateTime(now.year, now.month, now.day + days, hour);
    const terms = [ExamTerm('demo-term-2', '2026/27/1'), ExamTerm('demo-term-1', '2025/26/2')];
    final subjects = [
      ExamSubject(
        subjectId: 'demo-prog',
        subjectCode: 'DEMO-PROG1',
        subjectName: 'A programozás alapjai',
        exams: [
          OfferedExam(examId: 'demo-prog-1', type: 'Írásbeli', from: at(2, 10), to: at(2, 12), courseCode: 'V01',
              strength: 120, maxStrength: 120, waitingStrength: 4, tutors: 'Dr. Horváth Gábor',
              description: 'Zárthelyi teljesítése szükséges', rooms: 'I. ép. 101'),
          OfferedExam(examId: 'demo-prog-2', type: 'Írásbeli', from: at(9, 10), to: at(9, 12), courseCode: 'V01',
              strength: 87, maxStrength: 120, tutors: 'Dr. Horváth Gábor', registered: true, rooms: 'I. ép. 101'),
          OfferedExam(examId: 'demo-prog-3', type: 'Írásbeli', from: at(23, 8), to: at(23, 10), courseCode: 'V01',
              strength: 12, maxStrength: 120, tutors: 'Dr. Horváth Gábor'),
        ],
      ),
      ExamSubject(
        subjectId: 'demo-analizis',
        subjectCode: 'DEMO-AN1',
        subjectName: 'Analízis I.',
        exams: [
          OfferedExam(examId: 'demo-an-0', type: 'Írásbeli és szóbeli', from: at(-3, 8), to: at(-3, 13),
              strength: 40, maxStrength: 40, tutors: 'Dr. Szabó Béla'),
          OfferedExam(examId: 'demo-an-1', type: 'Írásbeli és szóbeli', from: at(5, 8), to: at(5, 13),
              strength: 36, maxStrength: 36, waitingStrength: 2, tutors: 'Dr. Szabó Béla, Dr. Kovács Eszter'),
          OfferedExam(examId: 'demo-an-2', type: 'Írásbeli és szóbeli', from: at(12, 8), to: at(12, 13),
              strength: 29, maxStrength: 36, tutors: 'Dr. Szabó Béla', registered: true, rooms: 'A.AL.A01'),
        ],
      ),
      ExamSubject(
        subjectId: 'demo-dimat',
        subjectCode: 'DEMO-DM1',
        subjectName: 'Diszkrét matematika',
        exams: [
          OfferedExam(examId: 'demo-dm-1', type: 'Szóbeli', from: at(14, 9), to: at(14, 14),
              strength: 8, maxStrength: null, tutors: 'Dr. Varga Zsolt', registered: true, rooms: 'B.204'),
          OfferedExam(examId: 'demo-dm-2', type: 'Szóbeli', from: at(19, 9), to: at(19, 14),
              strength: 3, maxStrength: null, tutors: 'Dr. Varga Zsolt'),
        ],
      ),
    ];
    final registered = <RegisteredExam>[
      for (final s in subjects)
        for (final e in s.exams.where((e) => e.registered))
          RegisteredExam(
            examId: e.examId,
            subjectCode: s.subjectCode,
            subjectName: s.subjectName,
            type: e.type,
            from: e.from!,
            to: e.to!,
            rooms: e.rooms,
            tutors: e.tutors,
            strength: e.strength,
            maxStrength: e.maxStrength,
          ),
    ]..sort((a, b) => a.from.compareTo(b.from));
    return ExamCenterData(
      terms: terms,
      termId: termId ?? terms.first.id,
      subjects: termId == null || termId == terms.first.id ? subjects : const [],
      registered: termId == null || termId == terms.first.id ? registered : const [],
      overview: const ExamOverview(examsCount: 8, isThereNowExamPeriod: true),
      fetchedAt: now,
    );
  }
}

// ---------------------------------------------------------------------------
// Seat and new-date watches.
// ---------------------------------------------------------------------------

enum ExamWatchKind { seat, newDate }

class ExamWatch {
  final ExamWatchKind kind;
  final String termId;
  /// "2026/27/1": what still names the term after signing in again.
  final String termName;
  final String subjectKey;
  final String subjectName;

  /// Seat watch only.
  final String examId;
  final DateTime? examFrom;

  /// Seat watch: whether the date was full at the last check, so a freed seat is
  /// announced once per full → free change.
  final bool lastFull;

  /// New-date watch: exam ids already known for the subject.
  final List<String> knownExamIds;

  const ExamWatch({
    required this.kind,
    required this.termId,
    this.termName = '',
    required this.subjectKey,
    required this.subjectName,
    this.examId = '',
    this.examFrom,
    this.lastFull = true,
    this.knownExamIds = const [],
  });

  String get id => kind == ExamWatchKind.seat ? 'seat|$subjectKey|$examId' : 'new|$subjectKey';

  ExamWatch copyWith({bool? lastFull, List<String>? knownExamIds, String? termId}) => ExamWatch(
        kind: kind,
        termId: termId ?? this.termId,
        termName: termName,
        subjectKey: subjectKey,
        subjectName: subjectName,
        examId: examId,
        examFrom: examFrom,
        lastFull: lastFull ?? this.lastFull,
        knownExamIds: knownExamIds ?? this.knownExamIds,
      );

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'termId': termId,
        'termName': termName,
        'subjectKey': subjectKey,
        'subjectName': subjectName,
        'examId': examId,
        'examFrom': examFrom?.millisecondsSinceEpoch,
        'lastFull': lastFull,
        'knownExamIds': knownExamIds,
      };

  factory ExamWatch.fromJson(Map<String, dynamic> json) => ExamWatch(
        kind: json['kind'] == ExamWatchKind.newDate.name ? ExamWatchKind.newDate : ExamWatchKind.seat,
        termId: _str(json['termId']),
        termName: _str(json['termName']),
        subjectKey: _str(json['subjectKey']),
        subjectName: _str(json['subjectName']),
        examId: _str(json['examId']),
        examFrom: _fromMs(json['examFrom']),
        lastFull: json['lastFull'] != false,
        knownExamIds: (json['knownExamIds'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      );
}

class ExamWatchEvent {
  final ExamWatch watch;

  /// The exam the event is about (the freed date, or the first new date).
  final OfferedExam exam;

  /// How many new dates appeared (new-date events only).
  final int count;

  const ExamWatchEvent(this.watch, this.exam, {this.count = 1});
}

class ExamWatchResult {
  final List<ExamWatch> watches;
  final List<ExamWatchEvent> events;

  const ExamWatchResult(this.watches, this.events);
}

class ExamWatches {
  static const String prefsKey = 'ExamWatches_v1';

  static Future<List<ExamWatch>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      // Watches saved under a Neptun GUID can never match again.
      final guid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-', caseSensitive: false);
      return _maps(decoded)
          .map(ExamWatch.fromJson)
          .where((w) => !guid.hasMatch(w.subjectKey) && !guid.hasMatch(w.examId))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<ExamWatch> watches) async {
    final prefs = await SharedPreferences.getInstance();
    if (watches.isEmpty) {
      await prefs.remove(prefsKey);
    } else {
      await prefs.setString(prefsKey, jsonEncode(watches.map((w) => w.toJson()).toList()));
    }
  }

  static Future<bool> hasAny() async => (await load()).isNotEmpty;

  static Future<void> add(ExamWatch watch) async {
    final watches = await load();
    watches.removeWhere((w) => w.id == watch.id);
    watches.add(watch);
    await save(watches);
  }

  static Future<void> remove(String id) async {
    final watches = await load();
    watches.removeWhere((w) => w.id == id);
    await save(watches);
  }

  static ExamWatch seatWatchFor(String termId, ExamSubject subject, OfferedExam exam, {String termName = ''}) => ExamWatch(
        kind: ExamWatchKind.seat,
        termId: termId,
        termName: termName,
        subjectKey: subject.key,
        subjectName: subject.subjectName,
        examId: exam.watchKey,
        examFrom: exam.from,
        lastFull: exam.isFull,
      );

  static ExamWatch newDateWatchFor(String termId, ExamSubject subject, {String termName = ''}) => ExamWatch(
        kind: ExamWatchKind.newDate,
        termId: termId,
        termName: termName,
        subjectKey: subject.key,
        subjectName: subject.subjectName,
        knownExamIds: subject.exams.map((e) => e.watchKey).where((id) => id.isNotEmpty).toList(),
      );

  /// Compares [watches] against a fresh offered list and returns the updated
  /// snapshots plus what to announce. Watches for other terms are left alone;
  /// seat watches for past dates, or for dates the student has since taken, go away.
  static ExamWatchResult evaluate(
    List<ExamWatch> watches,
    String termId,
    List<ExamSubject> subjects,
    DateTime now,
  ) {
    final updated = <ExamWatch>[];
    final events = <ExamWatchEvent>[];
    final bySubject = {for (final s in subjects) s.key: s};
    final byExam = <String, OfferedExam>{
      for (final s in subjects)
        for (final e in s.exams)
          if (e.watchKey.isNotEmpty) '${s.key}|${e.watchKey}': e,
    };

    for (final watch in watches) {
      if (watch.kind == ExamWatchKind.seat) {
        if (watch.examFrom != null && watch.examFrom!.isBefore(now)) continue;
        // Not by term: its id changes with every sign-in, and code and time are enough.
        final exam = byExam['${watch.subjectKey}|${watch.examId}'];
        if (exam == null) {
          // Missing from one answer is not proof it was cancelled; keep it until its date.
          updated.add(watch);
          continue;
        }
        if (exam.isPast(now) || exam.registered) continue;
        if (watch.lastFull && !exam.isFull) {
          events.add(ExamWatchEvent(watch, exam));
        }
        updated.add(watch.copyWith(lastFull: exam.isFull));
      } else {
        final subject = bySubject[watch.subjectKey];
        // Another term's list shares no date with the known ones: not news.
        if (subject == null ||
            (watch.termId != termId &&
                watch.knownExamIds.isNotEmpty &&
                !subject.exams.any((e) => watch.knownExamIds.contains(e.watchKey)))) {
          updated.add(watch);
          continue;
        }
        final known = watch.knownExamIds.toSet();
        final fresh = subject.exams
            .where((e) => e.watchKey.isNotEmpty && !known.contains(e.watchKey) && !e.isPast(now))
            .toList();
        if (fresh.isNotEmpty) {
          events.add(ExamWatchEvent(watch, fresh.first, count: fresh.length));
        }
        updated.add(watch.copyWith(
          knownExamIds: {...known, ...subject.exams.map((e) => e.watchKey).where((id) => id.isNotEmpty)}.toList(),
        ));
      }
    }
    return ExamWatchResult(updated, events);
  }

  /// Called after a foreground refresh: the user is looking at the numbers, so the
  /// snapshots move on without a notification.
  static Future<void> refreshSnapshots(String termId, List<ExamSubject> subjects, {DateTime? now}) async {
    final watches = await load();
    if (watches.isEmpty) return;
    final result = evaluate(watches, termId, subjects, now ?? DateTime.now());
    await save(result.watches);
  }

  static String _hm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  static String _md(DateTime d) =>
      '${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}.';

  /// Localised notification text for [event] (HU or EN, like the other background alerts).
  static (String, String) notificationText(ExamWatchEvent event, {required bool hu}) {
    final exam = event.exam;
    final when = exam.from == null ? '' : '${_md(exam.from!)} ${_hm(exam.from!)}';
    final name = event.watch.subjectName;
    if (event.watch.kind == ExamWatchKind.seat) {
      return hu
          ? ('Felszabadult egy vizsgahely', '$name — $when (${exam.seatsLabel}). Jelentkezz a Neptunban!')
          : ('An exam seat opened up', '$name — $when (${exam.seatsLabel}). Sign up in Neptun!');
    }
    if (event.count > 1) {
      return hu
          ? ('Új vizsgaidőpontok', '$name: ${event.count} új időpont, az első: $when')
          : ('New exam dates', '$name: ${event.count} new dates, first on $when');
    }
    return hu
        ? ('Új vizsgaidőpont', '$name: $when${exam.type.isEmpty ? '' : ' (${exam.type})'}')
        : ('New exam date', '$name: $when${exam.type.isEmpty ? '' : ' (${exam.type})'}');
  }

  /// One background pass: one offered-list request per watched term (normally one).
  /// Does nothing without watches. Returns false if a request failed.
  static Future<bool> runBackgroundCheck({
    DateTime? now,
    Future<void> Function(String title, String body)? notify,
  }) async {
    var watches = await load();
    if (watches.isEmpty) return true;
    final at = now ?? DateTime.now();
    final notifyFn = notify ?? AppNotifications.showNotification;
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    var ok = true;

    // Term ids end with the sign-in that issued them: look today's up by name.
    if (watches.any((w) => w.termName.isNotEmpty)) {
      try {
        final ids = {
          for (final t in ExamCenterParser.terms(await ExamCenterApi.getData('Exam/GetTerms'))) t.name: t.id,
        };
        await (await SharedPreferences.getInstance()).reload();
        watches = [
          for (final w in await load()) w.copyWith(termId: ids[w.termName]),
        ];
        await save(watches);
      } catch (_) {
        ok = false;
      }
    }

    for (final termId in watches.map((w) => w.termId).toSet()) {
      if (termId.isEmpty) continue;
      final offered = await ExamCenterApi.fetchOffered(termId);
      if (offered == null) {
        ok = false;
        continue;
      }
      // The offered list does not always flag dates the student is already on;
      // without this a freed seat was announced for an exam they had signed up for.
      final registered = await ExamCenterApi.fetchRegistered(termId);
      final subjects = ExamCenterParser.markRegistered(offered, registered ?? const []);
      // The app may have added or removed a watch while this was fetching.
      await (await SharedPreferences.getInstance()).reload();
      watches = await load();
      final result = evaluate(watches, termId, subjects, at);
      for (final event in result.events) {
        final (title, body) = notificationText(event, hu: hu);
        await notifyFn(title, body);
      }
      watches = result.watches;
      // Save after each term so a crash mid-loop cannot repeat a notification.
      await save(watches);
    }
    await (await SharedPreferences.getInstance()).reload();
    watches = await load();
    // Seat watches for past dates go even when nothing was fetched.
    final pruned = watches
        .where((w) => w.kind != ExamWatchKind.seat || w.examFrom == null || !w.examFrom!.isBefore(at))
        .toList();
    if (pruned.length != watches.length) await save(pruned);
    return ok;
  }
}
