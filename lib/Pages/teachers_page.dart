import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../teachers.dart';

class TeachersPage extends StatefulWidget {
  const TeachersPage({super.key});

  @override
  State<TeachersPage> createState() => _TeachersPageState();
}

class _TeachersPageState extends State<TeachersPage> {
  final TextEditingController _searchController = TextEditingController();
  List<TeacherContact> _teachers = [];
  String _query = '';
  bool _loading = true;

  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _hu ? hu : en;

  @override
  void initState() {
    super.initState();
    _load(force: false);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load({required bool force}) async {
    if (!mounted) return;
    setState(() => _loading = true);
    final list = await TeachersDirectory.loadAll(force: force);
    if (!mounted) return;
    setState(() {
      _teachers = list;
      _loading = false;
    });
  }

  List<TeacherContact> get _filtered {
    final q = TeachersDirectory.fold(_query.trim());
    if (q.isEmpty) return _teachers;
    bool has(String? field) => TeachersDirectory.fold(field ?? '').contains(q);
    return _teachers.where((t) {
      if (has(t.name)) return true;
      if (has(t.email)) return true;
      if (has(t.phone)) return true;
      if (has(t.office)) return true;
      if (t.subjects.any(has)) return true;
      return false;
    }).toList();
  }

  String _initials(String name) {
    final parts = TeachersDirectory.withoutTitles(name)
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    // Family name first, then the first given name: Göllei Attila Róbert is GA,
    // not GR (that took the last of two given names).
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  Future<void> _copy(String value, String label) async {
    AppHaptics.lightImpact();
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_t('$label vágólapra másolva', '$label copied to clipboard')),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _launchUri(Uri uri) async {
    AppHaptics.lightImpact();
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _openEditor([TeacherContact? existing]) async {
    final theme = AppColors.getTheme();
    final isNew = existing == null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final emailCtrl = TextEditingController(text: existing?.email ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
    final officeCtrl = TextEditingController(text: existing?.office ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.rootBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.large)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isNew
                            ? _t('Oktató hozzáadása', 'Add teacher')
                            : _t('Elérhetőségek szerkesztése', 'Edit contact details'),
                        style: TextStyle(
                          color: theme.textColor,
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    if (!isNew && existing.isCustom)
                      IconButton(
                        tooltip: _t('Törlés', 'Delete'),
                        icon: Icon(Icons.delete_outline_rounded, color: theme.errorRed),
                        onPressed: () async {
                          AppHaptics.lightImpact();
                          await TeachersDirectory.delete(existing.id);
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _editorField(
                  controller: nameCtrl,
                  label: _t('Név', 'Name'),
                  // A timetable teacher is matched by name, so renaming one made a second card.
                  readOnly: existing != null && !existing.isCustom,
                  icon: Icons.person_outline_rounded,
                  theme: theme,
                ),
                const SizedBox(height: 10),
                _editorField(
                  controller: emailCtrl,
                  label: _t('E-mail cím', 'Email address'),
                  icon: Icons.email_outlined,
                  keyboardType: TextInputType.emailAddress,
                  theme: theme,
                ),
                const SizedBox(height: 10),
                _editorField(
                  controller: phoneCtrl,
                  label: _t('Telefonszám', 'Phone number'),
                  icon: Icons.phone_outlined,
                  keyboardType: TextInputType.phone,
                  theme: theme,
                ),
                const SizedBox(height: 10),
                _editorField(
                  controller: officeCtrl,
                  label: _t('Iroda / terem', 'Office / room'),
                  icon: Icons.meeting_room_outlined,
                  theme: theme,
                ),
                const SizedBox(height: 10),
                _editorField(
                  controller: notesCtrl,
                  label: _t('Megjegyzés / fogadóóra', 'Notes / office hours'),
                  icon: Icons.notes_rounded,
                  maxLines: 2,
                  theme: theme,
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: theme.secondary,
                      foregroundColor: theme.onSecondary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.medium),
                      ),
                    ),
                    onPressed: () async {
                      final name = nameCtrl.text.trim();
                      if (name.isEmpty) return;
                      AppHaptics.lightImpact();
                      final contact = TeacherContact(
                        id: existing?.id ?? 'custom_${DateTime.now().microsecondsSinceEpoch}',
                        name: name,
                        email: emailCtrl.text.trim().isEmpty ? null : emailCtrl.text.trim(),
                        phone: phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
                        office: officeCtrl.text.trim().isEmpty ? null : officeCtrl.text.trim(),
                        notes: notesCtrl.text.trim(),
                        subjects: existing?.subjects ?? const [],
                        isCustom: existing?.isCustom ?? true,
                      );
                      await TeachersDirectory.save(contact, adding: existing == null);
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    },
                    child: Text(
                      _t('Mentés', 'Save'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    nameCtrl.dispose();
    emailCtrl.dispose();
    phoneCtrl.dispose();
    officeCtrl.dispose();
    notesCtrl.dispose();

    if (saved == true) {
      await _load(force: false);
    }
  }

  Widget _editorField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required AppPalette theme,
    TextInputType? keyboardType,
    int maxLines = 1,
    bool readOnly = false,
  }) {
    return TextField(
      readOnly: readOnly,
      controller: controller,
      keyboardType: keyboardType,
      maxLines: maxLines,
      style: TextStyle(color: theme.textColor, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: AppColors.mutedText(0.65), fontSize: 13),
        prefixIcon: Icon(icon, color: theme.secondary, size: 20),
        filled: true,
        fillColor: theme.textColor.withValues(alpha: 0.05),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.medium),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _contactRow({
    required IconData icon,
    required String label,
    required String value,
    required AppPalette theme,
    VoidCallback? onAction,
    IconData? actionIcon,
    String? actionTooltip,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(icon, size: 17, color: theme.secondary),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.small),
              onTap: () => _copy(value, label),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  value,
                  style: TextStyle(
                    color: theme.textColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: _t('Másolás', 'Copy'),
            icon: Icon(Icons.copy_rounded, size: 17, color: AppColors.mutedText(0.65)),
            onPressed: () => _copy(value, label),
          ),
          if (onAction != null && actionIcon != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: actionTooltip,
              icon: Icon(actionIcon, size: 18, color: theme.secondary),
              onPressed: onAction,
            ),
        ],
      ),
    );
  }

  Widget _buildCard(TeacherContact teacher, AppPalette theme) {
    final hasContact = (teacher.email != null && teacher.email!.isNotEmpty) ||
        (teacher.phone != null && teacher.phone!.isNotEmpty) ||
        (teacher.office != null && teacher.office!.isNotEmpty) ||
        teacher.notes.isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.textColor.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(AppRadius.large),
        border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 21,
                backgroundColor: theme.secondary.withValues(alpha: 0.18),
                child: Text(
                  _initials(teacher.name),
                  style: TextStyle(
                    color: theme.secondary,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      teacher.name,
                      style: TextStyle(
                        color: theme.textColor,
                        fontWeight: FontWeight.w700,
                        fontSize: 15.5,
                      ),
                    ),
                    if (teacher.subjects.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        teacher.subjects.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.mutedText(0.65),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: _t('Szerkesztés', 'Edit'),
                icon: Icon(Icons.edit_outlined, size: 19, color: AppColors.mutedText(0.7)),
                onPressed: () => _openEditor(teacher),
              ),
            ],
          ),
          if (teacher.email != null)
            _contactRow(
              icon: Icons.email_outlined,
              label: _t('E-mail', 'Email'),
              value: teacher.email!,
              theme: theme,
              actionIcon: Icons.send_rounded,
              actionTooltip: _t('E-mail küldése', 'Send email'),
              onAction: () => _launchUri(Uri(scheme: 'mailto', path: teacher.email)),
            ),
          if (teacher.phone != null)
            _contactRow(
              icon: Icons.phone_outlined,
              label: _t('Telefonszám', 'Phone'),
              value: teacher.phone!,
              theme: theme,
              actionIcon: Icons.call_rounded,
              actionTooltip: _t('Hívás', 'Call'),
              onAction: () {
                final dial = TeachersDirectory.dialable(teacher.phone!);
                if (dial.isNotEmpty) {
                  _launchUri(Uri(scheme: 'tel', path: dial));
                }
              },
            ),
          if (teacher.office != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(Icons.meeting_room_outlined, size: 17, color: theme.secondary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      teacher.office!,
                      style: TextStyle(color: theme.textColor, fontSize: 13.5),
                    ),
                  ),
                ],
              ),
            ),
          if (teacher.notes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.schedule_rounded, size: 17, color: theme.secondary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      teacher.notes,
                      style: TextStyle(
                        color: AppColors.mutedText(0.75),
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (!hasContact)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.small),
                onTap: () => _openEditor(teacher),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_circle_outline_rounded, size: 16, color: theme.secondary),
                      const SizedBox(width: 6),
                      Text(
                        _t('E-mail / telefonszám megadása', 'Add email / phone number'),
                        style: TextStyle(
                          color: theme.secondary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final items = _filtered;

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
          _t('Oktatók', 'Teachers'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
        ),
        actions: [
          IconButton(
            tooltip: _t('Oktató hozzáadása', 'Add teacher'),
            icon: Icon(Icons.person_add_alt_1_rounded, color: theme.secondary),
            onPressed: () => _openEditor(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchController,
              style: TextStyle(color: theme.textColor, fontSize: 14),
              onChanged: (val) => setState(() => _query = val),
              decoration: InputDecoration(
                hintText: _t('Keresés név, tárgy, e-mail alapján...', 'Search by name, subject, email...'),
                hintStyle: TextStyle(color: AppColors.mutedText(0.5), fontSize: 13.5),
                prefixIcon: Icon(Icons.search_rounded, color: AppColors.mutedText(0.6)),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: Icon(Icons.close_rounded, color: AppColors.mutedText(0.6), size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: theme.textColor.withValues(alpha: 0.05),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              color: theme.secondary,
              backgroundColor: theme.rootBackground,
              onRefresh: () async {
                AppHaptics.lightImpact();
                await _load(force: true);
              },
              child: _loading && _teachers.isEmpty
                  ? Center(child: CircularProgressIndicator(color: theme.secondary))
                  : items.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                          padding: const EdgeInsets.all(32),
                          children: [
                            const SizedBox(height: 60),
                            Icon(Icons.school_outlined, size: 48, color: AppColors.mutedText(0.45)),
                            const SizedBox(height: 14),
                            Text(
                              _query.isNotEmpty
                                  ? _t('Nincs találat a keresésre.', 'No matching teachers found.')
                                  : _t(
                                      'Még nincsenek oktatók. Nyisd meg az órarendet vagy adj hozzá egyet a + gombbal.',
                                      'No teachers yet. Open your timetable or add one with the + button.',
                                    ),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppColors.mutedText(0.65), fontSize: 14),
                            ),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                          itemCount: items.length,
                          itemBuilder: (_, index) => _buildCard(items[index], theme),
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
