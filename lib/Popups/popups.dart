import '../TimetableElements/class_text.dart';
import 'package:flutter/material.dart';

import '../API/api_coms.dart' as api;
import '../Misc/emojirich_text.dart';
import '../Misc/html_message_view.dart';
import '../Misc/two_factor_prompt.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import 'app_popup.dart';

String _t(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Picks a grade (1–5) to try out on a subject that has none. Null when dismissed.
/// [current] is the ghost grade already set (1-5), shown selected, with a way to
/// remove it.
Future<int?> showGhostGradePopup(BuildContext context, {int? current}) =>
    showAppPopup<int>(context, builder: (_) => _GhostGradePopup(current: current));

class _GhostGradePopup extends StatefulWidget {
  final int? current;
  const _GhostGradePopup({this.current});
  @override
  State<_GhostGradePopup> createState() => _GhostGradePopupState();
}

class _GhostGradePopupState extends State<_GhostGradePopup> {
  late int? _grade = widget.current;

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final pack = AppStrings.getLanguagePack();
    final colors = [theme.grade1, theme.grade2, theme.grade3, theme.grade4, theme.grade5];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupHeader(pack.popup_case0_GhostGradeHeader),
        if (_grade == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(pack.popup_case0_SelectGrade,
                style: TextStyle(color: theme.textColor.withValues(alpha: .7), fontSize: 15)),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (var g = 1; g <= 5; g++)
              Semantics(
                button: true,
                selected: _grade == g,
                label: _t('$g-es jegy', 'grade $g'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                  onTap: () {
                    AppHaptics.lightImpact();
                    setState(() => _grade = g);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 48,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.medium),
                      border: Border.all(
                        color: _grade == g ? colors[g - 1] : Colors.transparent,
                        width: 1.5,
                      ),
                      color: _grade == g ? colors[g - 1].withValues(alpha: .12) : Colors.transparent,
                    ),
                    child: Text('$g',
                        style: TextStyle(
                          color: _grade == null || _grade == g ? colors[g - 1] : colors[g - 1].withValues(alpha: .4),
                          fontSize: 30,
                          fontWeight: _grade == g ? FontWeight.w800 : FontWeight.w500,
                        )),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 22),
        PopupPrimaryButton(
          label: pack.popup_caseAll_OkButton,
          // The old popup sent -1 for "no grade picked", which clears a ghost grade.
          onPressed: () => Navigator.pop(context, _grade == null ? -1 : _grade! - 1),
        ),
        // Removing used to mean "press Ok with nothing picked", which nobody finds.
        if (widget.current != null)
          TextButton(
            onPressed: () => Navigator.pop(context, -1),
            child: Text(_t('Szellemjegy törlése', 'Remove ghost grade'),
                style: TextStyle(color: theme.errorRed)),
          ),
      ],
    );
  }
}

/// Asks for a store rating. True when the person chose to rate.
Future<bool> showRateAppPopup(BuildContext context) async {
  final pack = AppStrings.getLanguagePack();
  final result = await showAppPopup<bool>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupHeader(pack.popup_case2_RateAppPopup),
        Text(pack.popup_case2_RateAppPopupDescription,
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.getTheme().textColor, fontSize: 14, height: 1.4)),
        const SizedBox(height: 20),
        PopupPrimaryButton(label: pack.popup_case2_RateButton, onPressed: () => Navigator.pop(ctx, true)),
      ],
    ),
  );
  return result ?? false;
}

/// Offers the device's language. True when the person accepted it.
Future<bool> showLanguageSuggestionPopup(BuildContext context) async {
  final theme = AppColors.getTheme();
  final result = await showAppPopup<bool>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupHeader(AppStrings.popupLangPrev_Header),
        EmojiRichText(
          text: AppStrings.popupLangPrev_Description,
          defaultStyle: TextStyle(color: theme.textColor, fontWeight: FontWeight.w500, fontSize: 14),
          emojiStyle: TextStyle(color: theme.textColor, fontSize: 14, fontFamily: 'Noto Color Emoji'),
        ),
        const SizedBox(height: 20),
        PopupPrimaryButton(label: AppStrings.popupLangPrev_Button, onPressed: () => Navigator.pop(ctx, true)),
      ],
    ),
  );
  return result ?? false;
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoRow(this.icon, this.text);

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, color: theme.onPrimaryContainer, size: 22),
          const SizedBox(width: 12),
          Expanded(child: SelectableText(text, style: TextStyle(color: theme.textColor, fontSize: 14.5))),
        ],
      ),
    );
  }
}

Widget _entryPopup(BuildContext ctx, String header, api.CalendarEntry entry, List<Widget> rows) {
  final theme = AppColors.getTheme();
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PopupHeader(header),
      SelectableText(entry.title,
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 19)),
      const SizedBox(height: 14),
      ...rows,
      const SizedBox(height: 20),
      PopupPrimaryButton(
          label: AppStrings.getLanguagePack().popup_caseAll_OkButton, onPressed: () => Navigator.pop(ctx)),
    ],
  );
}

/// Details of a class: teacher, code, room and time.
Future<void> showSubjectInfoPopup(BuildContext context, api.CalendarEntry entry) {
  final start = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
  final end = DateTime.fromMillisecondsSinceEpoch(entry.endEpoch);
  return showAppPopup<void>(
    context,
    builder: (ctx) => _entryPopup(ctx, AppStrings.getLanguagePack().popup_case4_SubjectInfo, entry, [
      if (displayTeachers(entry.teacher).isNotEmpty) _InfoRow(Icons.person_rounded, displayTeachers(entry.teacher)),
      _InfoRow(Icons.tag_rounded, entry.subjectCode),
      if (displayRoom(entry.location).isNotEmpty) _InfoRow(Icons.location_on_rounded, displayRoom(entry.location)),
      _InfoRow(Icons.access_time_filled_rounded, '${_hm(start)} – ${_hm(end)}'),
    ]),
  );
}

/// Details of an exam: examiners, code, room and time (the end too, when Neptun gives one).
Future<void> showExamInfoPopup(BuildContext context, api.CalendarEntry entry) {
  final start = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
  final end = DateTime.fromMillisecondsSinceEpoch(entry.endEpoch);
  return showAppPopup<void>(
    context,
    builder: (ctx) => _entryPopup(ctx, AppStrings.getLanguagePack().popup_case5_ExamInfo, entry, [
      if (displayTeachers(entry.teacher).isNotEmpty) _InfoRow(Icons.person_rounded, displayTeachers(entry.teacher)),
      _InfoRow(Icons.tag_rounded, entry.subjectCode),
      if (displayRoom(entry.location).isNotEmpty) _InfoRow(Icons.location_on_rounded, displayRoom(entry.location)),
      _InfoRow(Icons.access_time_filled_rounded,
          entry.endEpoch > entry.startEpoch ? '${_hm(start)} – ${_hm(end)}' : _hm(start)),
    ]),
  );
}

/// Opens a message, which also marks it read in Neptun; [onReadConfirmed] runs once
/// Neptun confirms that.
Future<void> showMessagePopup(
  BuildContext context, {
  required String mailId,
  required String subject,
  required String preview,
  VoidCallback? onReadConfirmed,
}) {
  Future<api.MailContent> load() => api.MailRequest.openMail(mailId, preview).then((c) {
        if (c.markedRead) onReadConfirmed?.call();
        return c;
      });
  return showAppPopup<void>(
    context,
    builder: (ctx) => _MessagePopup(subject: subject, load: load),
  );
}

class _MessagePopup extends StatefulWidget {
  final String subject;
  final Future<api.MailContent> Function() load;
  const _MessagePopup({required this.subject, required this.load});

  @override
  State<_MessagePopup> createState() => _MessagePopupState();
}

class _MessagePopupState extends State<_MessagePopup> {
  late Future<api.MailContent> content = widget.load();

  String get subject => widget.subject;

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final body = TextStyle(color: theme.textColor, fontSize: 14, height: 1.4);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PopupHeader(AppStrings.getLanguagePack().popup_case3_MessagesHeader),
        SelectableText(subject,
            style: TextStyle(color: theme.onPrimaryContainer, fontWeight: FontWeight.w700, fontSize: 19)),
        const SizedBox(height: 16),
        FutureBuilder<api.MailContent>(
          future: content,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const SizedBox(height: 100, child: Center(child: CircularProgressIndicator()));
            }
            if (snapshot.hasError) {
              // Usually Neptun hiccuping; a retry here beats closing and reopening.
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      _t('Nem sikerült betölteni az üzenetet. Lehet, hogy a Neptun épp nem válaszol.',
                          'Could not load the message. Neptun may not be responding right now.'),
                      style: TextStyle(color: theme.errorRed)),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () => setState(() => content = widget.load()),
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(_t('Újra', 'Retry')),
                  ),
                ],
              );
            }
            final html = snapshot.data?.html;
            final hasHtml = html != null && RegExp(r'<[a-zA-Z][^>]*>').hasMatch(html);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasHtml)
                  HtmlMessageView(html: html, baseStyle: body)
                else
                  SelectableText.rich(
                    TextSpan(
                      children: api.Generic.textToInlineSpan(
                          snapshot.data?.text ?? _t('Üres üzenet.', 'Empty message.')),
                      style: body,
                    ),
                  ),
                if (snapshot.data?.markedRead == false) ...[
                  const SizedBox(height: 12),
                  Text(
                    _t('Az olvasottságot nem sikerült menteni a Neptunban. Az üzenet olvasatlan maradt.',
                        'Could not save the read status in Neptun. The message remains unread.'),
                    style: TextStyle(color: theme.errorRed),
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        PopupPrimaryButton(
            label: AppStrings.getLanguagePack().popup_caseAll_OkButton, onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

/// The 2FA step. [onSubmit] checks an answer with Neptun; the popup stays open
/// while it runs and on a wrong code, and closes itself on success, so the caller
/// navigates only after it is gone. True when a code was accepted.
Future<bool> showTwoFactorPopup(
  BuildContext context, {
  required Future<bool> Function(TwoFactorAnswer answer) onSubmit,
}) async {
  final result = await showAppPopup<bool>(
    context,
    // A stray tap must not abandon a sign-in; Cancel is the way out.
    dismissible: false,
    builder: (ctx) => TwoFactorPrompt(
      onSubmit: (answer) async {
        final ok = await onSubmit(answer);
        // While Neptun is blocking, every further code only extends the block.
        if ((ok || api.InstitutesRequest.lastLoginThrottled) && ctx.mounted) {
          Navigator.pop(ctx, ok);
        }
      },
      onCancel: () => Navigator.pop(ctx, false),
    ),
  );
  return result ?? false;
}
