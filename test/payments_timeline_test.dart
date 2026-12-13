import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/payments_timeline.dart';

const _scholarships = '''
[
 {"id":"d317a","name":"MIK kari ösztöndíj - 2026. november","title":"KÖD_MIK_EGYÉB_013_18",
  "amount":30000.0,"currencyName":"HUF","latestExecutionDate":"2026-11-05T23:59:59",
  "termName":"2026/27/1","bankDate":"2026-11-05T00:00:00","titleType":"egyéb",
  "uiDisplayState":{"type":1,"reasons":["Teljesített"]}},
 {"id":"d317b","name":"MIK kari ösztöndíj - 2026. december","title":"KÖD_MIK_EGYÉB_013_19",
  "amount":30000.0,"currencyName":"HUF","latestExecutionDate":"2026-12-18T23:59:59",
  "termName":"2026/27/1","bankDate":null,
  "uiDisplayState":{"type":0,"reasons":["Utalás alatt"]}},
 {"id":"d317c","name":"Old","amount":10000,"termName":"2025/26/2",
  "bankDate":"2026-05-05T00:00:00","uiDisplayState":{"type":1,"reasons":["Teljesített"]}},
 {"id":"d317d","name":"Cancelled","amount":5000,"termName":"2026/27/1",
  "bankDate":"2026-10-05T00:00:00","uiDisplayState":{"type":2,"reasons":["Törölt"]}}
]''';

void main() {
  final now = DateTime(2026, 12, 13, 12);

  group('parsing', () {
    test('scholarships: received vs scheduled, cancelled dropped', () {
      final items = parseScholarshipPayments(_scholarships);
      expect(items.map((e) => e.id), ['d317a', 'd317b', 'd317c']);
      expect(items[0].kind, TimelineKind.received);
      expect(items[0].amount, 30000);
      expect(items[0].date, DateTime(2026, 11, 5));
      // no bankDate -> falls back to latestExecutionDate
      expect(items[1].kind, TimelineKind.scheduledIn);
      expect(items[1].date.day, 18);
      expect(items[0].term, '2026/27/1');
    });

    test('items to be paid: tolerant of field names and wrappers', () {
      final a = parseItemsToBePayed(
          '{"data":[{"id":"x1","name":"Térítési díj","amount":"45 000","deadline":"2026-12-20T00:00:00"}]}',
          now: now);
      expect(a.single.amount, -45000);
      expect(a.single.date, DateTime(2026, 12, 20));
      expect(a.single.isDue, isTrue);

      final b = parseItemsToBePayed([
        {'title': 'Fee', 'value': 1000, 'dueDate': '2026-12-30T10:00:00'},
        {'title': 'no amount'},
        'junk',
      ], now: now);
      expect(b.length, 1);
      expect(b.single.date.day, 30);

      expect(parseItemsToBePayed([], now: now), isEmpty);
      expect(parseItemsToBePayed(null, now: now), isEmpty);
      expect(parseItemsToBePayed('not json', now: now), isEmpty);
    });

    test('cashin conversion flips the sign convention', () {
      TimelineItem? c(int amount, bool done, {bool cancelled = false}) =>
          TimelineItem.fromCashin(
              id: 'i',
              ammount: amount,
              dueDateMs: 0,
              comment: 'c',
              completed: done,
              cancelled: cancelled,
              now: now);
      expect(c(-42000, true)!.kind, TimelineKind.received);
      expect(c(-42000, true)!.amount, 42000);
      expect(c(4500, true)!.kind, TimelineKind.paidFee);
      expect(c(4500, false)!.kind, TimelineKind.dueFee);
      expect(c(4500, false)!.amount, -4500);
      expect(c(4500, true, cancelled: true), isNull);
    });
  });

  group('timeline', () {
    final due = TimelineItem(
        id: 'due',
        title: 'Fee',
        amount: -45000,
        date: DateTime(2027, 1, 10),
        kind: TimelineKind.dueFee,
        term: '2026/27/1');
    final paid = TimelineItem(
        id: 'paid',
        title: 'Paid fee',
        amount: -6000,
        date: DateTime(2026, 11, 20),
        kind: TimelineKind.paidFee);

    test('merges, orders newest first, groups by month, marks today', () {
      final t = buildTimeline(
          [...parseScholarshipPayments(_scholarships), due, paid], now);
      final desc = [
        for (final r in t.rows)
          switch (r.type) {
            TimelineRowType.month => 'M${r.month!.year}-${r.month!.month}',
            TimelineRowType.today => 'TODAY',
            TimelineRowType.item => r.item!.id,
          }
      ];
      expect(desc, [
        'M2027-1', 'due',
        'M2026-12', 'd317b',
        'TODAY',
        'M2026-11', 'paid', 'd317a',
        'M2026-5', 'd317c',
      ]);
    });

    test('today marker present with only past or only future items', () {
      final past = buildTimeline([paid], now);
      expect(past.rows.first.type, TimelineRowType.today);
      final future = buildTimeline([due], now);
      expect(future.rows.last.type, TimelineRowType.today);
      final empty = buildTimeline([], now);
      expect(empty.hasItems, isFalse);
      expect(empty.rows.single.type, TimelineRowType.today);
    });

    test('an item dated today sits above the marker', () {
      final t = buildTimeline([
        TimelineItem(
            id: 't',
            title: '',
            amount: -1,
            date: DateTime(2026, 12, 13, 0),
            kind: TimelineKind.dueFee)
      ], now);
      expect(t.rows.map((r) => r.type).toList(),
          [TimelineRowType.month, TimelineRowType.item, TimelineRowType.today]);
    });

    test('duplicate ids collapse', () {
      final t = buildTimeline([due, due], now);
      expect(t.rows.where((r) => r.type == TimelineRowType.item).length, 1);
    });

    test('term summary: current term only, received and due', () {
      final t = buildTimeline(
          [...parseScholarshipPayments(_scholarships), due, paid], now);
      expect(t.summary.term, '2026/27/1');
      expect(t.summary.received, 30000); // d317a only; d317b scheduled, d317c old term
      expect(t.summary.due, 45000);
    });

    test('summary without terms counts everything', () {
      final s = summarize([
        TimelineItem(
            id: 'a',
            title: '',
            amount: 100,
            date: now,
            kind: TimelineKind.received),
        TimelineItem(
            id: 'b',
            title: '',
            amount: -40,
            date: now,
            kind: TimelineKind.dueFee),
        TimelineItem(
            id: 'c',
            title: '',
            amount: -7,
            date: now,
            kind: TimelineKind.paidFee),
      ]);
      expect(s.term, isNull);
      expect(s.received, 100);
      expect(s.due, 40);
    });
  });

  group('reminders', () {
    TimelineItem fee(String id, DateTime d,
            {TimelineKind kind = TimelineKind.dueFee, int amount = -5000}) =>
        TimelineItem(
            id: id, title: 'Fee $id', amount: amount, date: d, kind: kind);

    test('3 days before and morning of the deadline at 08:00', () {
      final plans = planReminders([fee('a', DateTime(2026, 12, 20, 23, 59))], now);
      expect(plans.map((p) => p.when), [
        DateTime(2026, 12, 17, 8),
        DateTime(2026, 12, 20, 8),
      ]);
      expect(plans.map((p) => p.daysBefore), [3, 0]);
    });

    test('past moments are skipped', () {
      // deadline in 2 days: the 3-days-before moment has passed
      final two = planReminders([fee('a', DateTime(2026, 12, 15))], now);
      expect(two.map((p) => p.daysBefore), [0]);
      // deadline today at 08:00 already passed
      expect(planReminders([fee('a', DateTime(2026, 12, 13))], now), isEmpty);
      // overdue
      expect(planReminders([fee('a', DateTime(2026, 12, 1))], now), isEmpty);
    });

    test('paid, incoming and disabled produce nothing', () {
      final d = DateTime(2026, 12, 25);
      expect(planReminders([fee('p', d, kind: TimelineKind.paidFee)], now),
          isEmpty);
      expect(
          planReminders(
              [fee('r', d, kind: TimelineKind.scheduledIn, amount: 3000)], now),
          isEmpty);
      expect(planReminders([fee('a', d)], now, enabled: false), isEmpty);
    });

    test('rescheduling after an item is paid drops its reminders', () {
      final d = DateTime(2026, 12, 25);
      final before = planReminders([fee('a', d), fee('b', d)], now);
      expect(before.map((p) => p.itemId).toSet(), {'a', 'b'});
      final after = planReminders(
          [fee('a', d, kind: TimelineKind.paidFee), fee('b', d)], now);
      expect(after.map((p) => p.itemId).toSet(), {'b'});
    });

    test('localized text', () {
      final p = planReminders([fee('a', DateTime(2026, 12, 20))], now);
      expect(reminderBody(p[0], true), contains('3 nap'));
      expect(reminderBody(p[1], true), contains('ma van'));
      expect(reminderBody(p[0], false), contains('due in 3 days'));
      expect(reminderBody(p[1], false), contains('due today'));
      expect(reminderTitle(true), 'Befizetési határidő');
    });
  });

  test('items to pay with the field names seen in a Neptun web bundle', () {
    final items = parseItemsToBePayed([
      {
        'id': 'f1',
        'name': 'Késedelmi díj',
        'value': 3000,
        'latestExecutionDate': '2026-12-20T23:59:59',
        'term': '2026/27/1',
        'type': 'Díj',
        'subjectName': '',
        'creationDate': '2026-12-01T10:00:00',
      }
    ], now: DateTime(2026, 12, 14));
    expect(items, hasLength(1));
    expect(items.single.title, 'Késedelmi díj');
    expect(items.single.term, '2026/27/1');
    expect(items.single.date, DateTime(2026, 12, 20, 23, 59, 59));
  });
}
