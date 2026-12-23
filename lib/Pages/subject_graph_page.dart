import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../storage.dart' show DataCache;
import '../subject_graph.dart';
import 'semester_planner_page.dart';

class SubjectGraphPage extends StatefulWidget {
  final List<GraphSubject>? initialSubjects;

  const SubjectGraphPage({super.key, this.initialSubjects});

  @override
  State<SubjectGraphPage> createState() => _SubjectGraphPageState();
}

class _SubjectGraphPageState extends State<SubjectGraphPage> {
  static const double _cardWidth = 176.0;
  /// Grows with the system font size, so the code and two-line name still fit.
  double get _cardHeight => 88.0 * (MediaQuery.textScalerOf(context).scale(12.5) / 12.5).clamp(1.0, 2.0);
  static const double _columnGap = 64.0;
  static const double _rowGap = 14.0;
  static const double _headerHeight = 42.0;
  static const double _canvasPadding = 20.0;
  // Electives sit in rows under the semester columns.
  static const double _electiveSectionGap = 48.0;
  static const double _electiveGap = 24.0;

  final TransformationController _transformController = TransformationController();
  List<GraphSubject> _subjects = [];
  bool _loading = true;
  bool _syncing = false;
  bool _isDemo = false;
  String? _curriculumName;
  DateTime? _syncedAt;
  SubjectGraphSyncProgress? _syncProgress;
  String? _selectedCode;
  final Set<String> _simulatedPassed = {};

  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _hu ? hu : en;
  /// Electives that build on other electives go after them, so those lines run
  /// left to right; within a level, each sits roughly under the column its
  /// prerequisites are in, which keeps the lines coming down short.
  List<GraphSubject> _orderElectives(List<GraphSubject> electives, Map<String, Rect> columnRects) {
    final byCode = {for (final e in electives) e.code: e};
    final depth = <String, int>{};
    int depthOf(String code, Set<String> visiting) {
      final known = depth[code];
      if (known != null) return known;
      if (!visiting.add(code)) return 0; // cycle guard
      var d = 0;
      for (final edge in byCode[code]!.prerequisites) {
        if (byCode.containsKey(edge.prerequisiteCode)) {
          d = math.max(d, depthOf(edge.prerequisiteCode, visiting) + 1);
        }
      }
      visiting.remove(code);
      return depth[code] = d;
    }

    double anchor(GraphSubject s) {
      final xs = [
        for (final e in s.prerequisites)
          if (columnRects[e.prerequisiteCode] != null) columnRects[e.prerequisiteCode]!.center.dx,
      ];
      return xs.isEmpty ? double.infinity : xs.reduce((a, b) => a + b) / xs.length;
    }

    for (final e in electives) {
      depthOf(e.code, <String>{});
    }
    return [...electives]
      ..sort((a, b) {
        final byDepth = depth[a.code]!.compareTo(depth[b.code]!);
        if (byDepth != 0) return byDepth;
        final byAnchor = anchor(a).compareTo(anchor(b));
        if (byAnchor != 0) return byAnchor;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  String _semesterLabel(int semester) => semester == GraphSubject.electiveSemester
      ? _t('Választható', 'Electives')
      : '$semester. ${_t("félév", "semester")}';

  @override
  void initState() {
    super.initState();
    _load(force: false);
  }

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  Future<void> _load({required bool force}) async {
    if (widget.initialSubjects != null) {
      setState(() {
        _subjects = widget.initialSubjects!;
        _isDemo = false;
        _loading = false;
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      if (_subjects.isEmpty) _loading = true;
      _syncing = true;
      _syncProgress = null;
    });

    final result = await SubjectGraphRepository.loadOrSync(
      force: force,
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _syncProgress = progress);
      },
    );

    if (!mounted) return;
    setState(() {
      _subjects = result.subjects;
      _isDemo = result.isDemo;
      _curriculumName = result.curriculumName;
      _syncedAt = result.syncedAt;
      _loading = false;
      _syncing = false;
      _syncProgress = null;
    });
  }

  String _progressText(SubjectGraphSyncProgress p) {
    if (p.stage == 'curriculum') {
      return _t('Mintatanterv lekérése...', 'Fetching curriculum...');
    }
    if (p.stage == 'taken') {
      return _t('Felvett tárgyak és jegyek lekérése...', 'Fetching taken subjects & grades...');
    }
    if (p.total > 0) {
      return _t(
        'Előkövetelmények szinkronizálása: ${p.completed} / ${p.total}',
        'Syncing prerequisites: ${p.completed} / ${p.total}',
      );
    }
    return _t('Szinkronizálás...', 'Syncing...');
  }

  Color _enrolledColor(AppPalette theme) =>
      theme.basedOnDark ? const Color(0xFF5EA8FF) : const Color(0xFF1D6CE0);

  Color _statusAccent(SubjectStatus status, AppPalette theme) {
    return switch (status) {
      SubjectStatus.completed => theme.currentClassGreen,
      SubjectStatus.enrolled => _enrolledColor(theme),
      SubjectStatus.available => theme.secondary,
      SubjectStatus.locked => AppColors.mutedText(0.5),
    };
  }

  String _statusLabel(SubjectStatus status, {bool isSimulated = false}) {
    if (isSimulated) {
      return _t('Szimulált (teljesített)', 'Simulated (passed)');
    }
    return switch (status) {
      SubjectStatus.completed => _t('Teljesített', 'Completed'),
      SubjectStatus.enrolled => _t('Folyamatban', 'Enrolled'),
      SubjectStatus.available => _t('Felvehető', 'Available'),
      SubjectStatus.locked => _t('Zárolt', 'Locked'),
    };
  }

  IconData _statusIcon(SubjectStatus status, {bool isSimulated = false}) {
    if (isSimulated) return Icons.auto_awesome_rounded;
    return switch (status) {
      SubjectStatus.completed => Icons.check_circle_rounded,
      SubjectStatus.enrolled => Icons.play_circle_filled_rounded,
      SubjectStatus.available => Icons.radio_button_unchecked_rounded,
      SubjectStatus.locked => Icons.lock_outline_rounded,
    };
  }

  void _onCardTap(GraphSubject subject, SubjectGraphEngine engine) {
    AppHaptics.lightImpact();
    setState(() {
      _selectedCode = subject.code;
    });
    _showSubjectSheet(subject, engine);
  }

  void _showSubjectSheet(GraphSubject subject, SubjectGraphEngine engine) {
    final theme = AppColors.getTheme();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: theme.rootBackground,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.large)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final statuses = engine.computeStatuses(simulatedPassed: _simulatedPassed);
            final status = statuses[subject.code] ?? subject.baseStatus;
            final isRealCompleted = subject.baseStatus == SubjectStatus.completed;
            final isSimulated = !isRealCompleted && _simulatedPassed.contains(subject.code);
            final accent = _statusAccent(status, theme);
            final downstream = engine.downstreamDependents(subject.code);
            final upstream = engine.upstreamPrerequisites(subject.code);

            return SafeArea(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: theme.textColor.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  subject.name,
                                  style: TextStyle(
                                    color: theme.textColor,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 18,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${subject.code} · ${subject.credits} ${_t("kredit", "credits")} · ${_semesterLabel(subject.recommendedSemester)}'
                                  '${subject.grade > 0 ? " · ${_t("Jegy", "Grade")}: ${subject.grade}" : ""}'
                                  '${subject.requirementType.isNotEmpty ? " · ${subject.requirementType}" : ""}',
                                  style: TextStyle(
                                    color: AppColors.mutedText(0.65),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(AppRadius.pill),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(_statusIcon(status, isSimulated: isSimulated), size: 14, color: accent),
                                const SizedBox(width: 5),
                                Text(
                                  _statusLabel(status, isSimulated: isSimulated),
                                  style: TextStyle(
                                    color: accent,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _t('Előkövetelmények', 'Prerequisites'),
                        style: TextStyle(
                          color: theme.textColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (subject.prerequisites.isEmpty && subject.rawPrerequisiteText.isEmpty)
                        Text(
                          _t('Nincs előkövetelmény.', 'No prerequisites.'),
                          style: TextStyle(color: AppColors.mutedText(0.65), fontSize: 13),
                        )
                      else ...[
                        if (subject.prerequisites.isNotEmpty)
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: subject.prerequisites.map((edge) {
                              final pre = engine.byCode(edge.prerequisiteCode);
                              final preStatus = statuses[edge.prerequisiteCode];
                              final met = edge.strength == PrerequisiteStrength.strong
                                  ? preStatus == SubjectStatus.completed
                                  : (preStatus == SubjectStatus.completed ||
                                      preStatus == SubjectStatus.enrolled);
                              final strengthTag = edge.strength == PrerequisiteStrength.weak
                                  ? _t('gyenge', 'weak')
                                  : _t('erős', 'strong');
                              final orTag = edge.orGroup > 0 ? ' (${_t("VAGY", "OR")})' : '';
                              final chipColor = met ? theme.currentClassGreen : theme.errorRed;
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: chipColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(AppRadius.small),
                                  border: Border.all(color: chipColor.withValues(alpha: 0.35)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      met ? Icons.check_rounded : Icons.close_rounded,
                                      size: 14,
                                      color: chipColor,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        '${pre?.name ?? edge.prerequisiteCode} · $strengthTag$orTag',
                                        style: TextStyle(
                                          color: theme.textColor,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        if (subject.hasUnparsedRules && subject.rawPrerequisiteText.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: theme.textColor.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(AppRadius.small),
                            ),
                            child: Text(
                              '${_t("További feltétel", "Additional rule")}: ${subject.rawPrerequisiteText}',
                              style: TextStyle(color: AppColors.mutedText(0.75), fontSize: 12),
                            ),
                          ),
                        ],
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Icon(Icons.account_tree_outlined, size: 16, color: theme.secondary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _t(
                                '${upstream.length} előfeltétel · ${downstream.length} későbbi tárgy épül rá',
                                '${upstream.length} upstream · ${downstream.length} downstream courses depend on it',
                              ),
                              style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                      if (!isRealCompleted) ...[
                        const SizedBox(height: 14),
                        Divider(color: theme.textColor.withValues(alpha: 0.08)),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          activeThumbColor: theme.secondary,
                          title: Text(
                            _t('Mi lenne, ha teljesíteném? (Szimuláció)', 'What-if: mark as planned/passed'),
                            style: TextStyle(
                              color: theme.textColor,
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            _t(
                              'Ideiglenesen teljesítettként kezeli a tárgyat, hogy lásd, mik nyílnak meg.',
                              'Temporarily marks this course passed to preview which future courses unlock.',
                            ),
                            style: TextStyle(color: AppColors.mutedText(0.65), fontSize: 12),
                          ),
                          value: isSimulated,
                          onChanged: (val) {
                            AppHaptics.lightImpact();
                            setState(() {
                              if (val) {
                                _simulatedPassed.add(subject.code);
                              } else {
                                _simulatedPassed.remove(subject.code);
                              }
                            });
                            setSheetState(() {});
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _legendChip(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: AppColors.mutedText(0.75),
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildSubjectCard({
    required GraphSubject subject,
    required SubjectStatus status,
    required bool isSimulated,
    required bool isNewlyUnlocked,
    required bool isSelected,
    required bool isUpstream,
    required bool isDownstream,
    required bool isDimmed,
    required AppPalette theme,
    required VoidCallback onTap,
  }) {
    final accent = _statusAccent(status, theme);
    final borderColor = isSelected
        ? theme.primary
        : isDownstream
            ? theme.errorRed
            : isUpstream
                ? theme.secondary
                : status == SubjectStatus.locked
                    ? theme.textColor.withValues(alpha: 0.1)
                    : accent.withValues(alpha: 0.55);

    final bgColor = status == SubjectStatus.locked
        ? theme.textColor.withValues(alpha: 0.025)
        : accent.withValues(alpha: theme.basedOnDark ? 0.11 : 0.09);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: isDimmed ? 0.25 : (status == SubjectStatus.locked && !isSelected && !isDownstream ? 0.65 : 1.0),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.medium),
          onTap: onTap,
          child: Container(
            width: _cardWidth,
            height: _cardHeight,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.rootBackground,
              borderRadius: BorderRadius.circular(AppRadius.medium),
              border: Border.all(
                color: borderColor,
                width: (isSelected || isUpstream || isDownstream) ? 2.0 : 1.2,
              ),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: theme.primary.withValues(alpha: 0.28),
                        blurRadius: 10,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(AppRadius.small),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        _statusIcon(status, isSimulated: isSimulated),
                        size: 14,
                        color: accent,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          subject.code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.mutedText(0.7),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (isNewlyUnlocked)
                        Icon(Icons.lock_open_rounded, size: 13, color: theme.currentClassGreen)
                      else
                        Text(
                          '${subject.credits} cr',
                          style: TextStyle(
                            color: AppColors.mutedText(0.65),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                  Text(
                    subject.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      height: 1.2,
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

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final engine = SubjectGraphEngine(_subjects);
    final columns = engine.columnsBySemester();
    final statuses = engine.computeStatuses(simulatedPassed: _simulatedPassed);
    final newlyUnlocked = engine.newlyUnlockedBySimulation(_simulatedPassed);
    final upstream = _selectedCode != null ? engine.upstreamPrerequisites(_selectedCode!) : const <String>{};
    final downstream = _selectedCode != null ? engine.downstreamDependents(_selectedCode!) : const <String>{};

    // Compute deterministic card Rects for both Positioned cards and CustomPainter edges.
    // Semester columns run left to right. Electives have no recommended semester, so
    // as a last column every line into them crossed the whole graph; they go in rows
    // underneath instead, and their lines come down from the columns.
    final cardRects = <String, Rect>{};
    final semesterEntries =
        columns.entries.where((e) => e.key != GraphSubject.electiveSemester).toList();
    final electives = columns[GraphSubject.electiveSemester] ?? const <GraphSubject>[];
    var maxRows = 0;
    for (int colIdx = 0; colIdx < semesterEntries.length; colIdx++) {
      final list = semesterEntries[colIdx].value;
      if (list.length > maxRows) maxRows = list.length;
      final left = _canvasPadding + colIdx * (_cardWidth + _columnGap);
      for (int rowIdx = 0; rowIdx < list.length; rowIdx++) {
        final top = _canvasPadding + _headerHeight + rowIdx * (_cardHeight + _rowGap);
        cardRects[list[rowIdx].code] = Rect.fromLTWH(left, top, _cardWidth, _cardHeight);
      }
    }

    final columnsWidth = semesterEntries.length * _cardWidth +
        math.max(0, semesterEntries.length - 1) * _columnGap;
    final columnsBottom = _canvasPadding +
        _headerHeight +
        maxRows * _cardHeight +
        math.max(0, maxRows - 1) * _rowGap;
    // As wide as the columns (at least one card), so a long elective list wraps
    // instead of zooming the whole graph out.
    final electivesPerRow = math.max(
      1,
      ((math.max(columnsWidth, _cardWidth) + _electiveGap) / (_cardWidth + _electiveGap)).floor(),
    );
    final electiveHeaderTop =
        semesterEntries.isEmpty ? _canvasPadding : columnsBottom + _electiveSectionGap;
    final electiveTop = electiveHeaderTop + _headerHeight;
    final orderedElectives = _orderElectives(electives, cardRects);
    for (int i = 0; i < orderedElectives.length; i++) {
      final row = i ~/ electivesPerRow;
      final col = i % electivesPerRow;
      cardRects[orderedElectives[i].code] = Rect.fromLTWH(
        _canvasPadding + col * (_cardWidth + _electiveGap),
        electiveTop + row * (_cardHeight + _rowGap),
        _cardWidth,
        _cardHeight,
      );
    }
    final electiveRows = (orderedElectives.length / electivesPerRow).ceil();
    final electiveCodes = {for (final e in orderedElectives) e.code};

    final contentBottom = orderedElectives.isEmpty
        ? columnsBottom
        : electiveTop + electiveRows * _cardHeight + math.max(0, electiveRows - 1) * _rowGap;
    final canvasWidth = math.max(
      MediaQuery.of(context).size.width,
      _canvasPadding * 2 +
          math.max(
            columnsWidth,
            math.min(orderedElectives.length, electivesPerRow) * (_cardWidth + _electiveGap) - _electiveGap,
          ),
    );
    final canvasHeight = math.max(420.0, contentBottom + _canvasPadding + 24);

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
          _t('Tárgygráf', 'Subject Graph'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
        ),
        actions: [
          if (DataCache.getShowSemesterPlanner())
            IconButton(
              tooltip: _t('Félév tervező', 'Semester planner'),
              icon: Icon(Icons.edit_calendar_rounded, color: theme.secondary),
              onPressed: () {
                AppHaptics.lightImpact();
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SemesterPlannerPage(
                      graphSubjects: _subjects,
                      isDemo: _isDemo,
                    ),
                  ),
                );
              },
            ),
          if (_selectedCode != null)
            IconButton(
              tooltip: _t('Kijelölés törlése', 'Clear selection'),
              icon: Icon(Icons.deselect_rounded, color: theme.secondary),
              onPressed: () => setState(() => _selectedCode = null),
            ),
          IconButton(
            tooltip: _t('Frissítés Neptunból', 'Sync from Neptun'),
            icon: Icon(
              Icons.sync_rounded,
              color: _syncing ? AppColors.mutedText(0.4) : theme.secondary,
            ),
            onPressed: _syncing
                ? null
                : () {
                    AppHaptics.lightImpact();
                    _load(force: true);
                  },
          ),
          IconButton(
            tooltip: _t('Nézet alaphelyzetbe', 'Reset zoom'),
            icon: Icon(Icons.center_focus_strong_rounded, color: theme.textColor),
            onPressed: () {
              AppHaptics.lightImpact();
              _transformController.value = Matrix4.identity();
            },
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: theme.secondary),
                    if (_syncProgress != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _progressText(_syncProgress!),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.mutedText(0.75), fontSize: 13),
                      ),
                      if (_syncProgress!.fraction != null) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          child: LinearProgressIndicator(
                            value: _syncProgress!.fraction,
                            color: theme.secondary,
                            backgroundColor: theme.textColor.withValues(alpha: 0.1),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            )
          : _subjects.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.account_tree_outlined, size: 48, color: AppColors.mutedText(0.45)),
                        const SizedBox(height: 14),
                        Text(
                          _t(
                            'Még nincs betöltött mintatanterv vagy tárgyadat. Szinkronizálj a Neptunból a tárgygráf felépítéséhez.',
                            'No curriculum or subject data loaded yet. Sync from Neptun to build your prerequisite graph.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 14),
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: theme.secondary,
                            foregroundColor: theme.onSecondary,
                          ),
                          onPressed: _syncing ? null : () => _load(force: true),
                          icon: const Icon(Icons.sync_rounded, size: 18),
                          label: Text(_t('Szinkronizálás Neptunból', 'Sync from Neptun')),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
              children: [
                if (_syncing && _syncProgress != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _progressText(_syncProgress!),
                          style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 11.5),
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          child: LinearProgressIndicator(
                            value: _syncProgress!.fraction,
                            minHeight: 3,
                            color: theme.secondary,
                            backgroundColor: theme.textColor.withValues(alpha: 0.1),
                          ),
                        ),
                      ],
                    ),
                  ),
                // Legend + curriculum / demo badge
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 6,
                          children: [
                            _legendChip(theme.currentClassGreen, _t('Teljesített', 'Completed')),
                            _legendChip(_enrolledColor(theme), _t('Folyamatban', 'Enrolled')),
                            _legendChip(theme.secondary, _t('Felvehető', 'Available')),
                            _legendChip(AppColors.mutedText(0.5), _t('Zárolt', 'Locked')),
                          ],
                        ),
                      ),
                      if (_isDemo)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: theme.secondary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            _t('Demó', 'Demo'),
                            style: TextStyle(
                              color: theme.secondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      else if (_curriculumName != null && _curriculumName!.isNotEmpty)
                        Flexible(
                          child: Text(
                            _curriculumName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.mutedText(0.6),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      else if (_syncedAt != null)
                        Text(
                          '${_syncedAt!.hour.toString().padLeft(2, '0')}:${_syncedAt!.minute.toString().padLeft(2, '0')}',
                          style: TextStyle(
                            color: AppColors.mutedText(0.55),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),

                // What-if simulation banner
                if (_simulatedPassed.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: theme.secondary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(AppRadius.medium),
                      border: Border.all(color: theme.secondary.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded, size: 17, color: theme.secondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _t(
                              'Szimuláció: ${_simulatedPassed.length} tárgy · ${newlyUnlocked.length} új tárgy nyílt meg',
                              'What-if: ${_simulatedPassed.length} planned · ${newlyUnlocked.length} courses unlocked',
                            ),
                            style: TextStyle(
                              color: theme.textColor,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: theme.secondary,
                          ),
                          onPressed: () {
                            AppHaptics.lightImpact();
                            setState(() => _simulatedPassed.clear());
                          },
                          child: Text(_t('Visszaállít', 'Reset')),
                        ),
                      ],
                    ),
                  ),

                // Interactive pannable & zoomable semester-column graph
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      if (_selectedCode != null) {
                        setState(() => _selectedCode = null);
                      }
                    },
                    child: InteractiveViewer(
                      transformationController: _transformController,
                      constrained: false,
                      boundaryMargin: const EdgeInsets.all(60),
                      minScale: 0.45,
                      maxScale: 1.8,
                      child: SizedBox(
                        width: canvasWidth,
                        height: canvasHeight,
                        child: Stack(
                          children: [
                            // Curved prerequisite connection lines behind cards
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _GraphEdgesPainter(
                                  subjects: _subjects,
                                  cardRects: cardRects,
                                  bottomRowCodes: electiveCodes,
                                  selectedCode: _selectedCode,
                                  upstream: upstream,
                                  downstream: downstream,
                                  defaultLineColor: theme.textColor.withValues(alpha: 0.15),
                                  dimmedLineColor: theme.textColor.withValues(alpha: 0.05),
                                  upstreamColor: theme.secondary,
                                  downstreamColor: theme.errorRed,
                                ),
                              ),
                            ),

                            // Semester column headers, and the electives' header above their rows
                            for (final header in [
                              for (int colIdx = 0; colIdx < semesterEntries.length; colIdx++)
                                (
                                  left: _canvasPadding + colIdx * (_cardWidth + _columnGap),
                                  top: _canvasPadding,
                                  label: _semesterLabel(semesterEntries[colIdx].key),
                                ),
                              if (orderedElectives.isNotEmpty)
                                (
                                  left: _canvasPadding,
                                  top: electiveHeaderTop,
                                  label: _semesterLabel(GraphSubject.electiveSemester),
                                ),
                            ])
                              Positioned(
                                left: header.left,
                                top: header.top,
                                width: _cardWidth,
                                height: _headerHeight - 8,
                                child: Container(
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: theme.textColor.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(AppRadius.pill),
                                  ),
                                  child: Text(
                                    header.label,
                                    style: TextStyle(
                                      color: theme.textColor,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                              ),

                            // Subject cards
                            for (final subject in _subjects)
                              if (cardRects.containsKey(subject.code))
                                Positioned(
                                  left: cardRects[subject.code]!.left,
                                  top: cardRects[subject.code]!.top,
                                  child: _buildSubjectCard(
                                    subject: subject,
                                    status: statuses[subject.code] ?? subject.baseStatus,
                                    isSimulated: subject.baseStatus != SubjectStatus.completed &&
                                        _simulatedPassed.contains(subject.code),
                                    isNewlyUnlocked: newlyUnlocked.contains(subject.code),
                                    isSelected: _selectedCode == subject.code,
                                    isUpstream: upstream.contains(subject.code),
                                    isDownstream: downstream.contains(subject.code),
                                    isDimmed: _selectedCode != null &&
                                        _selectedCode != subject.code &&
                                        !upstream.contains(subject.code) &&
                                        !downstream.contains(subject.code),
                                    theme: theme,
                                    onTap: () => _onCardTap(subject, engine),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _GraphEdgesPainter extends CustomPainter {
  final List<GraphSubject> subjects;
  final Map<String, Rect> cardRects;

  /// Cards in the rows under the columns (electives): lines enter them from the top.
  final Set<String> bottomRowCodes;
  final String? selectedCode;
  final Set<String> upstream;
  final Set<String> downstream;
  final Color defaultLineColor;
  final Color dimmedLineColor;
  final Color upstreamColor;
  final Color downstreamColor;

  _GraphEdgesPainter({
    required this.subjects,
    required this.cardRects,
    this.bottomRowCodes = const {},
    required this.selectedCode,
    required this.upstream,
    required this.downstream,
    required this.defaultLineColor,
    required this.dimmedLineColor,
    required this.upstreamColor,
    required this.downstreamColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final hasSelection = selectedCode != null;

    // Draw muted/default edges first, then highlighted edges on top so active paths stay crisp.
    for (final pass in [false, true]) {
      for (final target in subjects) {
        final targetRect = cardRects[target.code];
        if (targetRect == null) continue;

        for (final edge in target.prerequisites) {
          final sourceRect = cardRects[edge.prerequisiteCode];
          if (sourceRect == null) continue;

          final isUpstreamEdge = hasSelection &&
              (target.code == selectedCode || upstream.contains(target.code)) &&
              upstream.contains(edge.prerequisiteCode);
          final isDownstreamEdge = hasSelection &&
              (edge.prerequisiteCode == selectedCode || downstream.contains(edge.prerequisiteCode)) &&
              downstream.contains(target.code);
          final isHighlighted = isUpstreamEdge || isDownstreamEdge;

          if (pass != isHighlighted) continue;

          final color = isDownstreamEdge
              ? downstreamColor
              : isUpstreamEdge
                  ? upstreamColor
                  : (hasSelection ? dimmedLineColor : defaultLineColor);

          final paint = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = isHighlighted ? 2.4 : 1.4
            ..strokeCap = StrokeCap.round;

          final route = _route(
            sourceRect,
            targetRect,
            sourceInRows: bottomRowCodes.contains(edge.prerequisiteCode),
            targetInRows: bottomRowCodes.contains(target.code),
          );
          final path = route.path;
          final end = route.end;

          if (edge.strength == PrerequisiteStrength.weak) {
            _drawDashedPath(canvas, path, paint);
          } else {
            canvas.drawPath(path, paint);
          }

          if (isHighlighted) {
            _drawArrowHead(canvas, end, color, angle: route.arrowAngle);
          }
        }
      }
    }
  }

  void _drawDashedPath(Canvas canvas, Path path, Paint paint) {
    const dashLength = 6.0;
    const gapLength = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashLength + gapLength;
      }
    }
  }

  /// Column to column: right side to left side. Into the elective rows: from the
  /// right side down to the top of the card. Between rows of electives: bottom to top,
  /// or side to side when they share a row.
  static ({Path path, Offset end, double arrowAngle}) _route(
    Rect source,
    Rect target, {
    required bool sourceInRows,
    required bool targetInRows,
  }) {
    final sameRow = sourceInRows && targetInRows && (source.top - target.top).abs() < 1;
    if (targetInRows && !(sameRow && source.right <= target.left)) {
      final start = sourceInRows
          ? Offset(source.center.dx, source.bottom)
          : Offset(source.right, source.center.dy);
      final end = Offset(target.center.dx, target.top);
      final dy = math.max(36.0, (end.dy - start.dy).abs() * 0.45);
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(
          sourceInRows ? start.dx : start.dx + 36.0,
          sourceInRows ? start.dy + dy : start.dy,
          end.dx,
          end.dy - dy,
          end.dx,
          end.dy,
        );
      return (path: path, end: end, arrowAngle: math.pi / 2);
    }
    if (sourceInRows && !targetInRows) {
      final start = Offset(source.center.dx, source.top);
      final end = Offset(target.left, target.center.dy);
      final dy = math.max(36.0, (start.dy - end.dy).abs() * 0.45);
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(start.dx, start.dy - dy, end.dx - 36.0, end.dy, end.dx, end.dy);
      return (path: path, end: end, arrowAngle: 0.0);
    }
    final start = Offset(source.right, source.center.dy);
    final end = Offset(target.left, target.center.dy);
    final dx = math.max(36.0, (end.dx - start.dx).abs() * 0.45);
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(start.dx + dx, start.dy, end.dx - dx, end.dy, end.dx, end.dy);
    return (path: path, end: end, arrowAngle: 0.0);
  }

  /// [angle] 0 points right, pi/2 points down.
  void _drawArrowHead(Canvas canvas, Offset tip, Color color, {double angle = 0.0}) {
    final arrowPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(-7, -4.5)
      ..lineTo(-7, 4.5)
      ..close();
    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(angle);
    canvas.drawPath(path, arrowPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GraphEdgesPainter oldDelegate) {
    return oldDelegate.selectedCode != selectedCode ||
        oldDelegate.subjects != subjects ||
        oldDelegate.bottomRowCodes.length != bottomRowCodes.length ||
        oldDelegate.defaultLineColor != defaultLineColor ||
        oldDelegate.upstreamColor != upstreamColor ||
        oldDelegate.downstreamColor != downstreamColor;
  }
}
