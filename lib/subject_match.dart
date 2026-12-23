import 'API/api_coms.dart' as api;
import 'semester_planner.dart' show PlannerCourse;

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

  static bool holds(Set<String> slots, api.CalendarEntry entry) {
    if (slots.isEmpty || entry.isExam || entry.isTask) return false;
    final start = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
    return slots.contains(_key(entry.subjectCode, start.weekday, start.hour * 60 + start.minute));
  }
}
