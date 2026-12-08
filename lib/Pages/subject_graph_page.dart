import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../subject_graph.dart';

class SubjectGraphPage extends StatefulWidget {
  final List<GraphSubject>? initialSubjects;

  const SubjectGraphPage({super.key, this.initialSubjects});

  @override
  State<SubjectGraphPage> createState() => _SubjectGraphPageState();
}

class _SubjectGraphPageState extends State<SubjectGraphPage> {
  static const double _cardWidth = 176.0;
  static const double _cardHeight = 88.0;
  static const double _columnGap = 64.0;
  static const double _rowGap = 14.0;
  static const double _headerHeight = 42.0;
  static const double _canvasPadding = 20.0;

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
                                '${subject.code} · ${subject.credits} ${_t("kredit", "credits")} · ${subject.recommendedSemester}. ${_t("félév", "semester")}'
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
                                  Text(
                                    '${pre?.name ?? edge.prerequisiteCode} · $strengthTag$orTag',
                                    style: TextStyle(
                                      color: theme.textColor,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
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
    final cardRects = <String, Rect>{};
    final semesterEntries = columns.entries.toList();
    var maxRows = 1;
    for (int colIdx = 0; colIdx < semesterEntries.length; colIdx++) {
      final list = semesterEntries[colIdx].value;
      if (list.length > maxRows) maxRows = list.length;
      final left = _canvasPadding + colIdx * (_cardWidth + _columnGap);
      for (int rowIdx = 0; rowIdx < list.length; rowIdx++) {
        final top = _canvasPadding + _headerHeight + rowIdx * (_cardHeight + _rowGap);
        cardRects[list[rowIdx].code] = Rect.fromLTWH(left, top, _cardWidth, _cardHeight);
      }
    }

    final canvasWidth = math.max(
      MediaQuery.of(context).size.width,
      _canvasPadding * 2 +
          semesterEntries.length * _cardWidth +
          math.max(0, semesterEntries.length - 1) * _columnGap,
    );
    final canvasHeight = math.max(
      420.0,
      _canvasPadding * 2 +
          _headerHeight +
          maxRows * _cardHeight +
          math.max(0, maxRows - 1) * _rowGap +
          24,
    );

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

                            // Semester column headers
                            for (int colIdx = 0; colIdx < semesterEntries.length; colIdx++)
                              Positioned(
                                left: _canvasPadding + colIdx * (_cardWidth + _columnGap),
                                top: _canvasPadding,
                                width: _cardWidth,
                                height: _headerHeight - 8,
                                child: Container(
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: theme.textColor.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(AppRadius.pill),
                                  ),
                                  child: Text(
                                    '${semesterEntries[colIdx].key}. ${_t("félév", "Semester")}',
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

          final start = Offset(sourceRect.right, sourceRect.center.dy);
          final end = Offset(targetRect.left, targetRect.center.dy);
          final dx = math.max(36.0, (end.dx - start.dx).abs() * 0.45);
          final path = Path()
            ..moveTo(start.dx, start.dy)
            ..cubicTo(
              start.dx + dx,
              start.dy,
              end.dx - dx,
              end.dy,
              end.dx,
              end.dy,
            );

          if (edge.strength == PrerequisiteStrength.weak) {
            _drawDashedPath(canvas, path, paint);
          } else {
            canvas.drawPath(path, paint);
          }

          if (isHighlighted) {
            _drawArrowHead(canvas, end, color);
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

  void _drawArrowHead(Canvas canvas, Offset tip, Color color) {
    final arrowPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - 7, tip.dy - 4.5)
      ..lineTo(tip.dx - 7, tip.dy + 4.5)
      ..close();
    canvas.drawPath(path, arrowPaint);
  }

  @override
  bool shouldRepaint(covariant _GraphEdgesPainter oldDelegate) {
    return oldDelegate.selectedCode != selectedCode ||
        oldDelegate.subjects != subjects ||
        oldDelegate.defaultLineColor != defaultLineColor ||
        oldDelegate.upstreamColor != upstreamColor ||
        oldDelegate.downstreamColor != downstreamColor;
  }
}
