/// Pure logic behind the Payments "Timeline" view and the due-date reminders.
///
/// Sign convention: a positive [TimelineItem.amount] is money coming IN to the
/// student (scholarships), a negative one is money going OUT (fees). This is the
/// opposite of the legacy `CashinEntry.ammount`, hence [TimelineItem.fromCashin].
library;

import 'dart:convert';

enum TimelineKind {
  /// Scholarship / payout already transferred.
  received,

  /// Scholarship / payout that is scheduled but not yet transferred.
  scheduledIn,

  /// Fee that has been paid.
  paidFee,

  /// Fee that is still to be paid (has a deadline, maybe overdue).
  dueFee,
}

class TimelineItem {
  final String id;
  final String title;
  final int amount;
  final DateTime date;
  final TimelineKind kind;
  final String? term;

  /// False when Neptun named no date and [date] is only a placeholder.
  final bool hasDeadline;

  const TimelineItem({
    required this.id,
    required this.title,
    required this.amount,
    required this.date,
    required this.kind,
    this.term,
    this.hasDeadline = true,
  });

  bool get isIncoming => amount > 0;
  bool get isSettled =>
      kind == TimelineKind.received || kind == TimelineKind.paidFee;

  /// Unpaid outgoing item: this is what reminders are about.
  bool get isDue => kind == TimelineKind.dueFee;

  /// Legacy cashin data (`CashinEntry`): `ammount < 0` is a payout, positive is a
  /// fee; `dueDateMs == 0` means "no date known".
  static TimelineItem? fromCashin({
    required String id,
    required int ammount,
    required int dueDateMs,
    required String comment,
    required bool completed,
    required bool cancelled,
    required DateTime now,
  }) {
    if (cancelled) return null;
    final date =
        dueDateMs == 0 ? now : DateTime.fromMillisecondsSinceEpoch(dueDateMs);
    if (ammount < 0) {
      return TimelineItem(
          id: id,
          title: comment,
          amount: -ammount,
          date: date,
          kind: TimelineKind.received);
    }
    return TimelineItem(
        id: id,
        title: comment,
        amount: -ammount,
        date: date,
        hasDeadline: dueDateMs != 0,
        kind: completed ? TimelineKind.paidFee : TimelineKind.dueFee);
  }
}

dynamic _decode(dynamic raw) {
  if (raw is String) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }
  return raw;
}

List<Map<String, dynamic>> _rows(dynamic raw) {
  var data = _decode(raw);
  if (data is Map) {
    data = data['data'] ?? data['items'] ?? data['rows'];
  }
  if (data is! List) return const [];
  return [
    for (final e in data)
      if (e is Map) Map<String, dynamic>.from(e)
  ];
}

DateTime? _date(dynamic v) {
  if (v is! String || v.isEmpty) return null;
  final parsed = DateTime.tryParse(v);
  if (parsed == null) return null;
  return parsed.isUtc ? parsed.toLocal() : parsed;
}

int? _amount(dynamic v) {
  if (v is num) return v.round();
  if (v is String) return num.tryParse(v.replaceAll(' ', ''))?.round();
  return null;
}

String? _firstString(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is String && v.trim().isNotEmpty) return v.trim();
  }
  return null;
}

bool _reasonMatches(List<String> reasons, Set<String> words) =>
    reasons.any((r) => words.contains(r.toLowerCase().trim()));

const _doneReasons = {
  'teljesített',
  'completed',
  'fulfilled',
  'paid',
  'kifizetett',
  'kiutalva',
  'paid out',
  'transferred',
};
const _cancelledReasons = {
  'törölt',
  'érvénytelen',
  'sztornó',
  'sztornózott',
  'visszavont',
  'deleted',
  'cancelled',
  'canceled',
  'invalid',
  'voided',
  'revoked',
};

/// `Scholarship/GetScholarshipPayments` rows (see test for the real shape).
List<TimelineItem> parseScholarshipPayments(dynamic raw) {
  final out = <TimelineItem>[];
  for (final r in _rows(raw)) {
    final amount = _amount(r['amount']);
    final date = _date(r['bankDate']) ?? _date(r['latestExecutionDate']);
    if (amount == null || date == null) continue;
    final state = r['uiDisplayState'];
    final reasons = state is Map && state['reasons'] is List
        ? [for (final x in state['reasons'] as List) x.toString()]
        : <String>[];
    if (_reasonMatches(reasons, _cancelledReasons)) continue;
    final done = _reasonMatches(reasons, _doneReasons) ||
        (state is Map && state['type'] == 1);
    out.add(TimelineItem(
      id: (r['id'] ?? '${r['title']}|$date').toString(),
      title: _firstString(r, ['name', 'title']) ?? '',
      amount: amount.abs(),
      date: date,
      kind: done ? TimelineKind.received : TimelineKind.scheduledIn,
      term: r['termName'] is String ? r['termName'] as String : null,
    ));
  }
  return out;
}

/// `FinancialItem/GetItemsToBePayed` rows. The shape is not known for sure, so
/// every field is looked up under a few plausible names. Rows without a usable
/// amount are dropped; rows without a deadline are kept (dated "now").
List<TimelineItem> parseItemsToBePayed(dynamic raw, {required DateTime now}) {
  final out = <TimelineItem>[];
  for (final r in _rows(raw)) {
    final amount = _amount(r['amount'] ??
        r['value'] ??
        r['sum'] ??
        r['totalAmount'] ??
        r['remainingAmount']);
    if (amount == null || amount == 0) continue;
    DateTime? deadline;
    for (final k in const [
      'paymentDeadline',
      'deadline',
      'dueDate',
      'paymentDueDate',
      'latestPaymentDate',
      'latestExecutionDate',
    ]) {
      deadline = _date(r[k]);
      if (deadline != null) break;
    }
    final title = _firstString(r, ['name', 'title', 'description']) ?? '';
    out.add(TimelineItem(
      id: (r['id'] ?? '$title|$amount|$deadline').toString(),
      title: title,
      amount: -amount.abs(),
      date: deadline ?? now,
      hasDeadline: deadline != null,
      kind: TimelineKind.dueFee,
      // A cached Neptun web bundle calls this column "term" (unverified live).
      term: r['termName'] is String ? r['termName'] as String : (r['term'] is String ? r['term'] as String : null),
    ));
  }
  return out;
}

enum TimelineRowType { month, item, today }

class TimelineRow {
  final TimelineRowType type;
  final DateTime? month;
  final TimelineItem? item;
  const TimelineRow.month(DateTime this.month)
      : type = TimelineRowType.month,
        item = null;
  const TimelineRow.item(TimelineItem this.item)
      : type = TimelineRowType.item,
        month = null;
  const TimelineRow.today()
      : type = TimelineRowType.today,
        month = null,
        item = null;
}

class TimelineSummary {
  final String? term;
  final int received;

  /// Absolute amount of unpaid fees.
  final int due;
  const TimelineSummary(this.term, this.received, this.due);
}

class PaymentsTimeline {
  final List<TimelineRow> rows;
  final TimelineSummary summary;
  final bool hasItems;
  const PaymentsTimeline(this.rows, this.summary, this.hasItems);
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Merges everything into one list ordered newest/furthest-future first, grouped
/// by month, with a "today" marker between the future (date >= today) and the
/// past. Duplicate ids are collapsed (first wins).
PaymentsTimeline buildTimeline(Iterable<TimelineItem> input, DateTime now) {
  final seen = <String>{};
  final items = <TimelineItem>[];
  for (final i in input) {
    if (seen.add(i.id)) items.add(i);
  }
  items.sort((a, b) => b.date.compareTo(a.date));

  final today = _day(now);
  final rows = <TimelineRow>[];
  var markerPlaced = false;
  DateTime? lastMonth;
  for (final item in items) {
    final isFuture = !_day(item.date).isBefore(today);
    if (!isFuture && !markerPlaced) {
      rows.add(const TimelineRow.today());
      markerPlaced = true;
    }
    final month = DateTime(item.date.year, item.date.month);
    if (lastMonth != month) {
      rows.add(TimelineRow.month(month));
      lastMonth = month;
    }
    rows.add(TimelineRow.item(item));
  }
  if (!markerPlaced) rows.add(const TimelineRow.today());

  return PaymentsTimeline(rows, summarize(items), items.isNotEmpty);
}

/// "This term: +received, -due". The term is the latest term name found on any
/// item; items without a term count when they fall on or after the first dated
/// item of that term. With no term information at all, everything counts.
TimelineSummary summarize(List<TimelineItem> items) {
  String? term;
  for (final i in items) {
    final t = i.term;
    if (t != null && (term == null || t.compareTo(term) > 0)) term = t;
  }
  DateTime? start;
  if (term != null) {
    for (final i in items) {
      if (i.term == term && (start == null || i.date.isBefore(start))) {
        start = i.date;
      }
    }
  }
  var received = 0, due = 0;
  for (final i in items) {
    if (term != null) {
      if (i.term != null && i.term != term) continue;
      if (i.term == null && i.date.isBefore(_day(start!))) continue;
    }
    if (i.kind == TimelineKind.received) received += i.amount;
    if (i.kind == TimelineKind.dueFee) due += i.amount.abs();
  }
  return TimelineSummary(term, received, due);
}

class ReminderPlan {
  final String itemId;
  final String title;
  final int amount;
  final DateTime deadline;
  final int daysBefore;
  final DateTime when;
  const ReminderPlan(this.itemId, this.title, this.amount, this.deadline,
      this.daysBefore, this.when);
}

const reminderDaysBefore = [3, 0];
const reminderHour = 8;

/// Which reminders to schedule: for each unpaid outgoing item with a deadline,
/// one 3 days before and one the morning of the deadline (08:00), skipping
/// moments that are already in the past. Settled and incoming items never get one.
List<ReminderPlan> planReminders(Iterable<TimelineItem> items, DateTime now,
    {bool enabled = true}) {
  if (!enabled) return const [];
  final plans = <ReminderPlan>[];
  for (final i in items) {
    if (!i.isDue || !i.hasDeadline || i.amount >= 0) continue;
    final d = i.date;
    for (final before in reminderDaysBefore) {
      final when = DateTime(d.year, d.month, d.day - before, reminderHour);
      if (!when.isAfter(now)) continue;
      plans.add(ReminderPlan(i.id, i.title, i.amount.abs(), d, before, when));
    }
  }
  plans.sort((a, b) => a.when.compareTo(b.when));
  return plans;
}

String reminderTitle(bool hu) => hu ? 'Befizetési határidő' : 'Payment due';

String reminderBody(ReminderPlan p, bool hu) {
  final name = p.title.isEmpty ? '' : '${p.title}: ';
  final date =
      '${p.deadline.year}.${p.deadline.month.toString().padLeft(2, '0')}.'
      '${p.deadline.day.toString().padLeft(2, '0')}.';
  if (hu) {
    return p.daysBefore == 0
        ? '$name${p.amount} Ft – ma van a befizetési határidő!'
        : '$name${p.amount} Ft – ${p.daysBefore} nap múlva ($date) lejár a határidő.';
  }
  return p.daysBefore == 0
      ? '$name${p.amount} Ft – due today!'
      : '$name${p.amount} Ft – due in ${p.daysBefore} days ($date).';
}
