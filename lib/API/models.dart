// The data the app reads from Neptun: terms, subjects, classes, payments,
// periods and messages. Both API clients produce these; the request code
// lives in api_coms.dart (REST) and legacy_client.dart (MobileService.svc).
import 'dart:convert' as conv;


import '../Misc/html_message_view.dart';
import '../language.dart';
import 'api_coms.dart' show Generic;

String _demoText(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

  class Term{
    int id;
    String termName;
  
    Term(this.id, this.termName);
  }

  /// One semester's subjects plus the figures every student actually cares about.
  class SemesterResult{
    final String termId;
    final String termName;
    final List<Subject> subjects;

    SemesterResult(this.termId, this.termName, this.subjects);

    /// Credit weighted average over graded subjects only. Pass/fail subjects carry
    /// no grade, so counting them would drag the number down for no reason.
    double get average{
      var points = 0.0;
      var credits = 0;
      for(final s in subjects){
        if(s.completed && s.grade >= 2){
          points += s.grade * s.credit;
          credits += s.credit;
        }
      }
      return credits == 0 ? 0 : points / credits;
    }

    /// Neptun's scholarship index: the same weighted sum divided by a fixed 30.
    double get averageOver30{
      var points = 0.0;
      for(final s in subjects){
        if(s.completed && s.grade >= 2) points += s.grade * s.credit;
      }
      return points / 30;
    }

    int get totalCredits => subjects.fold(0, (a, s) => a + s.credit);
    int get completedCredits => subjects.where((s) => s.completed).fold(0, (a, s) => a + s.credit);
    int get gradedCredits => subjects.where((s) => s.completed && s.grade >= 2).fold(0, (a, s) => a + s.credit);
    bool get hasGrades => gradedCredits > 0;

    /// Count of each grade 1..5, for the distribution chart.
    Map<int, int> get gradeDistribution{
      final out = <int, int>{for(var i = 1; i <= 5; i++) i: 0};
      for(final s in subjects){
        // A failed subject is not "completed", but its 1 belongs in the chart.
        if((s.completed || s.grade == 1) && s.grade >= 1 && s.grade <= 5){
          out[s.grade] = out[s.grade]! + 1;
        }
      }
      return out;
    }

    Map<String, dynamic> toJson() => {
      'termId': termId,
      'termName': termName,
      'subjects': subjects.map((s) => s.toString()).toList(),
    };

    factory SemesterResult.fromJson(Map<String, dynamic> json) => SemesterResult(
      json['termId'] ?? '',
      json['termName'] ?? '',
      (json['subjects'] as List<dynamic>? ?? [])
          .map((s) => Subject(false, 0, 'NULL', 0, 0, 0).fillWithExisting(s as String))
          .toList(),
    );
  }
  
  String _sanitizeCacheField(String value) =>
      value.replaceAll(RegExp(r'[\r\n]+'), ' ');

  class Subject{
    bool completed;
    int credit;
    int id;
    String name;
    int grade = 0;
    int failState = 0;
    /// The modern API's own ids, which detail and thematics requests need. Null for the old API.
    String? subjectId;
    String? termId;
    /// How the subject is assessed, as Neptun words it ("Vizsga", "Évközi jegy", ...).
    String requirementType;
    String code;
  
  
    Subject(this.completed, this.credit, this.name, this.id, this.grade, this.failState, {this.subjectId, this.termId, this.requirementType = '', this.code = ''});
  
    @override
    String toString() {
      return '$completed\n$credit\n$id\n${_sanitizeCacheField(name)}\n$grade\n$failState\n${_sanitizeCacheField(subjectId ?? "")}\n${_sanitizeCacheField(termId ?? "")}\n${_sanitizeCacheField(requirementType)}\n${_sanitizeCacheField(code)}';
    }
  
    Subject fillWithExisting(String existing){
      var data = existing.split('\n');
      if(data.length < 6){
        completed = false;
        credit = 0;
        id = 0;
        name = 'ERROR';
        grade = 0;
        failState = 1;
        return this;
      }
      completed = bool.tryParse(data[0]) ?? false;
      credit = int.tryParse(data[1]) ?? 0;
      id = int.tryParse(data[2]) ?? 0;
      name = data[3];
      grade = int.tryParse(data[4]) ?? 0;
      failState = int.tryParse(data[5]) ?? 0;
      if(data.length >= 10){
        subjectId = data[6].isEmpty ? null : data[6];
        termId = data[7].isEmpty ? null : data[7];
        requirementType = data[8];
        code = data[9];
      }
      return this;
    }
  }

  /// What GetSubjectDetails says about a subject, trimmed to what the app shows.
  class SubjectDetails{
    final String requirementType;
    final String resultType;
    final String teacher;
    final String department;
    final String preRequirement;
    final Map<String, int> hoursPerWeek;
    final Map<String, int> hoursPerTerm;
    final String description;
    final bool thematicsAvailable;

    const SubjectDetails({
      required this.requirementType,
      required this.resultType,
      required this.teacher,
      required this.department,
      required this.preRequirement,
      required this.hoursPerWeek,
      required this.hoursPerTerm,
      required this.description,
      required this.thematicsAvailable,
    });

    /// The description is stored as HTML, which a Text widget would show as raw tags
    /// or raw HTML entities (e.g. &aacute;, &#337;) if not stripped and decoded.
    static String plainText(String html){
      final stripped = html
          .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
          .replaceAll(RegExp(r'<(script|style)\b[\s\S]*?</\1>', caseSensitive: false), '')
          .replaceAll(RegExp(r'<\s*br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'</\s*(p|li|div|tr|h[1-6]|blockquote)\s*>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'<[^>]*>'), '');
      return HtmlMessageView.decodeEntities(stripped)
          .replaceAll(RegExp(r'\r\n?'), '\n')
          .replaceAll(RegExp(r'[ \t]+\n'), '\n')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
    }

    static Map<String, int> _hours(dynamic rows, String key){
      final out = <String, int>{};
      if(rows is List){
        for(final row in rows){
          if(row is Map && row['courseType'] != null && row[key] is int){
            out[row['courseType'].toString()] = row[key] as int;
          }
        }
      }
      return out;
    }

    factory SubjectDetails.fromJson(Map<String, dynamic> data){
      String text(String key) => (data[key] ?? '').toString().trim();
      return SubjectDetails(
        requirementType: text('requirementType'),
        resultType: ((data['subjectResult'] as Map?)?['typeName'] ?? '').toString().trim(),
        teacher: text('ownerPrintName'),
        department: text('interiorOrganization'),
        preRequirement: text('preRequirement'),
        hoursPerWeek: _hours(data['classesPerWeek'], 'classesPerWeek'),
        hoursPerTerm: _hours(data['classesPerTerm'], 'classesPerTerm'),
        description: plainText(text('description')),
        thematicsAvailable: data['downloadSubjectThematicsEnabled'] == true,
      );
    }
  }

  class ThematicsFile{
    final List<int> bytes;
    final String fileName;
    const ThematicsFile(this.bytes, this.fileName);
  }

  class Institute{
    late final String Name;
    late final String URL;
    late final List<String> Fallbacks;
  
    Institute(String name, String url, [List<String>? fallbacks]){
      Name = name;
      URL = url;
      Fallbacks = fallbacks ?? const [];
    }
  
    getUrl() => Uri.parse(URL);
  }
class CalendarEntry {
  late int startEpoch;
  late int endEpoch;
  late String location;
  late String title;

  late int eventType;

  late String subjectCode;
  late String teacher;
  late String? classInstanceId;
  late String? taskId;

  bool get isExam => eventType == 1;
  bool get isTask => eventType > 1;

  CalendarEntry(String start, String end, String loc, String rawTitle, bool oldIsExam) {
    startEpoch = int.parse(start);
    startEpoch = DateTime.fromMillisecondsSinceEpoch(startEpoch)
        .subtract(Duration(hours: (Generic.isDaylightSavings(DateTime.fromMillisecondsSinceEpoch(startEpoch)) ? 2 : 1)))
        .millisecondsSinceEpoch;

    endEpoch = int.parse(end);
    endEpoch = DateTime.fromMillisecondsSinceEpoch(endEpoch)
        .subtract(Duration(hours: (Generic.isDaylightSavings(DateTime.fromMillisecondsSinceEpoch(endEpoch)) ? 2 : 1)))
        .millisecondsSinceEpoch;

    location = loc;
    classInstanceId = null;
    eventType = oldIsExam ? 1 : 0;

    final regex = RegExp(r'\]([^(]+)\(');
    final match = regex.firstMatch(rawTitle);
    if (match != null) {
      title = match.group(1)!.replaceAll(']', '').replaceAll('(', '').replaceAll('\u0009', '').trim();
    } else {
      title = rawTitle;
    }

    final regex2 = RegExp(r'\(.*?\)');
    final match2 = regex2.firstMatch(rawTitle);
    subjectCode = match2 != null ? match2.group(0)!.replaceAll('(', '').replaceAll(')', '') : "-";

    var regex3 = RegExp(r'\(.*?\)(?=\s*\(.*?\)*$)');
    var match3 = regex3.firstMatch(rawTitle);
    if (match3 != null) {
      teacher = match3.group(0)!.trim().replaceAll('(', '').replaceAll(')', '');
    } else {
      teacher = "-";
    }
  }

  // MODERN API
  CalendarEntry.fromModern({
    required this.startEpoch,
    required this.endEpoch,
    required this.location,
    required this.title,
    required this.eventType,
    required this.subjectCode,
    required this.teacher,
    this.classInstanceId,
    this.taskId,
  });

  @override
  String toString() {
    return '$startEpoch\n$endEpoch\n${_sanitizeCacheField(location)}\n${_sanitizeCacheField(title)}\n$eventType\n${_sanitizeCacheField(teacher)}\n${_sanitizeCacheField(subjectCode)}\n${_sanitizeCacheField(classInstanceId ?? "")}\n${_sanitizeCacheField(taskId ?? "")}';
  }

  CalendarEntry fillWithExisting(String existing) {
    var data = existing.split('\n');
    if (data.isEmpty || data.length < 7) return this;

    startEpoch = int.tryParse(data[0]) ?? 0;
    endEpoch = int.tryParse(data[1]) ?? 0;
    location = data[2];
    title = data[3];

    if (data[4] == 'true') eventType = 1;
    else if (data[4] == 'false') eventType = 0;
    else eventType = int.tryParse(data[4]) ?? 0;

    teacher = data[5];
    subjectCode = data[6];

    if (data.length >= 8 && data[7].trim().isNotEmpty) {
      classInstanceId = data[7].trim();
    } else { classInstanceId = null; }

    if (data.length >= 9 && data[8].trim().isNotEmpty) {
      taskId = data[8].trim();
    } else { taskId = null; }

    return this;
  }
}

/// Chronological ordering helper for Neptun semester dropdowns.
///
/// Most institutions return `TakenSubjects/Terms` and `Periods/GetTerms` oldest
/// first, whereas some (such as BME) return them newest first. Sorting by the
/// parsed academic year and semester keeps `.last` anchored to the newest term.
class NeptunTermOrder {
  static final RegExp _termPattern = RegExp(
    r'(\d{4})\s*[/\-]\s*\d{2,4}\s*[/\-]\s*(\d+)',
  );

  /// Parses `YYYY/YY/S` (or `YYYY/YYYY/S`, `YYYY-YY-S`) into a sortable integer,
  /// returning `null` when [label] does not resemble an academic term.
  static int? sortKey(String? label) {
    if (label == null) return null;
    final match = _termPattern.firstMatch(label);
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final sem = int.tryParse(match.group(2)!);
    if (year == null || sem == null) return null;
    return year * 10 + sem;
  }

  /// Returns a new list ordered oldest-first while preserving the relative order
  /// of ties and unparseable items.
  static List<dynamic> sortOldestFirst(List<dynamic> rawTerms) {
    if (rawTerms.length < 2) return List<dynamic>.from(rawTerms);

    final indexed = <(int, dynamic, int?)>[];
    var parseableCount = 0;
    for (var i = 0; i < rawTerms.length; i++) {
      final item = rawTerms[i];
      final label = item is Map
          ? (item['text'] ?? item['value'])?.toString()
          : item?.toString();
      final key = sortKey(label);
      if (key != null) parseableCount++;
      indexed.add((i, item, key));
    }

    if (parseableCount < 2) return List<dynamic>.from(rawTerms);

    indexed.sort((a, b) {
      final ka = a.$3;
      final kb = b.$3;
      if (ka != null && kb != null) {
        final cmp = ka.compareTo(kb);
        if (cmp != 0) return cmp;
      } else if (ka == null && kb != null) {
        return -1;
      } else if (ka != null && kb == null) {
        return 1;
      }
      return a.$1.compareTo(b.$1);
    });

    return [for (final entry in indexed) entry.$2];
  }
}

class CashinEntry{
  static const Set<String> _cancelledStatuses = {
    'törölt',
    'érvénytelen',
    'érvénytelenített',
    'sztornó',
    'stornó',
    'sztornózott',
    'stornózott',
    'visszavont',
    'deleted',
    'cancelled',
    'canceled',
    'invalid',
    'void',
    'voided',
    'revoked',
    'storno',
    'gelöscht',
    'storniert',
    'ungültig',
    'widerrufen',
  };

  static const Set<String> _settledStatuses = {
    'teljesített',
    'pénzügyileg igazolt',
    'kifizetett',
    'kiutalva',
    'jóváhagyott',
    'completed',
    'fulfilled',
    'paid',
    'paid out',
    'transferred',
    'approved',
    'financially certified',
    'financially verified',
    'erfüllt',
    'erledigt',
    'bezahlt',
    'ausgezahlt',
    'überwiesen',
    'genehmigt',
    'finanziell bestätigt',
  };

  static bool isCancelledStatus(String raw) =>
      _cancelledStatuses.contains(raw.toLowerCase().trim());

  static bool isDoneStatus(String raw) {
    final s = raw.toLowerCase().trim();
    return _cancelledStatuses.contains(s) || _settledStatuses.contains(s);
  }

  late String ID;
  late int ammount;
  late int dueDateMs;
  late String comment;
  late bool completed = false;
  /// Kept verbatim so the card can say which kind of "done" this is. Collapsing it
  /// to a bool made a cancelled transaction look identical to a paid one.
  late String status;

  CashinEntry(this.ammount, this.dueDateMs, this.comment, this.ID, String completedStatus){
    status = completedStatus;
    completed = isDoneStatus(completedStatus);
  }

  /// University-to-student payouts (such as scholarships) arrive from the
  /// modern transactions endpoint with `sign == '-'` (`ammount < 0`).
  bool get isPayout => ammount < 0;

  bool get isCancelled => isCancelledStatus(status);

  /// Translates known Neptun status strings across HU/EN/DE for display while
  /// keeping unknown verbatim statuses intact.
  String get statusLabel{
    switch(status.toLowerCase().trim()){
      case 'aktív':
      case 'active':
      case 'aktiv':
        return _demoText('aktív', 'active');
      case 'teljesített':
      case 'completed':
      case 'fulfilled':
      case 'paid':
      case 'erfüllt':
      case 'erledigt':
      case 'bezahlt':
        return _demoText('teljesített', 'paid');
      case 'törölt':
      case 'deleted':
      case 'cancelled':
      case 'canceled':
      case 'gelöscht':
        return _demoText('törölt', 'cancelled');
      case 'érvénytelen':
      case 'invalid':
      case 'ungültig':
        return _demoText('érvénytelen', 'invalid');
      case 'érvénytelenített':
      case 'void':
      case 'voided':
        return _demoText('érvénytelenített', 'voided');
      case 'sztornó':
      case 'stornó':
      case 'sztornózott':
      case 'stornózott':
      case 'storno':
      case 'storniert':
        return _demoText('sztornózott', 'voided');
      case 'visszavont':
      case 'revoked':
      case 'widerrufen':
        return _demoText('visszavont', 'revoked');
      case 'pénzügyileg igazolt':
      case 'financially certified':
      case 'financially verified':
      case 'finanziell bestätigt':
        return _demoText('pénzügyileg igazolt', 'financially confirmed');
      case 'kifizetett':
      case 'paid out':
      case 'ausgezahlt':
        return _demoText('kifizetett', 'paid out');
      case 'kiutalva':
      case 'transferred':
      case 'überwiesen':
        return _demoText('kiutalva', 'transferred');
      case 'jóváhagyott':
      case 'approved':
      case 'genehmigt':
        return _demoText('jóváhagyott', 'approved');
      case 'utalás alatt':
        return _demoText('utalás alatt', 'in transfer');
      default:
        return status;
    }
  }

  @override
  String toString() {
    return '$ammount\n$dueDateMs\n${_sanitizeCacheField(comment)}\n$completed\n${_sanitizeCacheField(ID)}\n${_sanitizeCacheField(status)}';
  }

  CashinEntry fillWithExisting(String existing){
    var data = existing.split('\n');
    if(data.isEmpty || data.length < 5){
      return this;
    }
    ammount = int.tryParse(data[0]) ?? 0;
    dueDateMs = int.tryParse(data[1]) ?? 0;
    comment = data[2];
    completed = bool.tryParse(data[3]) ?? false;
    ID = data[4];
    // Caches written before the status was kept only have five fields.
    status = data.length > 5 ? data[5] : (completed ? 'Teljesített' : '');
    if (!completed && isDoneStatus(status)) completed = true;
    return this;
  }
}


  
  enum PeriodType{
    timetableRegistration,
    gradingTime,
    loginTime,
    pregivenGradingAccepting,
    timetableFinalization,
    coursesRegistration,
    nerdTime,
    examTime,
    signinTime,
    none
  }
  
  class PeriodEntry{
    late String name;
    late int startEpoch;
    late int endEpoch;
    late bool isActive;
    late int partofSemester;
    late PeriodType type;
  
    PeriodEntry(this.name, int startEpoch, int endEpoch, this.partofSemester){
      final startEp = DateTime.fromMillisecondsSinceEpoch(startEpoch);
      final correctedStartEpoch = DateTime(startEp.year, startEp.month, startEp.day);
      this.startEpoch = correctedStartEpoch.millisecondsSinceEpoch;
  
      // Last day counts too. The next calendar day, not 24 hours later: those
      // differ when the clock changes.
      final last = DateTime.fromMillisecondsSinceEpoch(endEpoch);
      final endEp = DateTime(last.year, last.month, last.day + 1, last.hour, last.minute);
      var correctedEndEpoch = DateTime(endEp.year, endEp.month, endEp.day);
      final isOverflowedByOneDay = endEp.add(Duration(minutes: 1)).hour == 1;
      if(isOverflowedByOneDay){
        correctedEndEpoch = correctedEndEpoch.subtract(Duration(days: 1));
      }
      this.endEpoch = correctedEndEpoch.millisecondsSinceEpoch;
  
  
      fillIsActiveStatus();
    }
  
    @override
    String toString() {
      return '${_sanitizeCacheField(name)}\n$startEpoch\n$endEpoch\n$partofSemester';
    }
  
    String getValue(){
      return '$startEpoch-$endEpoch';
    }
  
    PeriodEntry fillWithExisting(String existing){
      var data = existing.split('\n');
      if(data.isEmpty || data.length < 4){
        return this;
      }
      name = data[0];
      startEpoch = int.tryParse(data[1]) ?? 0;
      endEpoch = int.tryParse(data[2]) ?? 0;
      partofSemester = int.tryParse(data[3]) ?? 0;
      fillIsActiveStatus();
      return this;
    }
  
    bool isActiveAt(int epochMs) => startEpoch < epochMs && epochMs < endEpoch;

    void fillIsActiveStatus() {
      isActive = isActiveAt(DateTime.now().millisecondsSinceEpoch);
  
      switch (name.toLowerCase().trim()){
        case 'előzetes tárgyjelentkezés':
        case 'preliminary course registration':
          type = PeriodType.timetableRegistration;
          break;
        case 'jegybeírási időszak':
        case 'grade entry period':
          type = PeriodType.gradingTime;
          break;
        case 'bejelentkezési időszak':
        case 'enrolment period':
          type = PeriodType.loginTime;
          break;
        case 'megajánlott jegy beírási időszak':
        case 'offered grade entry period':
          type = PeriodType.pregivenGradingAccepting;
          break;
        case 'végleges tárgyjelentkezés':
        case 'final course registration':
          type = PeriodType.timetableFinalization;
          break;
        case 'kurzusjelentkezési időszak':
        case 'course registration period':
          type = PeriodType.coursesRegistration;
          break;
        case 'szorgalmi időszak':
        case 'teaching period':
          type = PeriodType.nerdTime;
          break;
        case 'vizsgajelentkezési időszak':
        case 'exam registration period':
          type = PeriodType.examTime;
          break;
        case 'beiratkozási időszak':
        case 'registration period':
          type = PeriodType.signinTime;
          break;
        default:
          type = PeriodType.none;
          break;
      }
    }
  }

  class MailEntry{
    String subject;
    String detail;
    String senderName;
    int sendDateMs;
    bool isRead;
    String ID;

    MailEntry(this.subject, this.detail, this.senderName, this.sendDateMs, this.isRead, this.ID);

    @override
    String toString() {
      return conv.jsonEncode([subject, detail, senderName, sendDateMs, isRead, ID]);
    }

    MailEntry fillWithExisting(String existing){
      final trimmed = existing.trimLeft();
      if (trimmed.startsWith('[')) {
        try {
          final decoded = conv.jsonDecode(existing);
          if (decoded is List && decoded.length >= 6) {
            subject = decoded[0]?.toString() ?? '';
            detail = decoded[1]?.toString() ?? '';
            senderName = decoded[2]?.toString() ?? '';
            sendDateMs = (decoded[3] is int)
                ? decoded[3] as int
                : int.tryParse(decoded[3]?.toString() ?? '0') ?? 0;
            isRead = decoded[4] == true || decoded[4]?.toString() == 'true';
            ID = decoded[5]?.toString() ?? '';
            return this;
          }
        } catch (_) {}
      }
      var data = existing.split('\u0000');
      if(data.isEmpty || data.length < 6){
        return this;
      }
      subject = data[0];
      detail = data[1];
      senderName = data[2];
      sendDateMs = int.parse(data[3]);
      isRead = bool.parse(data[4]);
      ID = data[5];
      return this;
    }
  }
