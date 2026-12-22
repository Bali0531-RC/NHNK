import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/MarkbookElements/markbook_element_widget.dart';
import 'package:nhnk/Pages/home/home_lists.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/l10n/strings.g.dart';
import 'package:nhnk/language.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();
    AppStrings.initialize();
  });

  final now = DateTime(2026, 12, 15, 12);
  int ms(DateTime d) => d.millisecondsSinceEpoch;

  test('greetings cover every hour with the old boundaries', () {
    const pack = LanguagePack(builtInEn);
    expect(greetingFor(0, pack), pack.topheader_calendar_greetMessage_21to1);
    expect(greetingFor(1, pack), pack.topheader_calendar_greetMessage_21to1);
    expect(greetingFor(2, pack), pack.topheader_calendar_greetMessage_1to6);
    expect(greetingFor(6, pack), pack.topheader_calendar_greetMessage_1to6);
    expect(greetingFor(7, pack), pack.topheader_calendar_greetMessage_6to9);
    expect(greetingFor(13, pack), pack.topheader_calendar_greetMessage_9to13);
    expect(greetingFor(17, pack), pack.topheader_calendar_greetMessage_13to17);
    expect(greetingFor(21, pack), pack.topheader_calendar_greetMessage_17to21);
    expect(greetingFor(22, pack), pack.topheader_calendar_greetMessage_21to1);
  });

  test('payments: spent excludes cancelled, reminders only for open future or undated items', () {
    final built = buildPaymentsList([
      api.CashinEntry(1000, ms(now.add(const Duration(days: 3))), 'future', '1', 'Aktív'),
      api.CashinEntry(500, ms(now.subtract(const Duration(days: 3))), 'overdue', '2', 'Aktív'),
      api.CashinEntry(700, 0, 'no deadline', '3', 'Aktív'),
      api.CashinEntry(2000, ms(now), 'paid', '4', 'Teljesített'),
      api.CashinEntry(9000, ms(now), 'cancelled', '5', 'Törölt'),
      api.CashinEntry(-30000, ms(now), 'scholarship', '6', 'Teljesített'),
    ], now);
    expect(built.spent, 2000);
    expect(built.toRemind.map((e) => e.ID), unorderedEquals(['1', '3']));
    expect(built.widgets.whereType<SectionDivider>(), hasLength(1)); // the payouts heading
  });

  test('payments: nothing open and no payouts shows the empty message', () {
    final built = buildPaymentsList([api.CashinEntry(2000, ms(now), 'paid', '4', 'Teljesített')], now);
    expect(built.widgets.single, isA<EmptyListMessage>());
  });

  test('periods: grouped running, upcoming, over; counts and current term', () {
    final day = const Duration(days: 1);
    final built = buildPeriodsList([
      api.PeriodEntry('Vizsgaidőszak', ms(now.add(day * 20)), ms(now.add(day * 40)), 2),
      api.PeriodEntry('Szorgalmi időszak', ms(now.subtract(day * 90)), ms(now.add(day * 5)), 2),
      api.PeriodEntry('Tárgyjelentkezés', ms(now.subtract(day * 120)), ms(now.subtract(day * 100)), 2),
    ], now);
    expect(built.activeCount, 1);
    expect(built.upcomingCount, 1);
    expect(built.overCount, 1);
    expect(built.upcoming.single.name, 'Vizsgaidőszak');
    expect(built.currentSemester, 2);
    expect(built.widgets.whereType<SectionDivider>().map((d) => d.warning), [false, false, true]);
  });

  test('periods: status follows the passed time, not the clock at load', () {
    final entry = api.PeriodEntry('Vizsgaidőszak', ms(DateTime(2020, 1, 10)), ms(DateTime(2020, 1, 20)), 1);
    expect(buildPeriodsList([entry], DateTime(2020, 1, 5)).upcomingCount, 1);
    expect(buildPeriodsList([entry], DateTime(2020, 1, 15)).activeCount, 1);
    expect(buildPeriodsList([entry], DateTime(2020, 1, 25)).overCount, 1);
  });

  test('markbook: open first, then completed under a heading; indices point into the sorted list', () {
    final subjects = [
      api.Subject(true, 2, 'Testnevelés', 1, 0, 0),
      api.Subject(false, 5, 'Analízis', 2, 0, 0),
      api.Subject(false, 5, 'Algebra', 3, 0, 0),
    ];
    sortSubjects(subjects);
    expect(subjects.map((s) => s.name), ['Algebra', 'Analízis', 'Testnevelés']);
    final picked = <List<Object>>[];
    final built = buildMarkbookList(subjects, {subjects[1]: 5}, (r, i) => picked.add([r, i]));
    expect(built.totalCredits, 12);
    expect(built.allDone, isFalse);
    expect(built.widgets.whereType<SectionDivider>(), hasLength(1));
    final tiles = built.widgets.whereType<MarkbookElementWidget>().toList();
    expect(tiles.map((t) => t.listIndex), [0, 1, 2]);
    expect(tiles[1].ghostGrade, 5);
    expect(tiles[0].ghostGrade, -1);
    tiles[2].onPopupResult(3, tiles[2].listIndex);
    expect(picked.single, [3, subjects[2]]);
  });

  test('markbook: all completed celebrates, empty shows the message', () {
    expect(buildMarkbookList([api.Subject(true, 2, 'x', 1, 5, 0)], {}, (_, __) {}).allDone, isTrue);
    expect(buildMarkbookList([], {}, (_, __) {}).widgets.single, isA<EmptyListMessage>());
  });

  group('messages', () {
    api.MailEntry mail(String id, DateTime sent, {bool read = false, String subject = 's'}) =>
        api.MailEntry(subject, 'd', 'sender', ms(sent), read, id);
    MailFilter filter({String q = '', int read = 0, int days = 0, bool oldest = false}) =>
        MailFilter(query: q, matches: (t) => t.toLowerCase().contains(q), readState: read, lastDays: days, oldestFirst: oldest);

    test('every day gets a heading, the last one included', () {
      final widgets = buildMailList([
        mail('a', DateTime(2026, 12, 14, 9)),
        mail('b', DateTime(2026, 12, 14, 8)),
        mail('c', DateTime(2026, 12, 10, 8)),
      ], filter(), now, (_, __) {});
      final headings = widgets.whereType<SectionDivider>().map((d) => d.text).toList();
      expect(headings, hasLength(2));
      expect(headings.last, 'December 10, 2026'); // no stray dot after the month
    });

    test('filters by text, read state and age, and sorts', () {
      final list = [
        mail('old', DateTime(2026, 10, 1), subject: 'exam'),
        mail('new', DateTime(2026, 12, 14), subject: 'exam', read: true),
        mail('other', DateTime(2026, 12, 13), subject: 'party'),
      ];
      expect(filterMails(list, filter(q: 'exam'), now).map((m) => m.ID), ['new', 'old']);
      expect(filterMails(list, filter(q: 'exam', oldest: true), now).map((m) => m.ID), ['old', 'new']);
      expect(filterMails(list, filter(read: 1), now).map((m) => m.ID), ['other', 'old']);
      expect(filterMails(list, filter(read: 2), now).map((m) => m.ID), ['new']);
      expect(filterMails(list, filter(days: 30), now).map((m) => m.ID), ['new', 'other']);
    });

    test('no messages at all and nothing matching read differently', () {
      expect(buildMailList([], filter(), now, (_, __) {}).single, isA<EmptyListMessage>());
      final none = buildMailList([mail('a', now)], filter(q: 'zzz'), now, (_, __) {});
      expect(none.single, isNot(isA<EmptyListMessage>()));
    });
  });
}
