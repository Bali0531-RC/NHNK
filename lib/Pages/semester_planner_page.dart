import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../semester_planner.dart';
import '../storage.dart' show DataCache;
import '../subject_graph.dart';

/// Next-semester planner: pick subjects (Subject Graph eligibility), then browse
/// clash-free timetables built from the term's announced courses. Registration
/// itself stays in Neptun.
class SemesterPlannerPage extends StatefulWidget {
  /// The Subject Graph's subjects; loaded from its cache when empty.
  final List<GraphSubject> graphSubjects;
  final bool isDemo;

  const SemesterPlannerPage({super.key, this.graphSubjects = const [], this.isDemo = false});

  @override
  State<SemesterPlannerPage> createState() => _SemesterPlannerPageState();
}

class _SemesterPlannerPageState extends State<SemesterPlannerPage> {
  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _hu ? hu : en;

  List<GraphSubject> _graph = const [];
  List<PlannerTerm> _terms = const [];
  PlannerTerm? _term;
  bool _allTypesRequired = true;
  List<PlannerSubject> _rows = const [];
  List<PlannerSubjectView> _views = const [];
  PlannerSelection _selection = const PlannerSelection();
  Map<String, List<PlannerCourse>> _courses = {};

  int _step = 0;
  bool _loading = true;
  bool _subjectsFromCache = false;
  ({int done, int total})? _courseProgress;

  /// Subjects whose courses, and so seat counts, were fetched on this visit.
  final _freshCourses = <String>{};
  bool _solving = false;
  SolverResult? _result;
  int _planIndex = 0;
  int _solveToken = 0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  bool get _isDemo => widget.isDemo || SemesterPlannerRepository.isDemo;

  /// Planning a term after the actual one: subjects in progress now count as passed.
  bool get _isFutureTerm {
    final actual = PlannerTerm.actualOf(_terms)?.sortKey;
    final key = _term?.sortKey;
    return actual != null && key != null && key > actual;
  }

  Future<void> _init() async {
    var graph = widget.graphSubjects;
    if (graph.isEmpty) {
      graph = (await SubjectGraphRepository.loadOrSync()).subjects;
    }
    final results = await Future.wait<Object>([
      SemesterPlannerRepository.loadTerms(),
      SemesterPlannerRepository.loadAllTypesRequired(),
    ]);
    if (!mounted) return;
    final terms = (results[0] as PlannerLoad<List<PlannerTerm>>).data;
    _graph = graph;
    _terms = terms;
    _allTypesRequired = results[1] as bool;
    final term = PlannerTerm.defaultPlanningTerm(terms);
    if (term == null) {
      setState(() => _loading = false);
      return;
    }
    await _openTerm(term);
  }

  Future<void> _openTerm(PlannerTerm term, {bool force = false}) async {
    setState(() {
      _term = term;
      _loading = true;
      _step = 0;
      _result = null;
      _planIndex = 0;
      _courseProgress = null;
      _freshCourses.clear();
    });
    final selection = await SemesterPlannerRepository.loadSelection(term.id);
    final subjects = await SemesterPlannerRepository.loadSubjects(term.id, force: force);
    final cached = await SemesterPlannerRepository.loadCachedCourses(term.id);
    if (!mounted || _term?.id != term.id) return;
    setState(() {
      _selection = selection;
      _rows = subjects.data;
      _subjectsFromCache = subjects.fromCache;
      _courses = cached;
      _recomputeViews();
      _loading = false;
    });
  }

  void _recomputeViews() {
    _views = PlannerEligibilityEngine.evaluate(
      graph: _graph,
      rows: _rows,
      assumeInProgressPassed: _isFutureTerm,
    );
  }

  List<PlannerSubjectView> get _visible => _views.where((v) => v.isVisible).toList();

  List<PlannerSubject> get _selectedSubjects => [
        for (final v in _visible)
          if (_selection.subjects.contains(v.subject.code)) v.subject,
      ];

  int get _selectedCredits => _selectedSubjects.fold(0, (sum, s) => sum + s.credits);

  Future<void> _saveSelection(PlannerSelection s) async {
    setState(() => _selection = s);
    final term = _term;
    if (term != null) await SemesterPlannerRepository.saveSelection(term.id, s);
  }

  void _toggleSubject(String code) {
    AppHaptics.lightImpact();
    final next = {..._selection.subjects};
    if (!next.remove(code)) next.add(code);
    _result = null;
    _saveSelection(_selection.copyWith(subjects: next));
  }

  Future<void> _goToPlans({bool force = false}) async {
    final term = _term;
    if (term == null) return;
    AppHaptics.lightImpact();
    setState(() {
      _step = 1;
      _courseProgress = null;
    });
    final selected = _selectedSubjects;
    final missing = selected.where((s) => force || (_courses[s.code]?.isEmpty ?? true)).toList();
    if (missing.isNotEmpty) {
      setState(() => _courseProgress = (done: 0, total: missing.length));
      final courses = await SemesterPlannerRepository.loadCourses(
        term.id,
        selected,
        force: force,
        onProgress: (done, total) {
          if (mounted && _term?.id == term.id) setState(() => _courseProgress = (done: done, total: total));
        },
        onFetched: (code) {
          if (_term?.id == term.id) _freshCourses.add(code);
        },
      );
      if (!mounted || _term?.id != term.id) return;
      _courses = courses;
    }
    setState(() => _courseProgress = null);
    await _solve();
  }

  Future<void> _solve() async {
    final token = ++_solveToken;
    final selected = _selectedSubjects;
    final request = SolverRequest(
      subjects: [
        for (final s in selected)
          SolverSubject(code: s.code, name: s.name, credits: s.credits, courses: _courses[s.code] ?? const []),
      ],
      requireAllTypes: _allTypesRequired,
      allowFull: _selection.allowFull,
      pinned: _selection.pinned,
      excluded: _selection.excluded,
    );
    setState(() => _solving = true);
    // Web runs compute on the main thread too; the solver's own caps keep it short.
    final result = kIsWeb ? PlannerSolver.solve(request) : await compute(PlannerSolver.solve, request);
    if (!mounted || token != _solveToken) return;
    setState(() {
      _solving = false;
      _result = result;
      _planIndex = 0;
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

  Future<void> _copyPlan(PlannerPlan plan) async {
    AppHaptics.lightImpact();
    final text = PlannerExport.text(
      plan,
      termText: _term?.text ?? '',
      hu: _hu,
      credits: {for (final s in _selectedSubjects) s.code: s.credits},
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('Kurzuskódok vágólapra másolva', 'Course codes copied to the clipboard'))),
    );
  }

  // ---------------------------------------------------------------------------
  // Labels
  // ---------------------------------------------------------------------------

  String _semesterLabel(int semester) => semester == GraphSubject.electiveSemester
      ? _t('Választható', 'Electives')
      : '$semester. ${_t("félév", "semester")}';

  String _dayShort(int day) {
    const hu = ['H', 'K', 'Sze', 'Cs', 'P', 'Szo', 'V'];
    const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    if (day < 1 || day > 7) return '?';
    return _hu ? hu[day - 1] : en[day - 1];
  }

  String _slotText(ClassSlot s) =>
      '${_dayShort(s.day)} ${ClassSlot.formatTime(s.start)}–${ClassSlot.formatTime(s.end)}';

  String _hours(int minutes) {
    final h = minutes / 60;
    final text = h == h.roundToDouble() ? h.toStringAsFixed(0) : h.toStringAsFixed(1);
    return _t('$text ó', '$text h');
  }

  String _unfitText(UnfitSubject u) {
    final type = u.courseType.isEmpty ? '' : ' (${u.courseType})';
    return switch (u.reason) {
      UnfitReason.noCourses => _courses.containsKey(u.code)
          ? _t('Nincs meghirdetett kurzus ebben a félévben.', 'No courses announced for this term.')
          : _t('A kurzusokat nem sikerült lekérni.', 'Could not fetch the courses.'),
      UnfitReason.allFull => _t('Minden kurzus megtelt$type.', 'Every course is full$type.'),
      UnfitReason.allExcluded => _t('Minden kurzust kizártál$type.', 'You excluded every course$type.'),
      UnfitReason.internalClash =>
        _t('A saját kurzustípusai mindig ütköznek egymással.', 'Its own course types always clash.'),
      UnfitReason.clashesWith => _t(
          'Mindig ütközik: ${u.clashesWith.join(', ')}',
          'Always clashes with: ${u.clashesWith.join(', ')}',
        ),
    };
  }

  Color _subjectColor(String code, AppPalette theme) {
    final index = _selectedSubjects.indexWhere((s) => s.code == code);
    final hue = ((index < 0 ? code.hashCode : index) * 137.508) % 360;
    return HSLColor.fromAHSL(1, hue, 0.6, theme.basedOnDark ? 0.66 : 0.42).toColor();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final actual = PlannerTerm.actualOf(_terms);
    final next = PlannerTerm.nextAfterActual(_terms);
    final switchable = <PlannerTerm>[if (actual != null) actual, if (next != null) next];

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
          _t('Félév tervező', 'Semester planner'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
        ),
        actions: [
          if (_term != null && switchable.length > 1)
            PopupMenuButton<PlannerTerm>(
              tooltip: _t('Félév váltása', 'Switch term'),
              color: theme.rootBackground,
              onSelected: (t) {
                AppHaptics.lightImpact();
                if (t.id != _term?.id) _openTerm(t);
              },
              itemBuilder: (_) => [
                for (final t in switchable)
                  PopupMenuItem(
                    value: t,
                    child: Text(
                      '${t.text} · ${t.isActual ? _t("aktuális", "current") : _t("következő", "next")}',
                      style: TextStyle(
                        color: theme.textColor,
                        fontWeight: t.id == _term?.id ? FontWeight.w800 : FontWeight.w500,
                      ),
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _term!.text,
                      style: TextStyle(color: theme.secondary, fontWeight: FontWeight.w700),
                    ),
                    Icon(Icons.arrow_drop_down_rounded, color: theme.secondary),
                  ],
                ),
              ),
            )
          else if (_term != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _term!.text,
                  style: TextStyle(color: theme.secondary, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          if (!_isDemo && _term != null)
            IconButton(
              tooltip: _t('Frissítés Neptunból', 'Refresh from Neptun'),
              icon: Icon(Icons.sync_rounded, color: theme.secondary),
              onPressed: _loading || _courseProgress != null
                  ? null
                  : () {
                      AppHaptics.lightImpact();
                      if (_step == 0) {
                        _openTerm(_term!, force: true);
                      } else {
                        _goToPlans(force: true);
                      }
                    },
            ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: theme.secondary))
          : _term == null || _rows.isEmpty
              ? _buildEmpty(theme)
              : Column(
                  children: [
                    _buildStepper(theme),
                    Expanded(child: _step == 0 ? _buildSubjects(theme) : _buildPlans(theme)),
                  ],
                ),
      bottomNavigationBar: !_loading && _step == 0 && _rows.isNotEmpty ? _buildSubjectsBar(theme) : null,
    );
  }

  Widget _buildEmpty(AppPalette theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit_calendar_outlined, size: 48, color: AppColors.mutedText(0.45)),
            const SizedBox(height: 14),
            Text(
              _term == null
                  ? _t(
                      'A Neptun nem adott vissza tárgyfelvételi félévet. Próbáld újra, ha online vagy.',
                      'Neptun returned no registration term. Try again when you are online.',
                    )
                  : _t(
                      'Ehhez a félévhez nem érkezett mintatantervi tárgy.',
                      'No curriculum subjects came back for this term.',
                    ),
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 14),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: theme.secondary, foregroundColor: theme.onSecondary),
              onPressed: () {
                AppHaptics.lightImpact();
                if (_term == null) {
                  setState(() => _loading = true);
                  _init();
                } else {
                  _openTerm(_term!, force: true);
                }
              },
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: Text(_t('Újra', 'Retry')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepper(AppPalette theme) {
    Widget step(int index, String label, IconData icon) {
      final active = _step == index;
      final enabled = index == 0 || _selectedSubjects.isNotEmpty;
      return Expanded(
        child: Material(
          color: active ? theme.secondary.withValues(alpha: 0.16) : theme.textColor.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            onTap: !enabled || active
                ? null
                : () {
                    if (index == 0) {
                      AppHaptics.lightImpact();
                      setState(() => _step = 0);
                    } else {
                      _goToPlans();
                    }
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: active ? theme.secondary : AppColors.mutedText(enabled ? 0.7 : 0.35)),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: active ? theme.secondary : AppColors.mutedText(enabled ? 0.75 : 0.35),
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          step(0, _t('1. Tárgyak', '1. Subjects'), Icons.checklist_rounded),
          const SizedBox(width: 8),
          step(1, _t('2. Órarendek', '2. Timetables'), Icons.calendar_view_week_rounded),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Step 1: subjects
  // ---------------------------------------------------------------------------

  Widget _buildSubjects(AppPalette theme) {
    final visible = _visible
      ..sort((a, b) {
        final bySem = GraphSubject.compareSemesters(a.subject.semester, b.subject.semester);
        return bySem != 0 ? bySem : a.subject.name.toLowerCase().compareTo(b.subject.name.toLowerCase());
      });
    final hiddenInProgress = _views.where((v) => v.eligibility == PlannerEligibility.inProgress).length;

    final children = <Widget>[];
    if (_isFutureTerm || _subjectsFromCache || _isDemo) {
      children.add(_infoBanner(
        theme,
        icon: Icons.info_outline_rounded,
        text: [
          if (_isDemo) _t('Demó adatok.', 'Demo data.'),
          if (_isFutureTerm)
            _t(
              'A jelenleg folyamatban lévő tárgyaidat teljesítettnek feltételezzük${hiddenInProgress > 0 ? ' ($hiddenInProgress tárgy elrejtve)' : ''}.',
              'Assumes you pass the subjects in progress now${hiddenInProgress > 0 ? ' ($hiddenInProgress hidden)' : ''}.',
            ),
          if (_subjectsFromCache && !_isDemo) _t('Mentett lista; frissíts a legújabbért.', 'Saved list; refresh for the latest.'),
        ].join(' '),
      ));
    }

    int? lastSem;
    for (final v in visible) {
      if (v.subject.semester != lastSem) {
        lastSem = v.subject.semester;
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Text(
            _semesterLabel(v.subject.semester),
            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
        ));
      }
      children.add(_subjectTile(v, theme));
    }
    if (visible.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _t('Minden tárgyat teljesítettél ebből a mintatantervből.', 'You have completed every subject of this curriculum.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.mutedText(0.7)),
        ),
      ));
    }

    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: children);
  }

  Widget _infoBanner(AppPalette theme, {required IconData icon, required String text, Color? color, Widget? action}) {
    final c = color ?? theme.secondary;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.medium),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: c),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: theme.textColor, fontSize: 12.5, fontWeight: FontWeight.w500)),
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _badge(String text, Color color, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: color), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              text,
              style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _subjectTile(PlannerSubjectView v, AppPalette theme) {
    final s = v.subject;
    final selected = _selection.subjects.contains(s.code);
    final locked = v.eligibility == PlannerEligibility.locked;
    final green = theme.currentClassGreen;
    final blue = theme.basedOnDark ? const Color(0xFF5EA8FF) : const Color(0xFF1D6CE0);

    final badges = <Widget>[
      switch (v.eligibility) {
        PlannerEligibility.eligible => _badge(_t('Felvehető', 'Eligible'), green, icon: Icons.check_circle_rounded),
        PlannerEligibility.eligibleIfPass => _badge(
            _t('ha teljesíted a folyamatban lévőket', 'if you pass your current subjects'),
            blue,
            icon: Icons.hourglass_top_rounded,
          ),
        _ => _badge(
            v.missing.isEmpty
                ? _t('Zárolt', 'Locked')
                : '${_t("Hiányzik", "Missing")}: ${v.missing.join(', ')}',
            theme.errorRed,
            icon: Icons.lock_outline_rounded,
          ),
      },
      if (s.isRegistered) _badge(_t('Felvéve', 'Registered'), theme.secondary),
      if (v.hasExtraRules) _badge(_t('+ további feltétel', '+ other rule'), AppColors.mutedText(0.6)),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: locked && !selected ? 0.7 : 1,
        child: Material(
          color: selected ? theme.secondary.withValues(alpha: 0.1) : theme.textColor.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(AppRadius.medium),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.medium),
            onTap: () => _toggleSubject(s.code),
            child: Container(
              padding: const EdgeInsets.fromLTRB(4, 8, 12, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.medium),
                border: Border.all(
                  color: selected ? theme.secondary.withValues(alpha: 0.6) : theme.textColor.withValues(alpha: 0.08),
                  width: selected ? 1.6 : 1,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: selected,
                    activeColor: theme.secondary,
                    checkColor: theme.onSecondary,
                    side: BorderSide(color: AppColors.mutedText(0.5), width: 1.5),
                    onChanged: (_) => _toggleSubject(s.code),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.name,
                            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [s.code, '${s.credits} ${_t("kredit", "credits")}', if (s.type.isNotEmpty) s.type].join(' · '),
                            style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12, fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 6),
                          Wrap(spacing: 6, runSpacing: 4, children: badges),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSubjectsBar(AppPalette theme) {
    final count = _selectedSubjects.length;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: theme.rootBackground,
          border: Border(top: BorderSide(color: theme.textColor.withValues(alpha: 0.08))),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$_selectedCredits ${_t("kredit", "credits")}',
                    style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 17),
                  ),
                  Text(
                    _t('$count tárgy kiválasztva', '$count subjects selected'),
                    style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: theme.secondary, foregroundColor: theme.onSecondary),
              onPressed: count == 0 ? null : () => _goToPlans(),
              icon: const Icon(Icons.calendar_view_week_rounded, size: 18),
              label: Text(_t('Órarendek', 'Timetables')),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Step 2: plans
  // ---------------------------------------------------------------------------

  Widget _buildPlans(AppPalette theme) {
    final progress = _courseProgress;
    if (progress != null || _solving) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: theme.secondary),
              const SizedBox(height: 16),
              Text(
                progress != null
                    ? _t('Kurzusok lekérése: ${progress.done} / ${progress.total}', 'Fetching courses: ${progress.done} / ${progress.total}')
                    : _t('Órarendek keresése...', 'Searching timetables...'),
                style: TextStyle(color: AppColors.mutedText(0.75), fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }
    final result = _result;
    if (result == null) return const SizedBox.shrink();
    final plans = result.plans;
    final plan = plans.isEmpty ? null : plans[_planIndex.clamp(0, plans.length - 1)];
    final hasPins = _selection.pinned.isNotEmpty || _selection.excluded.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _t('Telt kurzusok is', 'Include full courses'),
                style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
            ),
            if (hasPins)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: theme.secondary, visualDensity: VisualDensity.compact),
                onPressed: () async {
                  AppHaptics.lightImpact();
                  await _saveSelection(_selection.copyWith(pinned: {}, excluded: {}));
                  _solve();
                },
                child: Text(_t('Rögzítések törlése', 'Clear pins')),
              ),
            Switch(
              value: _selection.allowFull,
              activeThumbColor: theme.secondary,
              onChanged: (v) async {
                AppHaptics.lightImpact();
                await _saveSelection(_selection.copyWith(allowFull: v));
                _solve();
              },
            ),
          ],
        ),
        if (!_isDemo && _selectedSubjects.any((s) => !_freshCourses.contains(s.code)))
          _infoBanner(
            theme,
            icon: Icons.history_rounded,
            text: _t('Mentett kurzusadatok: a létszámok frissítéséhez nyomd meg a frissítést.',
                'Saved course data: tap refresh for current seat counts.'),
          ),
        if (!_allTypesRequired)
          _infoBanner(
            theme,
            icon: Icons.info_outline_rounded,
            text: _t('Ennél az intézménynél tárgyanként egy kurzus is elég.', 'At this institution one course per subject is enough.'),
          ),
        if (result.truncated)
          _infoBanner(
            theme,
            icon: Icons.warning_amber_rounded,
            color: Colors.amber.shade700,
            text: _t(
              'Túl sok kombináció: ezek a legjobbak az eddig átnézettek közül. Rögzíts néhány kurzust a pontosabb eredményhez.',
              'Too many combinations: these are the best found so far. Pin some courses for a complete search.',
            ),
          ),
        for (final u in result.unfit)
          _infoBanner(
            theme,
            icon: Icons.event_busy_rounded,
            color: theme.errorRed,
            text: '${u.name}: ${_unfitText(u)}',
          ),
        if (result.noCombination)
          _infoBanner(
            theme,
            icon: Icons.event_busy_rounded,
            color: theme.errorRed,
            text: _t(
              'A kiválasztott tárgyak páronként elférnek, de együtt nem. Hagyj ki egyet, vagy engedd a telt kurzusokat.',
              'The subjects fit in pairs but not all together. Drop one, or include full courses.',
            ),
          ),
        if (plan == null && result.unfit.isEmpty && !result.noCombination)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _t('Nincs ütközésmentes órarend.', 'No clash-free timetable.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.mutedText(0.7)),
            ),
          ),
        if (plan != null) ...[
          const SizedBox(height: 4),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: plans.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final p = plans[i];
                final active = i == _planIndex;
                return ChoiceChip(
                  selected: active,
                  showCheckmark: false,
                  selectedColor: theme.secondary.withValues(alpha: 0.2),
                  backgroundColor: theme.textColor.withValues(alpha: 0.04),
                  side: BorderSide(color: active ? theme.secondary : theme.textColor.withValues(alpha: 0.1)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.pill)),
                  label: Text(
                    '${i + 1}. · ${p.score.days} ${_t("nap", "days")} · ${_hours(p.score.gapMinutes)} ${_t("lyuk", "gap")}',
                    style: TextStyle(
                      color: active ? theme.secondary : theme.textColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  onSelected: (_) {
                    AppHaptics.lightImpact();
                    setState(() => _planIndex = i);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          _PlanWeekGrid(
            plan: plan,
            colorOf: (code) => _subjectColor(code, theme),
            dayLabel: _dayShort,
            onTap: (choice) => _showCourseSheet(choice.subjectCode, choice.course.typeKey),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.secondary,
                    side: BorderSide(color: theme.secondary.withValues(alpha: 0.5)),
                  ),
                  onPressed: () => _copyPlan(plan),
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: Text(_t('Kódok másolása', 'Copy codes')),
                ),
              ),
              if (!_isDemo && (DataCache.getInstituteUrl() ?? '').isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: theme.secondary, foregroundColor: theme.onSecondary),
                    onPressed: _openInNeptun,
                    icon: const Icon(Icons.open_in_new_rounded, size: 17),
                    label: Text(_t('Neptun', 'Neptun')),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          ..._buildChoiceList(plan, theme),
        ],
      ],
    );
  }

  List<Widget> _buildChoiceList(PlannerPlan plan, AppPalette theme) {
    final bySubject = <String, List<PlanChoice>>{};
    for (final c in plan.choices) {
      bySubject.putIfAbsent(c.subjectCode, () => []).add(c);
    }
    return [
      for (final entry in bySubject.entries)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 6),
          decoration: BoxDecoration(
            color: theme.textColor.withValues(alpha: 0.03),
            borderRadius: BorderRadius.circular(AppRadius.medium),
            border: Border(left: BorderSide(color: _subjectColor(entry.key, theme), width: 4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${entry.value.first.subjectName} · ${entry.key}',
                style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
              for (final c in entry.value)
                InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.small),
                  onTap: () => _showCourseSheet(c.subjectCode, c.course.typeKey),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${c.course.code} · ${c.course.type}'
                                '${c.alternatives.isEmpty ? '' : ' (${_t("vagy", "or")} ${c.alternatives.map((a) => a.code).join(', ')})'}',
                                style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600, fontSize: 12.5),
                              ),
                              Text(
                                [
                                  if (c.course.slots.isEmpty) _t('nincs órája', 'no classes'),
                                  ...c.course.slots.map(_slotText),
                                  if (c.course.tutor.isNotEmpty) c.course.tutor,
                                  if (c.course.maxLimit > 0) '${c.course.registered}/${c.course.maxLimit}',
                                ].join(' · '),
                                style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                        if (_selection.pinned.contains(c.course.id))
                          Icon(Icons.push_pin_rounded, size: 16, color: theme.secondary),
                        if (c.course.isFull)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: _badge(_t('Telt', 'Full'), theme.errorRed),
                          ),
                        Icon(Icons.chevron_right_rounded, color: AppColors.mutedText(0.4)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  void _showCourseSheet(String subjectCode, String typeKey) {
    AppHaptics.lightImpact();
    final theme = AppColors.getTheme();
    final all = _courses[subjectCode] ?? const <PlannerCourse>[];
    final courses = all
        .where((c) => _allTypesRequired ? c.typeKey == typeKey : !c.isExamOnly || c.typeKey == typeKey)
        .toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    final subject = _rows.where((s) => s.code == subjectCode).firstOrNull;
    var changed = false;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: theme.rootBackground,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.large)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Future<void> update(PlannerSelection s) async {
            changed = true;
            await _saveSelection(s);
            setSheet(() {});
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                    child: Text(
                      subject?.name ?? subjectCode,
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 17),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Text(
                      _t(
                        'Rögzíts egy kurzust, hogy minden változatban az legyen, vagy zárd ki.',
                        'Pin a course to use it in every plan, or exclude it.',
                      ),
                      style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final c in courses)
                          ListTile(
                            dense: true,
                            title: Text(
                              '${c.code} · ${c.type}${c.language.isNotEmpty ? ' · ${c.language}' : ''}',
                              style: TextStyle(
                                color: _selection.excluded.contains(c.id) ? AppColors.mutedText(0.45) : theme.textColor,
                                fontWeight: FontWeight.w700,
                                decoration: _selection.excluded.contains(c.id) ? TextDecoration.lineThrough : null,
                              ),
                            ),
                            subtitle: Text(
                              [
                                if (c.slots.isEmpty) _t('nincs órája', 'no classes'),
                                ...c.slots.map(_slotText),
                                if (c.tutor.isNotEmpty) c.tutor,
                                if (c.maxLimit > 0)
                                  '${c.registered}/${c.maxLimit}${c.isFull ? ' · ${_t("telt", "full")}' : ''}',
                              ].join(' · '),
                              style: TextStyle(
                                color: c.isFull ? theme.errorRed : AppColors.mutedText(0.6),
                                fontSize: 11.5,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: _t('Rögzítés', 'Pin'),
                                  icon: Icon(
                                    _selection.pinned.contains(c.id) ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                                    color: _selection.pinned.contains(c.id) ? theme.secondary : AppColors.mutedText(0.5),
                                  ),
                                  onPressed: () {
                                    AppHaptics.lightImpact();
                                    final pinned = {..._selection.pinned};
                                    final excluded = {..._selection.excluded}..remove(c.id);
                                    if (!pinned.remove(c.id)) pinned.add(c.id);
                                    update(_selection.copyWith(pinned: pinned, excluded: excluded));
                                  },
                                ),
                                IconButton(
                                  tooltip: _t('Kizárás', 'Exclude'),
                                  icon: Icon(
                                    Icons.block_rounded,
                                    color: _selection.excluded.contains(c.id) ? theme.errorRed : AppColors.mutedText(0.5),
                                  ),
                                  onPressed: () {
                                    AppHaptics.lightImpact();
                                    final excluded = {..._selection.excluded};
                                    final pinned = {..._selection.pinned}..remove(c.id);
                                    if (!excluded.remove(c.id)) excluded.add(c.id);
                                    update(_selection.copyWith(pinned: pinned, excluded: excluded));
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      if (changed && mounted) _solve();
    });
  }
}

/// Compact Mon–Fri (Sat/Sun when used) grid of one plan.
class _PlanWeekGrid extends StatelessWidget {
  final PlannerPlan plan;
  final Color Function(String subjectCode) colorOf;
  final String Function(int day) dayLabel;
  final void Function(PlanChoice choice) onTap;

  const _PlanWeekGrid({
    required this.plan,
    required this.colorOf,
    required this.dayLabel,
    required this.onTap,
  });

  static const double _hourHeight = 38;
  static const double _timeColumn = 34;
  static const double _minDayWidth = 60;
  static const double _header = 24;

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final slots = plan.slots.toList();
    final lastDay = slots.fold<int>(5, (m, e) => math.max(m, e.slot.day));
    final days = [for (var d = 1; d <= lastDay; d++) d];
    var startHour = 8;
    var endHour = 16;
    if (slots.isNotEmpty) {
      startHour = slots.map((e) => e.slot.start ~/ 60).reduce(math.min);
      endHour = slots.map((e) => (e.slot.end + 59) ~/ 60).reduce(math.max);
    }
    if (endHour <= startHour) endHour = startHour + 1;
    final height = _header + (endHour - startHour) * _hourHeight;

    return LayoutBuilder(builder: (context, constraints) {
      final width = math.max(constraints.maxWidth, _timeColumn + days.length * _minDayWidth);
      final dayWidth = (width - _timeColumn) / days.length;
      double top(int minutes) => _header + (minutes - startHour * 60) / 60 * _hourHeight;

      final grid = SizedBox(
        width: width,
        height: height,
        child: Stack(
          children: [
            for (var h = startHour; h <= endHour; h++) ...[
              Positioned(
                left: _timeColumn,
                right: 0,
                top: top(h * 60),
                child: Container(height: 1, color: theme.textColor.withValues(alpha: 0.07)),
              ),
              if (h < endHour)
                Positioned(
                  left: 0,
                  width: _timeColumn - 4,
                  top: top(h * 60) - 1,
                  child: Text(
                    '$h',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 10, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
            for (var i = 0; i < days.length; i++)
              Positioned(
                left: _timeColumn + i * dayWidth,
                width: dayWidth,
                top: 0,
                height: _header - 4,
                child: Center(
                  child: Text(
                    dayLabel(days[i]),
                    style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 12),
                  ),
                ),
              ),
            for (final e in slots)
              if (e.slot.day <= lastDay)
                Positioned(
                  left: _timeColumn + (e.slot.day - 1) * dayWidth + 2,
                  width: dayWidth - 4,
                  top: top(e.slot.start) + 1,
                  height: math.max(14.0, top(e.slot.end) - top(e.slot.start) - 2),
                  child: _block(e.choice, e.slot, theme),
                ),
          ],
        ),
      );

      return width > constraints.maxWidth
          ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: grid)
          : grid;
    });
  }

  Widget _block(PlanChoice choice, ClassSlot slot, AppPalette theme) {
    final color = colorOf(choice.subjectCode);
    return Material(
      color: color.withValues(alpha: theme.basedOnDark ? 0.22 : 0.16),
      borderRadius: BorderRadius.circular(AppRadius.small),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.small),
        onTap: () => onTap(choice),
        child: Container(
          padding: const EdgeInsets.fromLTRB(5, 3, 3, 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.small),
            border: Border(left: BorderSide(color: color, width: 3)),
          ),
          child: ClipRect(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  choice.subjectName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 10, height: 1.15),
                ),
                Text(
                  '${choice.course.code} · ${choice.course.type}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 9, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
