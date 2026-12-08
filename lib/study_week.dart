/// Study week numbering from Neptun's own period list, shared logic with the iOS app
/// (`ios-app/src/neptun/data.ts`, `studyWeeks` / `firstStudyWeekMs`).
///
/// Week 1 is the Monday of the week the study period ("Szorgalmi időszak") starts in;
/// a study period starting on a weekend belongs to the following week. Only when an
/// institute publishes no study period does it fall back to the old registration-based
/// guess. Pure Dart so it is unit tested without Flutter.
class StudyPeriod {
  final String name;
  final DateTime start;
  final DateTime end;
  const StudyPeriod(this.name, this.start, this.end);
}

class StudyWeek {
  static final RegExp _study = RegExp(
      r'szorgalmi időszak|study period|teaching period|term time|lecture period|vorlesungszeit');
  static final RegExp _finalRegistration = RegExp(
      r'végleges tárgyjelentkezés|final (subject|course) registration|endgültige (fach|kurs)anmeldung');
  static final RegExp _registration =
      RegExp(r'bejelentkezési időszak|registration period|anmeldezeitraum');

  /// Local midnight of the Monday of [d]'s week, plus [extraWeeks] weeks.
  static DateTime mondayOf(DateTime d, {int extraWeeks = 0}) =>
      DateTime(d.year, d.month, d.day - (d.weekday - DateTime.monday) + extraWeeks * 7);

  /// Whole calendar days from [a] to [b], ignoring time of day. Done on UTC dates so a
  /// daylight-saving change in between cannot turn 7 days into 6 days and 23 hours,
  /// which used to show the previous week number on Mondays after the March change.
  static int daysBetween(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  static StudyPeriod? _latestStarted(List<StudyPeriod> periods, RegExp re, DateTime now) {
    StudyPeriod? best;
    for (final p in periods) {
      if (!re.hasMatch(p.name.toLowerCase())) continue;
      if (p.start.isAfter(now)) continue;
      if (best == null || p.start.isAfter(best.start)) best = p;
    }
    return best;
  }

  /// Monday of study week 1 for the semester [now] is in, or null when the periods
  /// give nothing to go on.
  static DateTime? firstStudyMonday(List<StudyPeriod> periods, DateTime now) {
    final study = _latestStarted(periods, _study, now);
    if (study != null) {
      final weekend = study.start.weekday == DateTime.saturday || study.start.weekday == DateTime.sunday;
      final first = mondayOf(study.start, extraWeeks: weekend ? 1 : 0);
      final weeks = daysBetween(first, mondayOf(study.end)) ~/ 7 + 1;
      // Same sanity window as iOS: anything else is not a semester's teaching period.
      if (weeks >= 8 && weeks <= 20) return first;
    }
    final fin = _latestStarted(periods, _finalRegistration, now);
    if (fin != null) return mondayOf(fin.end);
    final reg = _latestStarted(periods, _registration, now);
    if (reg != null) return mondayOf(reg.end, extraWeeks: 1);
    return null;
  }

  /// Study week number of the week containing [day], counting [firstMonday] as week 1.
  /// Kept in 1..52 like before, so paging far forward or back wraps around.
  static int weekNumber(DateTime firstMonday, DateTime day) {
    final weeks = daysBetween(mondayOf(firstMonday), mondayOf(day)) ~/ 7;
    return wrap(weeks + 1);
  }

  static int wrap(int week) => ((week - 1) % 52 + 52) % 52 + 1;
}
