import '../Misc/whole_words.dart';
import '../TimetableElements/class_text.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../background_worker.dart';
import '../colors.dart';
import '../exam_center.dart';
import '../haptics.dart';
import '../language.dart';
import '../manual_exams.dart';
import '../storage.dart';

/// Exam Center: the student's registered exams with clash and gap hints, every
/// offered date per subject with seat counts, and optional seat / new-date watches.
/// Read-only: signing up stays in Neptun.
class ExamCenterPage extends StatefulWidget {
  const ExamCenterPage({super.key});

  @override
  State<ExamCenterPage> createState() => _ExamCenterPageState();
}

class _ExamCenterPageState extends State<ExamCenterPage> {
  ExamCenterData? _data;
  List<ManualExam> _manual = const [];
  List<ExamWatch> _watches = const [];
  bool _loading = true;
  bool _showPast = false;
  String? _termId;
  String _shownTermName = '';

  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _hu ? hu : en;

  bool get _isDemo => DataCache.getIsDemoAccount() ?? false;
  bool get _watchesEnabled => BackgroundWorker.isSupported && DataCache.getExamSeatWatch();

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // The stored copy shows at once; the fresh fetch replaces it when it lands.
    if (!_isDemo) {
      final cached = await ExamCenterApi.readCache();
      if (cached != null && mounted) {
        // The term is not taken from the cache: only the dropdown pins one,
        // otherwise a new semester would never show up.
        setState(() => _data = cached);
      }
    }
    await _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final results = await Future.wait<dynamic>([
      ExamCenterApi.load(termId: _termId),
      ManualExams.load(),
    ]);
    final watches = await ExamWatches.load();
    if (!mounted) return;
    setState(() {
      final data = results[0] as ExamCenterData?;
      if (data != null) {
        _data = data;
      }
      _manual = results[1] as List<ManualExam>;
      _watches = watches;
      _loading = false;
    });
  }

  Future<void> _openInNeptun() async {
    final rawUrl = (DataCache.getInstituteUrl() ?? '').trim();
    if (rawUrl.isEmpty) return;
    final clean = rawUrl.replaceAll(RegExp(r'/MobileService\.svc$', caseSensitive: false), '');
    final uri = Uri.tryParse(clean);
    if (uri == null) return;
    AppHaptics.lightImpact();
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  bool _isWatched(String id) => _watches.any((w) => w.id == id);

  Future<void> _toggleWatch(ExamWatch watch) async {
    AppHaptics.lightImpact();
    final on = _isWatched(watch.id);
    if (on) {
      await ExamWatches.remove(watch.id);
    } else {
      await ExamWatches.add(watch);
    }
    final watches = await ExamWatches.load();
    await BackgroundWorker.sync();
    if (!mounted) return;
    setState(() => _watches = watches);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(on
            ? _t('Figyelés kikapcsolva.', 'Watch removed.')
            : watch.kind == ExamWatchKind.seat
                ? _t('Értesítünk, ha hely szabadul fel.', 'We will notify you when a seat frees up.')
                : _t('Értesítünk, ha új időpont jelenik meg.', 'We will notify you about new exam dates.')),
      ));
  }

  // ---------------------------------------------------------------------------
  // formatting
  // ---------------------------------------------------------------------------

  String _two(int v) => v.toString().padLeft(2, '0');
  String _hm(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

  String _weekday(DateTime d) {
    const hu = ['H', 'K', 'Sze', 'Cs', 'P', 'Szo', 'V'];
    const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return (_hu ? hu : en)[d.weekday - 1];
  }

  String _dateLabel(DateTime d) => '${d.year}.${_two(d.month)}.${_two(d.day)}. (${_weekday(d)})';

  String _timeRange(DateTime from, DateTime? to) =>
      to == null ? _hm(from) : '${_hm(from)}–${_hm(to)}';

  String _countdown(DateTime when, DateTime now) {
    final days = ExamAnalysis.daysUntil(when, now);
    if (days < 0) return _t('lezajlott', 'done');
    if (days == 0) return _t('ma', 'today');
    if (days == 1) return _t('holnap', 'tomorrow');
    return _t('$days nap múlva', 'in $days days');
  }

  String _gapLabel(int gap) {
    if (gap < 0) return _t('Ugyanazon a napon', 'Same day');
    if (gap == 0) return _t('Egymást követő napokon', 'Back-to-back days');
    return _t('$gap nap szünet', gap == 1 ? '1 day break' : '$gap days break');
  }

  // ---------------------------------------------------------------------------
  // build
  // ---------------------------------------------------------------------------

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
          _t('Vizsgák', 'Exams'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
        ),
        actions: [
          IconButton(
            icon: Icon(_showPast ? Icons.history_toggle_off_rounded : Icons.history_rounded, color: theme.textColor),
            tooltip: _showPast ? _t('Korábbiak elrejtése', 'Hide past dates') : _t('Korábbiak mutatása', 'Show past dates'),
            onPressed: () {
              AppHaptics.lightImpact();
              setState(() => _showPast = !_showPast);
            },
          ),
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: theme.textColor),
            tooltip: _t('Frissítés', 'Refresh'),
            onPressed: _loading
                ? null
                : () {
                    AppHaptics.lightImpact();
                    _load();
                  },
          ),
        ],
      ),
      body: RefreshIndicator(
        color: theme.secondary,
        onRefresh: _load,
        child: _buildBody(theme),
      ),
    );
  }

  Widget _buildBody(AppPalette theme) {
    final data = _data;
    _shownTermName = data?.termName ?? '';
    if (data == null) {
      if (_loading) {
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 160),
            Center(child: CircularProgressIndicator(color: theme.secondary)),
          ],
        );
      }
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(40, 120, 40, 40),
        children: [
          Icon(Icons.cloud_off_rounded, size: 56, color: AppColors.mutedText(0.35)),
          const SizedBox(height: 18),
          Text(
            _t('Nem sikerült betölteni a vizsgákat', 'Could not load your exams'),
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 18),
          ),
          const SizedBox(height: 10),
          Text(
            _t('Ellenőrizd a kapcsolatot, majd húzd le a frissítéshez. Az intézményed Neptunja is lehet, hogy nem támogatja ezt a nézetet.',
                'Check your connection and pull down to retry. Your institution\'s Neptun may also not support this view.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 24),
          if (!_isDemo) _neptunButton(theme),
        ],
      );
    }

    final now = DateTime.now();
    final registered = data.registered.where((r) => _showPast || !r.to.isBefore(now)).toList()
      ..sort((a, b) => a.from.compareTo(b.from));
    final clashes = ExamAnalysis.clashes(registered, _manual);
    final gaps = ExamAnalysis.gapsInDays(registered);
    final subjects = [...data.subjects]
      ..sort((a, b) => a.subjectName.toLowerCase().compareTo(b.subjectName.toLowerCase()));

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        _buildHeader(theme, data),
        _sectionTitle(_t('Vizsgáim', 'My exams'), Icons.event_available_rounded),
        if (registered.isEmpty)
          _emptyHint(data.registeredFailed ? _t('A jelentkezéseket most nem sikerült betölteni.', 'Your sign-ups could not be loaded.') : _t('Még nem jelentkeztél vizsgára ebben a félévben.', 'You have not signed up for any exam this term yet.'))
        else
          for (var i = 0; i < registered.length; i++) ...[
            if (gaps[i] != null) _gapChip(theme, gaps[i]!),
            _registeredCard(theme, registered[i], clashes[i] ?? const [], now),
          ],
        _sectionTitle(_t('Meghirdetett vizsgák', 'Offered exam dates'), Icons.list_alt_rounded),
        if (subjects.isEmpty)
          _emptyHint(data.offeredFailed ? _t('A vizsgaidőpontokat most nem sikerült betölteni.', 'Exam dates could not be loaded.') : _t('Nincs meghirdetett vizsga.', 'No exam dates offered.'))
        else
          ...subjects.map((s) => _subjectCard(theme, data.termId, s, now)),
        if (!_isDemo) ...[
          const SizedBox(height: 16),
          _neptunButton(theme),
          const SizedBox(height: 6),
          Text(
            _t('A vizsgajelentkezés és -leadás a Neptunban történik.', 'Signing up for or dropping an exam happens in Neptun.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.mutedText(0.45), fontSize: 11.5),
          ),
        ],
      ],
    );
  }

  Widget _neptunButton(AppPalette theme) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: theme.secondary,
          foregroundColor: theme.onSecondary,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.medium)),
        ),
        onPressed: _openInNeptun,
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        label: Text(_t('Megnyitás a Neptunban', 'Open in Neptun'), style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _buildHeader(AppPalette theme, ExamCenterData data) {
    final overview = data.overview;
    final fetched = data.fetchedAt;
    final lines = <String>[
      if (overview != null && overview.isThereNowExamPeriod) _t('Vizsgaidőszak van', 'Exam period is on'),
      if (overview != null && overview.examsCount > 0)
        _t('${overview.examsCount} jelentkezhető vizsga', '${overview.examsCount} exams open for sign-up'),
    ];
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: theme.secondary.withValues(alpha: 0.06),
        border: Border.all(color: theme.secondary.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(AppRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.school_rounded, color: theme.secondary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: data.terms.length > 1
                    ? DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isDense: true,
                          value: data.terms.any((t) => t.id == data.termId) ? data.termId : null,
                          dropdownColor: theme.rootBackground,
                          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 15),
                          items: [
                            for (final term in data.terms)
                              DropdownMenuItem(value: term.id, child: Text(term.name.isEmpty ? term.id : term.name)),
                          ],
                          onChanged: _loading
                              ? null
                              : (id) {
                                  if (id == null || id == data.termId) return;
                                  AppHaptics.lightImpact();
                                  setState(() => _termId = id);
                                  _load();
                                },
                        ),
                      )
                    : Text(
                        data.termName.isEmpty ? _t('Aktuális félév', 'Current term') : data.termName,
                        style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 15),
                      ),
              ),
              if (_loading)
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: theme.secondary)),
            ],
          ),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(lines.join(' · '), style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12.5)),
          ],
          if (data.fromCache && fetched.millisecondsSinceEpoch > 0) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.cloud_off_rounded, size: 14, color: Colors.amber.shade700),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _t('Mentett adatok: ${_dateLabel(fetched)} ${_hm(fetched)}', 'Saved data from ${_dateLabel(fetched)} ${_hm(fetched)}'),
                    style: TextStyle(color: Colors.amber.shade700, fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle(String text, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 18, bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.mutedText(0.55)),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(color: AppColors.mutedText(0.55), fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.4),
          ),
        ],
      ),
    );
  }

  Widget _emptyHint(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Text(text, style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 13)),
    );
  }

  Widget _gapChip(AppPalette theme, int gap) {
    final tight = gap <= 0;
    final colour = tight ? Colors.amber.shade700 : AppColors.mutedText(0.5);
    return Padding(
      padding: const EdgeInsets.only(left: 20, bottom: 10),
      child: Row(
        children: [
          Container(width: 2, height: 16, color: colour.withValues(alpha: 0.5)),
          const SizedBox(width: 10),
          Icon(Icons.hourglass_bottom_rounded, size: 14, color: colour),
          const SizedBox(width: 4),
          Text(_gapLabel(gap), style: TextStyle(color: colour, fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _chip(String text, Color colour, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: colour), const SizedBox(width: 4)],
          Text(text, style: TextStyle(color: colour, fontSize: 11, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  Widget _registeredCard(AppPalette theme, RegisteredExam exam, List<ExamClash> clashes, DateTime now) {
    final past = exam.to.isBefore(now);
    final days = ExamAnalysis.daysUntil(exam.from, now);
    final colour = clashes.isNotEmpty
        ? theme.errorRed
        : days <= 1
            ? theme.errorRed
            : days <= 3
                ? Colors.amber.shade600
                : theme.secondary;
    final details = <String>[
      if (exam.type.isNotEmpty) exam.type,
      if (displayRoom(exam.rooms).isNotEmpty) displayRoom(exam.rooms),
    ];
    return Opacity(
      opacity: past ? 0.5 : 1,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: colour.withValues(alpha: 0.06),
          border: Border.all(color: colour.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(AppRadius.medium),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      WholeWords(exam.subjectName,
                          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 15)),
                      const SizedBox(height: 3),
                      Text('${_dateLabel(exam.from)} ${_timeRange(exam.from, exam.to)}',
                          style: TextStyle(color: AppColors.mutedText(0.65), fontSize: 12.5)),
                      if (details.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(details.join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(_countdown(exam.from, now),
                        style: TextStyle(color: colour, fontWeight: FontWeight.w900, fontSize: 14)),
                    if (exam.isWaiting) ...[
                      const SizedBox(height: 4),
                      _chip(_t('várólista', 'waiting list'), Colors.amber.shade700),
                    ],
                  ],
                ),
              ],
            ),
            for (final clash in clashes) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.warning_amber_rounded, size: 16, color: theme.errorRed),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      clash.isManual
                          ? _t('Ütközik a saját ZH-ddal: ${clash.title} (${_hm(clash.from)})',
                              'Clashes with your ZH: ${clash.title} (${_hm(clash.from)})')
                          : _t('Ütközik: ${clash.title} (${_hm(clash.from)})', 'Clashes with ${clash.title} (${_hm(clash.from)})'),
                      style: TextStyle(color: theme.errorRed, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _subjectCard(AppPalette theme, String termId, ExamSubject subject, DateTime now) {
    final visible = subject.exams.where((e) => _showPast || !e.isPast(now)).toList();
    final hiddenPast = subject.exams.length - visible.length;
    final newDateWatch = ExamWatches.newDateWatchFor(termId, subject, termName: _shownTermName);
    final watchingNew = _isWatched(newDateWatch.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: theme.textColor.withValues(alpha: 0.03),
        border: Border.all(color: theme.textColor.withValues(alpha: 0.1)),
        borderRadius: BorderRadius.circular(AppRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WholeWords(subject.subjectName,
                        style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (subject.subjectCode.isNotEmpty) subject.subjectCode,
                        _t('${subject.exams.length} időpont', '${subject.exams.length} dates'),
                      ].join(' · '),
                      style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (_watchesEnabled)
                IconButton(
                  icon: Icon(watchingNew ? Icons.notifications_active_rounded : Icons.notification_add_outlined,
                      color: watchingNew ? theme.secondary : AppColors.mutedText(0.55)),
                  tooltip: watchingNew
                      ? _t('Új időpont figyelés kikapcsolása', 'Stop watching for new dates')
                      : _t('Értesíts új vizsgaidőpontról', 'Notify me about new exam dates'),
                  onPressed: () => _toggleWatch(newDateWatch),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 4),
              child: Text(
                hiddenPast > 0
                    ? _t('Csak korábbi időpontok vannak.', 'Only past dates.')
                    : _t('Nincs meghirdetett időpont.', 'No dates offered.'),
                style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12.5),
              ),
            ),
          ...visible.map((e) => _offeredRow(theme, termId, subject, e, now)),
        ],
      ),
    );
  }

  Widget _offeredRow(AppPalette theme, String termId, ExamSubject subject, OfferedExam exam, DateTime now) {
    final past = exam.isPast(now);
    final from = exam.from;
    final accent = exam.registered
        ? theme.secondary
        : exam.isFull
            ? theme.errorRed
            : theme.textColor.withValues(alpha: 0.25);
    final seatWatch = ExamWatches.seatWatchFor(termId, subject, exam, termName: _shownTermName);
    final watchingSeat = _isWatched(seatWatch.id);
    final canWatchSeat = _watchesEnabled && exam.isFull && !exam.registered && !past && exam.examId.isNotEmpty;

    return Opacity(
      opacity: past ? 0.45 : 1,
      child: Container(
        margin: const EdgeInsets.only(right: 8, top: 6),
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        decoration: BoxDecoration(
          color: exam.registered ? theme.secondary.withValues(alpha: 0.10) : Colors.transparent,
          border: Border.all(color: accent.withValues(alpha: exam.registered || exam.isFull ? 0.55 : 1), width: exam.registered ? 1.5 : 1),
          borderRadius: BorderRadius.circular(AppRadius.small + 2),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    from == null ? _t('Időpont nincs megadva', 'No date given') : '${_dateLabel(from)} ${_timeRange(from, exam.to)}',
                    style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (exam.type.isNotEmpty) _chip(exam.type, AppColors.mutedText(0.7)),
                      _chip(exam.seatsLabel, exam.isFull ? theme.errorRed : theme.currentClassGreen, icon: Icons.event_seat_rounded),
                      if (exam.waitingStrength > 0)
                        _chip(_t('várólista: ${exam.waitingStrength}', 'waiting: ${exam.waitingStrength}'), Colors.amber.shade700),
                      if (exam.registered) _chip(_t('Felvéve', 'Registered'), theme.secondary, icon: Icons.check_rounded),
                      if (exam.isFull && !exam.registered) _chip(_t('Betelt', 'Full'), theme.errorRed),
                      if (!past && from != null) _chip(_countdown(from, now), AppColors.mutedText(0.6)),
                    ],
                  ),
                  if (exam.tutors.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(exam.tutors, style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12)),
                  ],
                  if (displayRoom(exam.rooms).isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(displayRoom(exam.rooms), style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12)),
                  ],
                  if (exam.description.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(exam.description,
                        style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12, fontStyle: FontStyle.italic)),
                  ],
                ],
              ),
            ),
            if (canWatchSeat || watchingSeat)
              IconButton(
                icon: Icon(watchingSeat ? Icons.notifications_active_rounded : Icons.notification_add_outlined,
                    color: watchingSeat ? theme.secondary : theme.errorRed),
                tooltip: watchingSeat
                    ? _t('Helyfigyelés kikapcsolása', 'Stop watching this exam')
                    : _t('Értesíts, ha felszabadul hely', 'Notify me when a seat frees up'),
                onPressed: () => _toggleWatch(seatWatch),
              ),
          ],
        ),
      ),
    );
  }
}
