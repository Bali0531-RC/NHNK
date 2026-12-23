// The lists the payments, periods and messages tabs show, built from fetched
// entries. Pure functions of their input (plus "now"), so they are tested
// without a running home page.
import 'package:flutter/material.dart';

import '../../API/api_coms.dart' as api;
import '../../MailElements/mail_element_widget.dart';
import '../../MarkbookElements/markbook_element_widget.dart';
import '../../Misc/emojirich_text.dart';
import '../../PaymentsElements/payment_element_widget.dart';
import '../../PeriodsElements/periods_element_widget.dart';
import '../../colors.dart';
import '../../l10n/strings.g.dart';
import '../../language.dart';

bool get _hu => AppStrings.getCurrentLangCode() == 'hu';

/// A centred label between two lines, heading a group in a list.
class SectionDivider extends StatelessWidget {
  final String text;
  final bool warning;
  const SectionDivider(this.text, {super.key, this.warning = false});

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final base = warning ? theme.errorRed : theme.textColor;
    Widget line() => Expanded(
          child: Container(height: 2, margin: const EdgeInsets.symmetric(horizontal: 30), color: base.withValues(alpha: .3)),
        );
    return Row(children: [
      line(),
      Text(text,
          textAlign: TextAlign.center,
          style: TextStyle(color: base.withValues(alpha: .6), fontWeight: FontWeight.w600, fontSize: 14)),
      line(),
    ]);
  }
}

/// The big emoji line a tab shows when it has nothing at all.
class EmptyListMessage extends StatelessWidget {
  final String text;
  const EmptyListMessage(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = AppColors.getTheme().onPrimaryContainer;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 33),
      child: Center(
        child: EmojiRichText(
          text: text,
          defaultStyle: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 26.0),
          emojiStyle: TextStyle(color: color, fontSize: 26.0, fontFamily: 'Noto Color Emoji'),
        ),
      ),
    );
  }
}

String get loadFailedText =>
    _hu ? 'Nem sikerült betölteni. Húzd le az újrapróbáláshoz.' : 'Could not load. Pull down to retry.';

/// The calendar header's greeting for the hour of day.
String greetingFor(int hour, LanguagePack pack) {
  if (hour >= 2 && hour <= 6) return pack.topheader_calendar_greetMessage_1to6;
  if (hour >= 7 && hour <= 9) return pack.topheader_calendar_greetMessage_6to9;
  if (hour >= 10 && hour <= 13) return pack.topheader_calendar_greetMessage_9to13;
  if (hour >= 14 && hour <= 17) return pack.topheader_calendar_greetMessage_13to17;
  if (hour >= 18 && hour <= 21) return pack.topheader_calendar_greetMessage_17to21;
  return pack.topheader_calendar_greetMessage_21to1;
}

class PaymentsList {
  final List<Widget> widgets;

  /// What the student has paid in total (cancelled items are not money spent).
  final int spent;

  /// Unpaid items that still deserve a reminder: due later, or with no deadline.
  final List<api.CashinEntry> toRemind;
  const PaymentsList(this.widgets, this.spent, this.toRemind);
}

/// Unpaid items by due date, then payouts newest first.
PaymentsList buildPaymentsList(List<api.CashinEntry> entries, DateTime now, {bool failed = false}) {
  final sorted = [...entries]..sort((a, b) => a.dueDateMs.compareTo(b.dueDateMs));
  final nowMs = now.millisecondsSinceEpoch;
  final pending = <api.CashinEntry>[];
  final payouts = <api.CashinEntry>[];
  var spent = 0;
  for (final item in sorted) {
    if (item.isPayout) {
      if (!item.isCancelled) payouts.add(item);
    } else if (item.completed) {
      // "Törölt" counts as completed so it stops nagging, but a cancelled
      // transaction is not money the student ever spent.
      if (!item.isCancelled) spent += item.ammount;
    } else {
      pending.add(item);
    }
  }
  payouts.sort((a, b) => b.dueDateMs.compareTo(a.dueDateMs));

  Widget tile(api.CashinEntry e, {bool payout = false}) => PaymentElementWidget(
        ammount: e.ammount,
        dueDateMs: e.dueDateMs,
        ID: e.ID,
        name: e.comment,
        completed: payout || e.completed,
        status: e.statusLabel,
        isCancelled: e.isCancelled,
        isPayout: payout,
      );

  final widgets = <Widget>[for (final e in pending) tile(e)];
  if (payouts.isNotEmpty) {
    if (pending.isNotEmpty) widgets.add(const SizedBox(height: 8));
    widgets.add(SectionDivider(_hu ? 'Kifizetések / Ösztöndíjak' : 'Payouts / Scholarships'));
    widgets.addAll([for (final e in payouts) tile(e, payout: true)]);
  }
  if (widgets.isEmpty) widgets.add(EmptyListMessage(failed ? loadFailedText : AppStrings.getLanguagePack().paymentPage_Empty));

  final toRemind = [for (final e in pending) if (e.dueDateMs == 0 || e.dueDateMs > nowMs) e];
  return PaymentsList(widgets, spent, toRemind);
}

class PeriodsList {
  final List<Widget> widgets;

  /// Periods that have not started yet: they get a reminder.
  final List<api.PeriodEntry> upcoming;

  /// The term of the earliest period still running or ahead, or -1.
  final int currentSemester;
  final int activeCount, upcomingCount, overCount;
  const PeriodsList(this.widgets, this.upcoming, this.currentSemester,
      {required this.activeCount, required this.upcomingCount, required this.overCount});
}

/// Running periods, then upcoming ones, then the ones already over.
PeriodsList buildPeriodsList(List<api.PeriodEntry> entries, DateTime now, {bool failed = false}) {
  final pack = AppStrings.getLanguagePack();
  final nowMs = now.millisecondsSinceEpoch;
  final sorted = [...entries]..sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
  final active = sorted.where((p) => p.isActiveAt(nowMs)).toList();
  final upcoming = sorted.where((p) => !p.isActiveAt(nowMs) && p.endEpoch > nowMs).toList();
  // Expired cards show their end date, so they are ordered by it, latest first.
  final over = sorted.where((p) => !p.isActiveAt(nowMs) && p.endEpoch <= nowMs).toList()
    ..sort((a, b) => b.endEpoch.compareTo(a.endEpoch));

  String day(DateTime d) => api.Generic.formatDay(d);
  Widget tile(api.PeriodEntry p, {required bool expired}) {
    final start = DateTime.fromMillisecondsSinceEpoch(p.startEpoch);
    // endEpoch is the midnight after the last day.
    final end = DateTime.fromMillisecondsSinceEpoch(p.endEpoch - 1);
    return PeriodsElementWidget(
      displayName: api.Generic.capitalizePeriodText(p.name),
      formattedStartTime: day(start),
      formattedStartTimeYear: '${start.year}',
      formattedEndTime: day(end),
      formattedEndTimeYear: '${end.year}',
      isActive: p.isActiveAt(nowMs),
      periodType: p.type,
      startTime: p.startEpoch,
      endTime: p.endEpoch,
      expired: expired,
    );
  }

  final widgets = <Widget>[];
  void section(String title, List<api.PeriodEntry> items, {bool expired = false}) {
    if (items.isEmpty) return;
    widgets
      ..add(const SizedBox(height: 10))
      ..add(SectionDivider(title, warning: expired))
      ..addAll([for (final p in items) tile(p, expired: expired)]);
  }

  section(pack.topheader_periods_ActiveText, active);
  section(pack.topheader_periods_FutureText, upcoming);
  section(pack.topheader_periods_ExpiredText, over, expired: true);
  if (entries.isEmpty) widgets.add(EmptyListMessage(failed ? loadFailedText : pack.periodPage_Empty));

  final ahead = [...active, ...upcoming]..sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
  return PeriodsList(widgets, upcoming, ahead.isEmpty ? -1 : ahead.first.partofSemester,
      activeCount: active.length, upcomingCount: upcoming.length, overCount: over.length);
}

/// How the messages tab narrows and orders the list.
class MailFilter {
  /// Already folded with TextSearch.fold; empty matches everything.
  final String query;
  final bool Function(String text) matches;

  /// 0 all, 1 unread only, 2 read only.
  final int readState;

  /// Only messages from the last this many days; 0 for any date.
  final int lastDays;
  final bool oldestFirst;
  const MailFilter({this.query = '', required this.matches, this.readState = 0, this.lastDays = 0, this.oldestFirst = false});
}

/// The messages that pass [filter], in its order.
List<api.MailEntry> filterMails(List<api.MailEntry> entries, MailFilter filter, DateTime now) {
  final cutoff = filter.lastDays > 0 ? now.subtract(Duration(days: filter.lastDays)).millisecondsSinceEpoch : 0;
  final out = entries.where((m) {
    if (filter.query.isNotEmpty && !filter.matches(m.subject) && !filter.matches(m.senderName)) return false;
    if (filter.readState == 1 && m.isRead) return false;
    if (filter.readState == 2 && !m.isRead) return false;
    return m.sendDateMs >= cutoff;
  }).toList();
  out.sort((a, b) => filter.oldestFirst ? a.sendDateMs.compareTo(b.sendDateMs) : b.sendDateMs.compareTo(a.sendDateMs));
  return out;
}

/// The messages with a date heading before each day's first one.
List<Widget> buildMailList(List<api.MailEntry> entries, MailFilter filter, DateTime now,
    void Function(api.MailEntry entry, MailElementWidget tile) onOpened, {bool failed = false}) {
  if (entries.isEmpty) return [EmptyListMessage(failed ? loadFailedText : AppStrings.getLanguagePack().messagePage_Empty)];
  final shown = filterMails(entries, filter, now);
  if (shown.isEmpty) {
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
        child: Center(
          child: Text(
            _hu ? 'Nincs a szűrésnek megfelelő üzenet.' : 'No messages match the current filter.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 14),
          ),
        ),
      ),
    ];
  }
  final widgets = <Widget>[const SizedBox(height: 10)];
  DateTime? lastDay;
  for (final m in shown) {
    final sent = DateTime.fromMillisecondsSinceEpoch(m.sendDateMs);
    final day = DateTime(sent.year, sent.month, sent.day);
    if (day != lastDay) {
      lastDay = day;
      widgets.add(SectionDivider(api.Generic.formatDay(day, withYear: true)));
    }
    widgets.add(MailElementWidget(
      subject: m.subject,
      details: m.detail,
      sender: m.senderName,
      sendTime: m.sendDateMs,
      isRead: m.isRead,
      mailID: m.ID,
      callback: (tile) => onOpened(m, tile),
    ));
  }
  return widgets;
}

class MarkbookList {
  final List<Widget> widgets;
  final int totalCredits;

  /// Every subject is completed: the tab celebrates.
  final bool allDone;
  const MarkbookList(this.widgets, this.totalCredits, this.allDone);
}

/// Biggest subjects first; ties by name, so the order never shuffles between refreshes.
void sortSubjects(List<api.Subject> subjects) =>
    subjects.sort((a, b) => b.credit != a.credit ? b.credit.compareTo(a.credit) : a.name.compareTo(b.name));

/// Open subjects, then the completed ones under a heading. [onGhost] gets the
/// popup's result and the subject it was opened for (not an index: the list
/// may have been reloaded while the popup was open).
MarkbookList buildMarkbookList(List<api.Subject> subjects, Map<api.Subject, int> ghosts,
    void Function(int result, api.Subject subject) onGhost, {bool failed = false}) {
  final pack = AppStrings.getLanguagePack();
  if (subjects.isEmpty) return MarkbookList([EmptyListMessage(failed ? loadFailedText : pack.markbookPage_Empty)], 0, false);
  Widget tile(int i) {
    final s = subjects[i];
    return MarkbookElementWidget(
      name: s.name,
      credit: s.credit,
      completed: s.completed,
      grade: s.grade,
      isFailed: s.failState == 1,
      onPopupResult: (result, _) => onGhost(result, s),
      listIndex: i,
      ghostGrade: ghosts[s] ?? -1,
      subject: s,
    );
  }

  final open = [for (var i = 0; i < subjects.length; i++) if (!subjects[i].completed) i];
  final done = [for (var i = 0; i < subjects.length; i++) if (subjects[i].completed) i];
  final widgets = <Widget>[
    for (final i in open) tile(i),
    if (open.isNotEmpty && done.isNotEmpty) SectionDivider(pack.markbookPage_CompletedLine),
    for (final i in done) tile(i),
  ];
  final credits = subjects.fold<int>(0, (sum, s) => sum + s.credit);
  return MarkbookList(widgets, credits, open.isEmpty);
}
