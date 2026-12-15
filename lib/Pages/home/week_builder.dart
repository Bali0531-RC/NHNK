// Lays out one week of the timetable: each day's exams, then its classes with
// break markers between them. Pure, so the numbering rules are tested directly.
import 'package:flutter/material.dart';

import '../../API/api_coms.dart' as api;
import '../../TimetableElements/timetable_element_widget.dart';
import '../../colors.dart';
import '../../language.dart';

/// A gap at least this long between two classes gets a marker.
const int breakMarkerMinutes = 15;

class WeekLayout {
  /// Monday first; seven lists.
  final List<List<Widget>> days;

  /// Today's visible classes, when the week shown is the current one.
  final List<api.CalendarEntry> today;
  const WeekLayout(this.days, this.today);
}

/// The number shown on each entry, per day: exams count among themselves, and
/// classes that start at the same time share a number.
Map<api.CalendarEntry, int> entryNumbers(Iterable<api.CalendarEntry> entries) {
  final out = Map<api.CalendarEntry, int>.identity();
  final byDay = <(int, bool), List<api.CalendarEntry>>{};
  for (final e in entries) {
    final day = DateTime.fromMillisecondsSinceEpoch(e.startEpoch).weekday;
    byDay.putIfAbsent((day, e.isExam), () => []).add(e);
  }
  for (final list in byDay.values) {
    list.sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
    var n = 0;
    int? lastStart;
    for (final e in list) {
      if (e.isExam || e.startEpoch != lastStart) n++;
      lastStart = e.startEpoch;
      out[e] = n;
    }
  }
  return out;
}

WeekLayout buildWeek(
  List<api.CalendarEntry> entries, {
  required DateTime now,
  required bool isCurrentWeek,
  required bool Function(api.CalendarEntry) isHidden,
  required int Function(api.CalendarEntry) effectiveEndMs,
}) {
  final days = List.generate(7, (_) => <Widget>[]);
  final today = <api.CalendarEntry>[];
  final shown = [for (final e in entries) if (e.isExam || !isHidden(e)) e]
    ..sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
  final numbers = entryNumbers(shown);
  final nowMs = now.millisecondsSinceEpoch;
  int dayOf(api.CalendarEntry e) => DateTime.fromMillisecondsSinceEpoch(e.startEpoch).weekday;

  for (final exam in shown.where((e) => e.isExam)) {
    days[dayOf(exam) - 1].add(TimetableElementWidget(entry: exam, position: numbers[exam]!, isCurrent: false));
  }

  final lastEnd = <int, int>{};
  for (final c in shown.where((e) => !e.isExam)) {
    final day = dayOf(c);
    final end = effectiveEndMs(c);
    if (isCurrentWeek && day == now.weekday) today.add(c);
    if (!c.isTask) {
      final previous = lastEnd[day];
      if (previous != null) {
        final gap = (c.startEpoch - previous) ~/ 60000;
        if (gap >= breakMarkerMinutes) days[day - 1].add(BreakMarker(gap));
      }
      if (end > (previous ?? 0)) lastEnd[day] = end;
    }
    final isCurrent = isCurrentWeek && day == now.weekday && nowMs >= c.startEpoch && nowMs <= end;
    days[day - 1].add(TimetableElementWidget(entry: c, position: numbers[c]!, isCurrent: isCurrent));
  }
  return WeekLayout(days, today);
}

/// "1 óra 20 perc szünet" between two classes.
class BreakMarker extends StatelessWidget {
  final int minutes;
  const BreakMarker(this.minutes, {super.key});

  static String label(int minutes, {required bool hu}) {
    final h = minutes ~/ 60, m = minutes % 60;
    if (hu) return [if (h > 0) '$h óra', if (m > 0 || h == 0) '$m perc', 'szünet'].join(' ');
    return '${[if (h > 0) '${h}h', if (m > 0 || h == 0) '${m}m'].join(' ')} break';
  }

  @override
  Widget build(BuildContext context) {
    final line = Expanded(child: Divider(color: AppColors.getTheme().textColor.withValues(alpha: 0.1)));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 2),
      child: Row(children: [
        line,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(label(minutes, hu: AppStrings.getCurrentLangCode() == 'hu'),
              style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 11.5, fontWeight: FontWeight.w600)),
        ),
        line,
      ]),
    );
  }
}
