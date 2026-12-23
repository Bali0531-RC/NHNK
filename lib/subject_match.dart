import 'API/api_coms.dart' as api;
import 'semester_planner.dart' show PlannerCourse;
import 'storage.dart' show DataCache;

/// Finds a subject's classes in the timetable when the names differ: Neptun names
/// subjects in the session's language, the calendar export stays in Hungarian and
/// carries only the course code. A course the student is signed up for, on its
/// weekday and start time, identifies them in any language.
class SubjectSlots {
  static String _key(String code, int day, int minute) => '${code.trim().toUpperCase()}|$day|$minute';

  /// The weekly slots of the signed-up courses in a `GetSubjectsCourses` reply.
  static Set<String> signed(dynamic payload) {
    if (payload is! List) return {};
    final out = <String>{};
    for (final row in payload.whereType<Map>()) {
      if (row['isSigned'] != true) continue;
      final course = PlannerCourse.fromJson(row);
      if (course.code.isEmpty) continue;
      for (final slot in course.slots) {
        out.add(_key(course.code, slot.day, slot.start));
      }
    }
    return out;
  }

  /// What the timetable calls each of [subjects] of the current term, where that
  /// can be told. One request for the list and one per subject, spaced out.
  static Future<List<String>> timetableTitles(List<api.Subject> subjects) async {
    if (subjects.isEmpty || !DataCache.getIsModernApi() || (DataCache.getIsDemoAccount() ?? false)) {
      return [];
    }
    try {
      final terms = api.NeptunTermOrder.sortOldestFirst(
          (await api.NeptunModernClient.getData('TakenSubjects/Terms') as List?) ?? const []);
      if (terms.isEmpty) return [];
      final term = terms.last['value'].toString();
      final taken = await api.NeptunModernClient.getData(
          'TakenSubjects?request.termId=$term&sortAndPage.firstRow=0&sortAndPage.lastRow=50');
      if (taken is! List) return [];
      final ids = {
        for (final row in taken.whereType<Map>()) '${row['subjectCode']}': '${row['subjectId']}',
      };
      final entries = [...?await api.CalendarRequest.fetchFullTimetable()];
      final titles = <String>{};
      for (final subject in subjects) {
        final id = ids[subject.code];
        if (id == null) continue;
        final slots = signed(await api.NeptunModernClient.getData(
            'SubjectApplication/GetSubjectsCourses?subjectId=$id&termId=$term'));
        titles.addAll([for (final e in entries) if (holds(slots, e)) e.title]);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return titles.toList();
    } catch (_) {
      return [];
    }
  }

  static bool holds(Set<String> slots, api.CalendarEntry entry) {
    if (slots.isEmpty || entry.isExam || entry.isTask) return false;
    final start = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
    return slots.contains(_key(entry.subjectCode.split(' - ').last, start.weekday, start.hour * 60 + start.minute));
  }
}
