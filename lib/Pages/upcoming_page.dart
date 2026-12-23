import '../TimetableElements/class_text.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../API/api_coms.dart' as api;
import '../API/neptun_feed.dart';
import '../storage.dart' show DataCache;
import 'questionnaires_page.dart';
import '../colors.dart';
import '../haptics.dart';
import '../home_widgets.dart';
import '../language.dart';
import '../manual_exams.dart';
import '../offered_grades.dart';
import '../storage.dart' as storage;
import 'manual_exam_page.dart';

/// Everything with a date attached, in one place.
///
/// Exams and deadlines live in the weekly timetable, which means anything more
/// than a few days out is invisible unless you page to exactly the right week.
/// Registration periods are folded in because a closing deadline is every bit as
/// urgent as an exam.
class UpcomingPage extends StatefulWidget {
  const UpcomingPage({super.key});

  @override
  State<UpcomingPage> createState() => _UpcomingPageState();
}

class _Item {
  final DateTime when;
  final DateTime? until;
  final String title;
  final String subtitle;
  final _Kind kind;
  final ManualExam? manualExam;
  final FeedTask? feedTask;

  _Item(this.when, this.until, this.title, this.subtitle, this.kind, {this.manualExam, this.feedTask});
}

enum _Kind { exam, task, period, neptunTask }

class _UpcomingPageState extends State<UpcomingPage> {
  List<_Item> _items = [];
  List<OfferedGrade> _offered = [];
  List<FeedNews> _news = [];
  Set<String> _seenNews = {};
  bool _newsExpanded = true;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';

  String _t(String hu, String en) => _hu ? hu : en;

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;
    setState(() => _loading = true);

    final now = DateTime.now();
    final items = <_Item>[];

    var failed = false;
    final entries = await api.CalendarRequest.fetchUpcoming(force: force, onIncomplete: () => failed = true);
    for (final e in entries) {
      final start = DateTime.fromMillisecondsSinceEpoch(e.startEpoch);
      final room = displayRoom(e.location);
      items.add(_Item(
        start,
        null,
        e.title,
        room.isNotEmpty ? room : displayTeachers(e.teacher),
        e.isExam ? _Kind.exam : _Kind.task,
      ));
    }

    final manualExams = await ManualExams.load();
    final todayStart = DateTime(now.year, now.month, now.day);
    for (final exam in manualExams) {
      final when = DateTime.fromMillisecondsSinceEpoch(exam.dateMs);
      if (when.isBefore(todayStart)) continue;
      items.add(_Item(
        when,
        null,
        exam.title,
        exam.notes.isNotEmpty ? exam.notes : _t('Saját ZH', 'Personal exam'),
        _Kind.exam,
        manualExam: exam,
      ));
    }

    final fetchedPeriods = await api.PeriodsRequest.getPeriods();
    if (fetchedPeriods == null) failed = true;
    final periods = fetchedPeriods ?? [];
    for (final p in periods) {
      // endEpoch is the midnight after the last day; it closes at 23:59 of it.
      final end = DateTime.fromMillisecondsSinceEpoch(p.endEpoch - 1);
      final start = DateTime.fromMillisecondsSinceEpoch(p.startEpoch);
      if (end.isBefore(now)) continue;
      // An open period matters for when it closes; one not yet open, for when it opens.
      final active = start.isBefore(now);
      items.add(_Item(
        active ? end : start,
        active ? end : null,
        p.name,
        active
            ? _t('most nyitva', 'open now')
            : _t('még nem nyílt meg', 'not open yet'),
        _Kind.period,
      ));
    }

    var news = <FeedNews>[];
    if (await NeptunFeed.isEnabled()) {
      try {
        final feed = await NeptunFeed.fetch();
        news = feed.news;
        for (final t in NeptunFeed.upcomingTasks(feed.tasks, now)) {
          items.add(_Item(t.deadline!, null, t.name,
              t.isQuestionnaire ? _t('Kérdőív', 'Questionnaire') : '', _Kind.neptunTask,
              feedTask: t));
        }
      } catch (_) {}
    }
    final seen = await NeptunFeed.seenNews();

    items.sort((a, b) => a.when.compareTo(b.when));

    var offered = <OfferedGrade>[];
    if (storage.DataCache.getNeedOfferedGradeNotifications() ?? true) {
      try {
        offered = await OfferedGrades.fetch();
      } catch (_) {
        offered = await OfferedGrades.readCached();
      }
    }

    if (!mounted) return;
    setState(() {
      _news = news;
      _seenNews = seen;
      _items = items;
      _offered = offered;
      _failed = failed;
      _loading = false;
    });
    HomeWidgets.publishUpcoming();
  }

  Future<void> _openManualExam([ManualExam? existing]) async {
    AppHaptics.lightImpact();
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ManualExamPage(existing: existing)),
    );
    if (changed == true) {
      _load(force: false);
    }
  }

  Future<void> _openFeedTask(FeedTask task) async {
    AppHaptics.lightImpact();
    if (task.isQuestionnaire) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const QuestionnairesPage()));
      return;
    }
    final rawUrl = (DataCache.getInstituteUrl() ?? '').trim();
    if (rawUrl.isEmpty) return;
    final clean = rawUrl.replaceAll(RegExp(r'/MobileService\.svc$', caseSensitive: false), '');
    final uri = Uri.tryParse(clean);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openNews(FeedNews n) async {
    AppHaptics.lightImpact();
    setState(() => _seenNews = {..._seenNews, n.id});
    await NeptunFeed.markSeen(n.id);
    if (!mounted) return;
    final theme = AppColors.getTheme();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.rootBackground,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          children: [
            Text(n.title, style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 18)),
            if (n.date != null) ...[
              const SizedBox(height: 4),
              Text(_dateLabel(n.date!), style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12)),
            ],
            const SizedBox(height: 14),
            SelectableText(n.body, style: TextStyle(color: theme.textColor, fontSize: 14, height: 1.5)),
          ],
        ),
      ),
    );
  }

  Widget _buildNews(AppPalette theme) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: theme.secondary.withValues(alpha: 0.06),
        border: Border.all(color: theme.secondary.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(AppRadius.medium),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppRadius.medium),
            onTap: () {
              AppHaptics.lightImpact();
              setState(() => _newsExpanded = !_newsExpanded);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(children: [
                Icon(Icons.newspaper_rounded, color: theme.secondary, size: 20),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(_t('Hírek', 'News'),
                        style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 15))),
                Icon(_newsExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: AppColors.mutedText(0.5)),
              ]),
            ),
          ),
          if (_newsExpanded)
            for (final n in _news)
              // Its own Material, or the card's colour hides the tap ripple.
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  dense: true,
                  onTap: () => _openNews(n),
                  leading: _seenNews.contains(n.id)
                      ? const SizedBox(width: 10)
                      : Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(color: theme.secondary, shape: BoxShape.circle)),
                  title: Text(n.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: theme.textColor,
                          fontWeight: _seenNews.contains(n.id) ? FontWeight.w500 : FontWeight.w700)),
                  subtitle: n.date == null
                      ? null
                      : Text(_dateLabel(n.date!), style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12)),
                ),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();

    return Scaffold(
      backgroundColor: theme.rootBackground,
      appBar: AppBar(
        backgroundColor: theme.rootBackground,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: theme.textColor),
          tooltip: _t('Vissza', 'Back'),
          onPressed: () {
            AppHaptics.lightImpact();
            Navigator.pop(context);
          },
        ),
        title: Text(
          _t('Közelgő', 'Upcoming'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.add_rounded, color: theme.textColor),
            tooltip: _t('Új ZH / vizsga', 'Add exam / ZH'),
            onPressed: () => _openManualExam(),
          ),
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: theme.textColor),
            tooltip: _t('Frissítés', 'Refresh'),
            onPressed: _loading
                ? null
                : () {
                    AppHaptics.lightImpact();
                    _load(force: true);
                  },
          ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: theme.secondary))
          : _items.isEmpty && _offered.isEmpty && _news.isEmpty
              ? _buildEmpty(theme)
              : _buildList(theme),
    );
  }

  Widget _buildEmpty(AppPalette theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_available_rounded, size: 56, color: theme.currentClassGreen.withValues(alpha: 0.6)),
            const SizedBox(height: 18),
            Text(
              _failed ? _t('Nem sikerült betölteni', 'Could not load') : _t('Semmi sem vár rád', 'Nothing coming up'),
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 18),
            ),
            const SizedBox(height: 10),
            Text(
              _failed
                  ? _t('Nyomd meg a frissítést az újrapróbáláshoz.', 'Tap refresh to try again.')
                  : _t('Nincs vizsgád, határidőd vagy nyitott időszakod a következő hetekben.',
                      'No exams, deadlines or open periods in the coming weeks.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 13, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(AppPalette theme) {
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final groups = <String, List<_Item>>{};

    for (final item in _items) {
      final key = switch (upcomingGroupFor(now, item.when)) {
        UpcomingGroup.thisWeek => _t('Ezen a héten', 'This week'),
        UpcomingGroup.nextWeek => _t('Jövő héten', 'Next week'),
        UpcomingGroup.thisMonth => _t('Ebben a hónapban', 'This month'),
        UpcomingGroup.later => _t('Később', 'Later'),
      };
      groups.putIfAbsent(key, () => []).add(item);
    }

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (_offered.isNotEmpty) _buildOffered(theme),
        if (_news.isNotEmpty) _buildNews(theme),
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 8, bottom: 10),
            child: Text(
              entry.key,
              style: TextStyle(color: AppColors.mutedText(0.55),
                  fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.4),
            ),
          ),
          ...entry.value.map((i) => _buildCard(theme, i, today)),
        ],
      ],
    );
  }

  Future<void> _openInNeptun() async {
    final rawUrl = (storage.DataCache.getInstituteUrl() ?? '').trim();
    if (rawUrl.isEmpty) return;
    final clean = rawUrl.replaceAll(RegExp(r'/MobileService\.svc$', caseSensitive: false), '');
    final uri = Uri.tryParse(clean);
    if (uri == null) return;
    AppHaptics.lightImpact();
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _buildOffered(AppPalette theme) {
    final colour = Colors.amber.shade600;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14, top: 4),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colour.withValues(alpha: 0.10),
          border: Border.all(color: colour.withValues(alpha: 0.6), width: 1.5),
          borderRadius: BorderRadius.circular(AppRadius.medium),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.grade_rounded, color: colour, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _t('Megajánlott jegy – döntened kell', 'Offered grade – your decision needed'),
                  style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            for (final g in _offered)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  OfferedGrades.formatMessage(g, hu: _hu),
                  style: TextStyle(color: theme.textColor, fontSize: 13.5, height: 1.4),
                ),
              ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _openInNeptun,
                style: FilledButton.styleFrom(backgroundColor: colour, foregroundColor: Colors.black),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(_t('Megnyitás a Neptunban', 'Open in Neptun')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(AppPalette theme, _Item item, DateTime today) {
    final days = DateTime.utc(item.when.year, item.when.month, item.when.day).difference(today).inDays;
    final colour = _colourFor(item, days, theme);
    final count = _countdown(item.when, days);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        label: '${_kindLabel(item.kind)}, ${item.title}',
        value: '$count, ${_dateLabel(item.when)}',
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.medium),
          onTap: item.feedTask != null
              ? () => _openFeedTask(item.feedTask!)
              : item.manualExam == null
                  ? null
                  : () => _openManualExam(item.manualExam),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: colour.withValues(alpha: 0.06),
              border: Border.all(color: colour.withValues(alpha: 0.4), width: 1),
              borderRadius: BorderRadius.circular(AppRadius.medium),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colour.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadius.medium),
                  ),
                  child: Icon(_iconFor(item.kind), color: colour, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: theme.textColor,
                              fontWeight: FontWeight.w700, fontSize: 15)),
                      const SizedBox(height: 3),
                      Text(
                        item.subtitle.isEmpty
                            ? _dateLabel(item.when)
                            : '${_dateLabel(item.when)} · ${item.subtitle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(count,
                        style: TextStyle(color: colour, fontWeight: FontWeight.w900, fontSize: 15)),
                    Text(_kindLabel(item.kind),
                        style: TextStyle(color: AppColors.mutedText(0.35), fontSize: 10.5)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _colourFor(_Item item, int days, AppPalette theme) {
    if (days <= 1) return theme.errorRed;
    if (days <= 3) return Colors.amber.shade600;
    if (item.kind == _Kind.exam) return theme.secondary;
    return theme.currentClassGreen;
  }

  IconData _iconFor(_Kind kind) {
    switch (kind) {
      case _Kind.exam:
        return Icons.school_rounded;
      case _Kind.task:
        return Icons.assignment_turned_in_rounded;
      case _Kind.period:
        return Icons.event_note_rounded;
      case _Kind.neptunTask:
        return Icons.checklist_rounded;
    }
  }

  String _kindLabel(_Kind kind) {
    switch (kind) {
      case _Kind.exam:
        return _t('vizsga', 'exam');
      case _Kind.task:
        return _t('határidő', 'deadline');
      case _Kind.period:
        return _t('időszak', 'period');
      case _Kind.neptunTask:
        return _t('Feladat', 'Task');
    }
  }

  String _countdown(DateTime when, int days) {
    if (days < 0) return _t('lejárt', 'passed');
    if (days == 0) {
      final hours = when.difference(DateTime.now()).inHours;
      if (hours >= 1) return _t('$hours óra', '${hours}h');
      return _t('ma', 'today');
    }
    if (days == 1) return _t('holnap', 'tomorrow');
    return _t('$days nap', '$days days');
  }

  String _dateLabel(DateTime when) {
    // 23:59 and 00:00 are how date-only items land, and neither is worth showing.
    final hideTime = (when.hour == 23 && when.minute == 59) || (when.hour == 0 && when.minute == 0);
    final time = hideTime
        ? ''
        : ' ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}';
    return '${api.Generic.formatDay(when)}$time';
  }
}

enum UpcomingGroup { thisWeek, nextWeek, thisMonth, later }

/// Calendar weeks (Monday first) and months, not day counts: counting days put an
/// exam on 8 January under "this month" in December.
UpcomingGroup upcomingGroupFor(DateTime now, DateTime when) {
  final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
  final nextMonday = DateTime(monday.year, monday.month, monday.day + 7);
  final afterNext = DateTime(monday.year, monday.month, monday.day + 14);
  if (when.isBefore(nextMonday)) return UpcomingGroup.thisWeek;
  if (when.isBefore(afterNext)) return UpcomingGroup.nextWeek;
  if (when.year == now.year && when.month == now.month) return UpcomingGroup.thisMonth;
  return UpcomingGroup.later;
}
