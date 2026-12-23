import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../manual_exams.dart';
import '../platform_support.dart';

class ManualExamPage extends StatefulWidget {
  final ManualExam? existing;
  final String? initialSubjectTitle;
  final String? initialClassInstanceId;
  final DateTime? initialDate;

  const ManualExamPage({
    super.key,
    this.existing,
    this.initialSubjectTitle,
    this.initialClassInstanceId,
    this.initialDate,
  });

  @override
  State<ManualExamPage> createState() => _ManualExamPageState();
}

class _ManualExamPageState extends State<ManualExamPage> {
  static const int _maxPhotos = 8;
  late final TextEditingController _titleController;
  late final TextEditingController _notesController;
  late DateTime _selectedDateTime;
  late List<String> _photos;
  late bool _remindEvening;
  late bool _remindOneHour;
  bool _saving = false;

  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _hu ? hu : en;
  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _titleController = TextEditingController(
      text: e?.title ??
          (widget.initialSubjectTitle != null ? '${widget.initialSubjectTitle} ZH' : ''),
    );
    _notesController = TextEditingController(text: e?.notes ?? '');
    _selectedDateTime = e != null
        ? DateTime.fromMillisecondsSinceEpoch(e.dateMs)
        : (widget.initialDate ?? DateTime.now().add(const Duration(days: 1)));
    _photos = List<String>.from(e?.photoPaths ?? const []);
    _remindEvening = e?.remindEveningBefore ?? true;
    _remindOneHour = e?.remindOneHourBefore ?? true;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    AppHaptics.lightImpact();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDateTime,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDateTime = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _selectedDateTime.hour,
        _selectedDateTime.minute,
      );
    });
  }

  Future<void> _pickTime() async {
    AppHaptics.lightImpact();
    final theme = AppColors.getTheme();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedDateTime),
      // The default picker colours left the selected hour/minute box in the accent
      // colour with text of nearly the same colour, so the hour could not be read.
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          timePickerTheme: TimePickerThemeData(
            backgroundColor: theme.rootBackground,
            hourMinuteColor: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected) ? theme.primary : theme.textColor.withValues(alpha: 0.12)),
            hourMinuteTextColor: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected) ? theme.onPrimary : theme.textColor),
            dayPeriodTextColor: theme.textColor,
            dialBackgroundColor: theme.textColor.withValues(alpha: 0.08),
            dialHandColor: theme.primary,
            dialTextColor: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected) ? theme.onPrimary : theme.textColor),
            entryModeIconColor: theme.textColor,
            helpTextStyle: TextStyle(color: theme.textColor),
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDateTime = DateTime(
        _selectedDateTime.year,
        _selectedDateTime.month,
        _selectedDateTime.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  Future<void> _addPhotos() async {
    if (_photos.length >= _maxPhotos || AppPlatform.isWeb) return;
    AppHaptics.lightImpact();
    final files = await FilePicker.pickFiles(
      type: FileType.image,
    );
    if (files.isEmpty) return;

    final added = <String>[];
    for (final file in files) {
      if (_photos.length + added.length >= _maxPhotos) break;
      final path = file.path;
      if (path == null || path.isEmpty) continue;
      final copied = await ManualExams.copyPickedPhoto(path);
      if (copied != null) added.add(copied);
    }
    if (!mounted || added.isEmpty) return;
    setState(() => _photos.addAll(added));
  }

  void _previewPhoto(String path) {
    final theme = AppColors.getTheme();
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: theme.rootBackground,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.medium),
              child: Image.file(File(path), fit: BoxFit.contain),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_t('Bezárás', 'Close'), style: TextStyle(color: theme.secondary)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('Add meg a ZH / vizsga nevét.', 'Enter a title for the exam.'))),
      );
      return;
    }
    setState(() => _saving = true);
    AppHaptics.lightImpact();
    final existing = widget.existing;
    final exam = ManualExam(
      id: existing?.id ?? 'exam_${DateTime.now().microsecondsSinceEpoch}',
      title: title,
      dateMs: _selectedDateTime.millisecondsSinceEpoch,
      notes: _notesController.text.trim(),
      classInstanceId: existing?.classInstanceId ?? widget.initialClassInstanceId,
      subjectTitle: existing?.subjectTitle ?? widget.initialSubjectTitle,
      photoPaths: _photos,
      remindEveningBefore: _remindEvening,
      remindOneHourBefore: _remindOneHour,
    );
    await ManualExams.save(exam);
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    // A second tap would close the page underneath as well.
    if (existing == null || _saving) return;
    setState(() => _saving = true);
    AppHaptics.lightImpact();
    await ManualExams.delete(existing.id);
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final dateStr =
        '${_selectedDateTime.year}.${_selectedDateTime.month.toString().padLeft(2, '0')}.${_selectedDateTime.day.toString().padLeft(2, '0')}.';
    final timeStr =
        '${_selectedDateTime.hour.toString().padLeft(2, '0')}:${_selectedDateTime.minute.toString().padLeft(2, '0')}';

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
          _isEditing ? _t('ZH / vizsga szerkesztése', 'Edit exam / ZH') : _t('Új ZH / vizsga', 'New exam / ZH'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 19),
        ),
        actions: [
          if (_isEditing)
            IconButton(
              icon: Icon(Icons.delete_outline_rounded, color: theme.errorRed),
              tooltip: _t('Törlés', 'Delete'),
              onPressed: _saving ? null : _delete,
            ),
        ],
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          TextField(
            controller: _titleController,
            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              labelText: _t('Megnevezés (pl. Analízis I. 1. ZH)', 'Title (e.g. Calculus Midterm 1)'),
              labelStyle: TextStyle(color: AppColors.mutedText(0.55)),
              filled: true,
              fillColor: theme.textColor.withValues(alpha: 0.05),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.medium),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                  onTap: _pickDate,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    decoration: BoxDecoration(
                      color: theme.textColor.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(AppRadius.medium),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.calendar_today_rounded, size: 18, color: theme.secondary),
                        const SizedBox(width: 10),
                        // Shrinks rather than overflows with a large system font.
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(dateStr, maxLines: 1, style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                  onTap: _pickTime,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    decoration: BoxDecoration(
                      color: theme.textColor.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(AppRadius.medium),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.schedule_rounded, size: 18, color: theme.secondary),
                        const SizedBox(width: 10),
                        // Shrinks rather than overflows with a large system font.
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(timeStr, maxLines: 1, style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _notesController,
            maxLines: 4,
            minLines: 2,
            style: TextStyle(color: theme.textColor),
            decoration: InputDecoration(
              labelText: _t('Jegyzet / témakörök (nem kötelező)', 'Notes / topics (optional)'),
              labelStyle: TextStyle(color: AppColors.mutedText(0.55)),
              filled: true,
              fillColor: theme.textColor.withValues(alpha: 0.05),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.medium),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          if (!AppPlatform.isWeb) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Text(
                  _t('Fotók (${_photos.length}/$_maxPhotos)', 'Photos (${_photos.length}/$_maxPhotos)'),
                  style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 14),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _photos.length >= _maxPhotos ? null : _addPhotos,
                  icon: Icon(Icons.add_photo_alternate_rounded, color: theme.secondary, size: 18),
                  label: Text(_t('Hozzáadás', 'Add'), style: TextStyle(color: theme.secondary)),
                ),
              ],
            ),
            if (_photos.isNotEmpty)
              SizedBox(
                height: 92,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _photos.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (_, idx) {
                    final path = _photos[idx];
                    return Stack(
                      children: [
                        GestureDetector(
                          onTap: () => _previewPhoto(path),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadius.small),
                            child: Image.file(
                              File(path),
                              width: 88,
                              height: 88,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 88,
                                height: 88,
                                color: theme.textColor.withValues(alpha: 0.08),
                                child: Icon(Icons.broken_image_rounded, color: AppColors.mutedText(0.4)),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: GestureDetector(
                            onTap: () => setState(() => _photos.removeAt(idx)),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(3),
                              child: const Icon(Icons.close_rounded, color: Colors.white, size: 14),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
          const SizedBox(height: 16),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              _t('Emlékeztető előző este (20:00)', 'Remind evening before (20:00)'),
              style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600, fontSize: 14),
            ),
            activeThumbColor: theme.secondary,
            value: _remindEvening,
            onChanged: (v) => setState(() => _remindEvening = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              _t('Emlékeztető 1 órával előtte', 'Remind 1 hour before'),
              style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600, fontSize: 14),
            ),
            activeThumbColor: theme.secondary,
            value: _remindOneHour,
            onChanged: (v) => setState(() => _remindOneHour = v),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: theme.secondary,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.medium)),
              ),
              onPressed: _saving ? null : _save,
              child: Text(
                _t('Mentés', 'Save'),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
