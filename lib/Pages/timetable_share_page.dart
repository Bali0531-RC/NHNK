import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr/qr.dart';

import '../API/api_coms.dart' as api;
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../platform_support.dart';
import '../storage.dart' as storage;
import '../timetable_share.dart';

class TimetableSharePage extends StatefulWidget {
  final List<api.CalendarEntry> entries;
  final DateTime weekStart;

  const TimetableSharePage({
    super.key,
    required this.entries,
    required this.weekStart,
  });

  @override
  State<TimetableSharePage> createState() => _TimetableSharePageState();
}

class _TimetableSharePageState extends State<TimetableSharePage>
    with SingleTickerProviderStateMixin {
  String _t(String hu, String en) =>
      AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

  late final TabController _tabController;
  final GlobalKey _posterKey = GlobalKey();
  late bool _posterDark;
  bool _exportingPng = false;

  late final String _myCode;
  late final WeeklyBusyMask _myMask;
  final List<({String label, String code, WeeklyBusyMask mask})> _friends = [];
  final TextEditingController _friendController = TextEditingController();
  String? _inputError;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _posterDark = AppColors.getTheme().basedOnDark;
    _myMask = TimetableFreeSlotCodec.encodeMask(widget.entries);
    _myCode = _myMask.toCode();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _friendController.dispose();
    super.dispose();
  }

  Color _onAccent(AppPalette theme) =>
      theme.secondary.computeLuminance() > 0.42
          ? const Color(0xFF0E1416)
          : Colors.white;

  Future<void> _exportPng() async {
    if (_exportingPng) return;
    setState(() => _exportingPng = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary =
          _posterKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 2.5);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;
      final bytes = byteData.buffer.asUint8List();

      // Opening the image is only for phones without a save dialog; cancelling
      // the dialog means the user wants nothing to happen.
      var noPicker = false;
      Object? savedUri;
      try {
        savedUri = await FilePicker.saveFile(
          dialogTitle: _t('Órarend mentése képként', 'Save timetable as PNG'),
          fileName: 'NHNK-orarend.png',
          mimeType: 'image/png',
          bytes: bytes,
        );
      } catch (_) {
        noPicker = true;
      }

      if (savedUri != null) {
        Fluttertoast.showToast(
          msg: _t('Órarend PNG elmentve!', 'Timetable PNG saved!'),
        );
        return;
      }

      if (AppPlatform.isWeb) {
        Fluttertoast.showToast(
          msg: _t('Órarend PNG letöltve!', 'Timetable PNG downloaded!'),
        );
        return;
      }

      if (!noPicker) return;

      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/NHNK-orarend.png');
      await file.writeAsBytes(bytes, flush: true);
      await OpenFilex.open(file.path, type: 'image/png');
    } catch (_) {
      Fluttertoast.showToast(
        msg: _t('Nem sikerült a PNG mentése.', 'Could not save PNG image.'),
      );
    } finally {
      if (mounted) setState(() => _exportingPng = false);
    }
  }

  void _addFriendCode(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return;
    if (code == _myCode) {
      setState(() => _inputError = _t('Ez a saját kódod.', 'That is your own code.'));
      return;
    }
    if (_friends.any((f) => f.code == code)) {
      setState(() => _inputError = _t('Már hozzáadva.', 'Already added.'));
      return;
    }
    final mask = TimetableFreeSlotCodec.decode(code);
    if (mask == null) {
      setState(() => _inputError = _t(
          'Érvénytelen NHNK1 kód. Illessz be egy érvényes QR-szöveget.',
          'Invalid NHNK1 code. Paste a valid schedule code.'));
      return;
    }
    AppHaptics.lightImpact();
    setState(() {
      _friends.add((
        label: _t('Ismerős ${_friends.length + 1}', 'Friend ${_friends.length + 1}'),
        code: code,
        mask: mask,
      ));
      _friendController.clear();
      _inputError = null;
    });
  }

  void _addDemoSampleFriend() {
    // Anchor to a known Monday so encoded weekday bit offsets are deterministic.
    final baseMonday = DateTime(2026, 3, 2);
    api.CalendarEntry slot(int dayOffset, int sh, int sm, int eh, int em) {
      return api.CalendarEntry.fromModern(
        startEpoch: DateTime(baseMonday.year, baseMonday.month, baseMonday.day + dayOffset, sh, sm)
            .millisecondsSinceEpoch,
        endEpoch: DateTime(baseMonday.year, baseMonday.month, baseMonday.day + dayOffset, eh, em)
            .millisecondsSinceEpoch,
        location: '-',
        title: 'Demo',
        eventType: 0,
        subjectCode: 'DEMO',
        teacher: '-',
        classInstanceId: '',
        taskId: '',
      );
    }

    final includeWeekend = _myMask.hasBusyOnDay(5) || _myMask.hasBusyOnDay(6);
    final entries = <api.CalendarEntry>[
      slot(0, 10, 0, 12, 0),
      slot(1, 14, 0, 16, 0),
      slot(2, 10, 0, 12, 0),
      slot(3, 8, 30, 10, 30),
      slot(4, 10, 0, 12, 0),
      if (includeWeekend) slot(5, 10, 0, 13, 0),
    ];
    final mask = TimetableFreeSlotCodec.encodeMask(entries);
    _addFriendCode(mask.toCode());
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
          tooltip: AppStrings.getCurrentLangCode() == 'hu' ? 'Vissza' : 'Back',
          icon: Icon(Icons.arrow_back_rounded, color: theme.textColor),
          onPressed: () {
            AppHaptics.lightImpact();
            Navigator.pop(context);
          },
        ),
        title: Text(
          _t('Órarend megosztása', 'Share timetable'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 19),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: theme.secondary,
          unselectedLabelColor: theme.textColor.withValues(alpha: 0.6),
          indicatorColor: theme.secondary,
          tabs: [
            Tab(icon: const Icon(Icons.image_outlined), text: _t('PNG Kép', 'PNG Image')),
            Tab(icon: const Icon(Icons.qr_code_2_rounded), text: _t('Közös lyukasóra', 'Common free slots')),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildPngTab(theme),
          _buildQrTab(theme),
        ],
      ),
    );
  }

  Widget _buildModeSegment({
    required AppPalette theme,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final onAcc = _onAccent(theme);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.medium),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? theme.secondary : theme.textColor.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(AppRadius.medium),
            border: Border.all(
              color: selected ? theme.secondary : theme.textColor.withValues(alpha: 0.16),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: selected ? onAcc : theme.textColor,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPngTab(AppPalette theme) {
    final grid = TimetableGridModel.fromEntries(widget.entries);
    final onAcc = _onAccent(theme);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          _t(
            'Személyes adatok és Neptun-kód nélkül generál tiszta heti képet az aktuális hétről.',
            'Generates a clean weekly card of the current week without personal details or Neptun IDs.',
          ),
          style: TextStyle(color: theme.textColor.withValues(alpha: 0.72), fontSize: 13),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _buildModeSegment(
              theme: theme,
              label: _t('Sötét kártya', 'Dark card'),
              selected: _posterDark,
              onTap: () => setState(() => _posterDark = true),
            ),
            const SizedBox(width: 10),
            _buildModeSegment(
              theme: theme,
              label: _t('Világos kártya', 'Light card'),
              selected: !_posterDark,
              onTap: () => setState(() => _posterDark = false),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _exportingPng ? null : _exportPng,
            style: FilledButton.styleFrom(
              backgroundColor: theme.secondary,
              foregroundColor: onAcc,
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.medium),
              ),
            ),
            icon: _exportingPng
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: onAcc),
                  )
                : const Icon(Icons.download_rounded, size: 18),
            label: Text(
              _t('PNG mentése', 'Save PNG'),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.large),
          child: FittedBox(
            fit: BoxFit.fitWidth,
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: grid.visibleWeekdays.length >= 6 ? 760 : 680,
              child: RepaintBoundary(
                key: _posterKey,
                child: _TimetablePosterCard(
                  grid: grid,
                  weekStart: widget.weekStart,
                  dark: _posterDark,
                  accent: theme.secondary,
                  hungarian: AppStrings.getCurrentLangCode() == 'hu',
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQrTab(AppPalette theme) {
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final dayNames = hu
        ? const ['', 'Hétfő', 'Kedd', 'Szerda', 'Csütörtök', 'Péntek', 'Szombat', 'Vasárnap']
        : const ['', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final masks = [_myMask, ..._friends.map((f) => f.mask)];
    final commonGaps = TimetableFreeSlotCodec.findCommonFreeSlots(masks);
    final onAcc = _onAccent(theme);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.textColor.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(AppRadius.large),
          ),
          child: Column(
            children: [
              Text(
                _t(
                  'Szervermentes közös lyukasóra: ez a QR-kód csak a foglalt idősávjaidat tartalmazza — tárgynevek és termek nélkül.',
                  'Zero-server common free slots: this QR encodes only your busy time slots — no subjects or rooms.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.textColor.withValues(alpha: 0.75), fontSize: 12.5),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                ),
                child: QrMatrixView(data: _myCode, size: 176),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: theme.textColor,
                      side: BorderSide(color: theme.textColor.withValues(alpha: 0.25)),
                    ),
                    onPressed: () async {
                      AppHaptics.lightImpact();
                      await Clipboard.setData(ClipboardData(text: _myCode));
                      Fluttertoast.showToast(
                        msg: _t('Kód másolva!', 'Schedule code copied!'),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(_t('Kód másolása', 'Copy code')),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          _t('Ismerős kódjának hozzáadása', 'Compare with friend codes'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 15),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _friendController,
                style: TextStyle(color: theme.textColor, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'NHNK1:...',
                  hintStyle: TextStyle(color: AppColors.mutedText(0.35)),
                  errorText: _inputError,
                  filled: true,
                  fillColor: theme.textColor.withValues(alpha: 0.05),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.medium),
                    borderSide: BorderSide.none,
                  ),
                ),
                onSubmitted: _addFriendCode,
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: _t('Beillesztés', 'Paste'),
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (data?.text != null) {
                  _friendController.text = data!.text!;
                  _addFriendCode(data.text!);
                }
              },
              icon: Icon(Icons.content_paste_rounded, color: theme.secondary),
            ),
            FilledButton(
              onPressed: () => _addFriendCode(_friendController.text),
              style: FilledButton.styleFrom(
                backgroundColor: theme.secondary,
                foregroundColor: onAcc,
              ),
              child: Text(_t('Hozzáad', 'Add')),
            ),
          ],
        ),
        if ((storage.DataCache.getIsDemoAccount() ?? false) && _friends.isEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: theme.textColor,
                side: BorderSide(color: theme.textColor.withValues(alpha: 0.25)),
              ),
              onPressed: _addDemoSampleFriend,
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
              label: Text(_t('Minta ismerős hozzáadása (demó)', 'Add sample friend (demo)')),
            ),
          ),
        ],
        if (_friends.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (var i = 0; i < _friends.length; i++)
                InputChip(
                  backgroundColor: theme.textColor.withValues(alpha: 0.08),
                  labelStyle: TextStyle(color: theme.textColor, fontSize: 12),
                  deleteIconColor: theme.textColor.withValues(alpha: 0.7),
                  label: Text(_friends[i].label),
                  onDeleted: () => setState(() => _friends.removeAt(i)),
                ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        Text(
          _friends.isEmpty
              ? _t('Saját szabad idősávok (08:00–20:00, min. 30 perc)',
                  'Your free slots (08:00–20:00, min. 30 min)')
              : _t('Közös szabad idősávok (${masks.length} órarend alapján)',
                  'Common free slots (${masks.length} schedules)'),
          style: TextStyle(color: theme.secondary, fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        if (commonGaps.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _t('Nincs legalább 30 perces közös szabad sáv 08:00 és 20:00 között.',
                  'No shared free slot of at least 30 minutes between 08:00 and 20:00.'),
              style: TextStyle(color: theme.textColor.withValues(alpha: 0.65), fontSize: 13),
            ),
          )
        else
          for (var day = 1; day <= 7; day++)
            if (commonGaps.any((g) => g.weekday == day)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Text(
                  dayNames[day],
                  style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final gap in commonGaps.where((g) => g.weekday == day))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: theme.secondary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(AppRadius.medium),
                      ),
                      child: Text(
                        '${gap.timeLabel} (${gap.durationMinutes} ${_t('p', 'm')})',
                        style: TextStyle(
                          color: theme.textColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ],
      ],
    );
  }
}

class QrMatrixView extends StatelessWidget {
  final String data;
  final double size;
  final Color moduleColor;

  const QrMatrixView({
    super.key,
    required this.data,
    this.size = 180,
    this.moduleColor = const Color(0xFF11181A),
  });

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M);
    final qrImage = QrImage(qrCode);
    return CustomPaint(
      size: Size.square(size),
      painter: _QrMatrixPainter(qrImage: qrImage, color: moduleColor),
    );
  }
}

class _QrMatrixPainter extends CustomPainter {
  final QrImage qrImage;
  final Color color;

  const _QrMatrixPainter({required this.qrImage, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final moduleSize = size.width / count;
    final paint = Paint()..color = color;
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (qrImage.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(col * moduleSize, row * moduleSize, moduleSize + 0.35, moduleSize + 0.35),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrMatrixPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage || oldDelegate.color != color;
}

class _PositionedBlock {
  final TimetableBlock block;
  final int lane;
  final int laneCount;

  const _PositionedBlock({
    required this.block,
    required this.lane,
    required this.laneCount,
  });
}

class _TimetablePosterCard extends StatelessWidget {
  final TimetableGridModel grid;
  final DateTime weekStart;
  final bool dark;
  final Color accent;
  final bool hungarian;

  const _TimetablePosterCard({
    required this.grid,
    required this.weekStart,
    required this.dark,
    required this.accent,
    required this.hungarian,
  });

  List<_PositionedBlock> _layoutDayBlocks(int weekday) {
    final dayBlocks = grid.blocks.where((b) => b.weekday == weekday).toList()
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    if (dayBlocks.isEmpty) return const [];

    // Split overlapping clusters so concurrent classes sit cleanly side-by-side.
    final clusters = <List<TimetableBlock>>[];
    var currentCluster = <TimetableBlock>[];
    var clusterEnd = -1;
    for (final b in dayBlocks) {
      if (currentCluster.isEmpty || b.startMinute < clusterEnd) {
        currentCluster.add(b);
        if (b.endMinute > clusterEnd) clusterEnd = b.endMinute;
      } else {
        clusters.add(currentCluster);
        currentCluster = [b];
        clusterEnd = b.endMinute;
      }
    }
    if (currentCluster.isNotEmpty) clusters.add(currentCluster);

    final out = <_PositionedBlock>[];
    for (final cluster in clusters) {
      final laneEnds = <int>[];
      final assignedLanes = <int>[];
      for (final b in cluster) {
        var placed = -1;
        for (var i = 0; i < laneEnds.length; i++) {
          if (laneEnds[i] <= b.startMinute) {
            placed = i;
            laneEnds[i] = b.endMinute;
            break;
          }
        }
        if (placed < 0) {
          placed = laneEnds.length;
          laneEnds.add(b.endMinute);
        }
        assignedLanes.add(placed);
      }
      final count = laneEnds.isEmpty ? 1 : laneEnds.length;
      for (var i = 0; i < cluster.length; i++) {
        out.add(_PositionedBlock(block: cluster[i], lane: assignedLanes[i], laneCount: count));
      }
    }
    return out;
  }

  static String _fmtMin(int mins) {
    final h = (mins ~/ 60).toString().padLeft(2, '0');
    final m = (mins % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final bg = dark ? const Color(0xFF0E1316) : const Color(0xFFF6F9FB);
    final fg = dark ? const Color(0xFFF2F6F7) : const Color(0xFF141D20);
    final muted = fg.withValues(alpha: 0.58);
    final gridLine = fg.withValues(alpha: 0.09);
    final posterAccent = dark ? const Color(0xFF53C3DA) : const Color(0xFF0D7D94);
    final examAccent = const Color(0xFFE05A5A);
    final days = hungarian
        ? const ['Hétfő', 'Kedd', 'Szerda', 'Csütörtök', 'Péntek', 'Szombat', 'Vasárnap']
        : const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const rowHeight = 56.0;
    const axisWidth = 52.0;
    final totalHours = grid.maxHour - grid.minHour;
    final bodyHeight = totalHours * rowHeight;

    final weekEnd = weekStart.add(const Duration(days: 6));
    String two(int v) => v.toString().padLeft(2, '0');
    final rangeLabel =
        '${two(weekStart.month)}.${two(weekStart.day)} – ${two(weekEnd.month)}.${two(weekEnd.day)}';

    final positioned = [
      for (final d in grid.visibleWeekdays) ..._layoutDayBlocks(d),
    ];

    return Container(
      color: bg,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'NHNK',
                style: TextStyle(
                  color: posterAccent,
                  fontWeight: FontWeight.w800,
                  fontSize: 21,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                hungarian ? 'Heti órarend' : 'Weekly timetable',
                style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 19),
              ),
              const Spacer(),
              Text(rangeLabel, style: TextStyle(color: muted, fontSize: 14, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const SizedBox(width: axisWidth),
              for (final wd in grid.visibleWeekdays)
                Expanded(
                  child: Center(
                    child: Text(
                      days[wd - 1],
                      style: TextStyle(color: muted, fontSize: 13.5, fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: bodyHeight + 18,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final colCount = grid.visibleWeekdays.length;
                final colWidth = (constraints.maxWidth - axisWidth) / colCount;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var h = 0; h <= totalHours; h++)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: h * rowHeight,
                        child: Row(
                          children: [
                            SizedBox(
                              width: axisWidth,
                              child: Text(
                                '${two(grid.minHour + h)}:00',
                                style: TextStyle(color: muted, fontSize: 11.5, fontWeight: FontWeight.w500),
                              ),
                            ),
                            Expanded(child: Container(height: 1, color: gridLine)),
                          ],
                        ),
                      ),
                    for (final item in positioned)
                      Builder(
                        builder: (_) {
                          final b = item.block;
                          final colIdx = grid.visibleWeekdays.indexOf(b.weekday);
                          if (colIdx < 0) return const SizedBox.shrink();
                          final startOffsetMin = (b.startMinute - grid.minHour * 60).clamp(0, totalHours * 60 - 15);
                          final endOffsetMin = (b.endMinute - grid.minHour * 60).clamp(startOffsetMin + 15, totalHours * 60);
                          final top = (startOffsetMin / 60.0) * rowHeight + 1.5;
                          final height = (((endOffsetMin - startOffsetMin) / 60.0) * rowHeight - 3.0)
                              .clamp(24.0, bodyHeight);
                          final laneW = colWidth / item.laneCount;
                          final left = axisWidth + colIdx * colWidth + item.lane * laneW + 2.5;
                          final cardColor = b.isExam ? examAccent : posterAccent;
                          final room = (b.location == 'Nincs terem' || b.location == 'NULL') ? '' : b.location;
                          final timeRoom = room.isNotEmpty
                              ? '${_fmtMin(b.startMinute)}–${_fmtMin(b.endMinute)} · $room'
                              : '${_fmtMin(b.startMinute)}–${_fmtMin(b.endMinute)}';
                          final showMeta = height >= 40.0;
                          final titleLines = height >= 76.0 ? 3 : (height >= 54.0 ? 2 : 1);

                          return Positioned(
                            left: left,
                            top: top,
                            width: (laneW - 5.0).clamp(24.0, colWidth),
                            height: height,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                              decoration: BoxDecoration(
                                color: cardColor.withValues(alpha: dark ? 0.24 : 0.14),
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: cardColor.withValues(alpha: 0.75), width: 1.0),
                              ),
                              child: ClipRect(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      b.title,
                                      style: TextStyle(
                                        color: fg,
                                        fontSize: item.laneCount > 1 ? 10.0 : 11.2,
                                        height: 1.15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      maxLines: titleLines,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (showMeta) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        timeRoom,
                                        style: TextStyle(
                                          color: fg.withValues(alpha: 0.78),
                                          fontSize: item.laneCount > 1 ? 8.5 : 9.4,
                                          height: 1.1,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                );
              },
            ),
          ),
          if (grid.blocks.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                hungarian ? 'Ezen a héten nincs rögzített óra.' : 'No scheduled classes this week.',
                style: TextStyle(color: muted, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
