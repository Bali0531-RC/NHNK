import 'package:flutter/material.dart';
import '../study_week.dart';
import 'package:nhnk/API/api_coms.dart' show Generic;
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/payments_timeline.dart';

/// Chronological money timeline: scholarships coming in and fees going out,
/// grouped by month, future above the "today" marker.
class PaymentsTimelineView extends StatelessWidget {
  final PaymentsTimeline timeline;
  const PaymentsTimelineView({super.key, required this.timeline});

  static bool get _hu => AppStrings.getCurrentLangCode() == 'hu';
  static String _t(String hu, String en) => _hu ? hu : en;

  static String _money(int v) {
    final digits = v.abs().toString();
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(' ');
      buf.write(digits[i]);
    }
    return '$buf Ft';
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _summary(theme),
          const SizedBox(height: 10),
          if (!timeline.hasItems)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: Text(
                  _t('Még nincs megjeleníthető tétel.', 'Nothing to show yet.'),
                  style: TextStyle(color: theme.textColor.withValues(alpha: .6)),
                ),
              ),
            ),
          for (final row in timeline.rows) _row(row, theme),
        ],
      ),
    );
  }

  Widget _summary(dynamic theme) {
    final s = timeline.summary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.secondary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadius.medium),
        border: Border.all(color: theme.secondary.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.term == null
                ? _t('Összesítés', 'Summary')
                : _t('Ebben a félévben (${s.term})', 'This term (${s.term})'),
            style: TextStyle(
                color: theme.textColor.withValues(alpha: .7),
                fontWeight: FontWeight.w600,
                fontSize: 12),
          ),
          const SizedBox(height: 6),
          Text(
            _t('+${_money(s.received)} kapott, ${s.due > 0 ? '−' : ''}${_money(s.due)} fizetendő',
                '+${_money(s.received)} received, ${s.due > 0 ? '−' : ''}${_money(s.due)} due'),
            style: TextStyle(
                color: theme.textColor,
                fontWeight: FontWeight.w700,
                fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _row(TimelineRow row, dynamic theme) {
    switch (row.type) {
      case TimelineRowType.month:
        final m = row.month!;
        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Text(
            AppStrings.getCurrentLangCode() == 'hu'
                ? '${m.year}. ${Generic.monthToText(m.month)}'
                : '${Generic.monthToText(m.month)} ${m.year}',
            style: TextStyle(
                color: theme.textColor.withValues(alpha: .6),
                fontWeight: FontWeight.w700,
                fontSize: 14),
          ),
        );
      case TimelineRowType.today:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Expanded(child: Container(height: 2, color: theme.secondary)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(_t('MA', 'TODAY'),
                  style: TextStyle(
                      color: theme.secondary,
                      fontWeight: FontWeight.w800,
                      fontSize: 12)),
            ),
            Expanded(child: Container(height: 2, color: theme.secondary)),
          ]),
        );
      case TimelineRowType.item:
        return _item(row.item!, theme);
    }
  }

  String _statusLabel(TimelineItem i) {
    switch (i.kind) {
      case TimelineKind.received:
        return _t('megérkezett', 'received');
      case TimelineKind.scheduledIn:
        return _t('várható', 'scheduled');
      case TimelineKind.paidFee:
        return _t('befizetve', 'paid');
      case TimelineKind.dueFee:
        return _t('fizetendő', 'to pay');
    }
  }

  Widget _item(TimelineItem i, dynamic theme) {
    // The deadline day itself still counts.
    final overdue = i.isDue && i.hasDeadline && StudyWeek.daysBetween(i.date, DateTime.now()) > 0;
    final color = i.isIncoming
        ? theme.secondary
        : (i.isDue ? theme.errorRed : theme.textColor);
    final sign = i.isIncoming ? '+' : '−';
    final date =
        '${i.date.month.toString().padLeft(2, '0')}.${i.date.day.toString().padLeft(2, '0')}.';
    return Semantics(
      container: true,
      label:
          '$sign${_money(i.amount)}, ${i.title}, ${_statusLabel(i)}, $date',
      child: ExcludeSemantics(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: theme.textColor.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(AppRadius.medium),
            border: Border(left: BorderSide(color: color, width: 4)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(i.title.isEmpty ? _statusLabel(i) : i.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: theme.textColor,
                            fontWeight: FontWeight.w600,
                            fontSize: 14)),
                    const SizedBox(height: 2),
                    Text(
                        '$date · ${_statusLabel(i)}${overdue ? ' · ${_t('lejárt', 'overdue')}' : ''}',
                        style: TextStyle(
                            color: overdue
                                ? theme.errorRed
                                : theme.textColor.withValues(alpha: .6),
                            fontSize: 12)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text('$sign${_money(i.amount)}',
                  style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w700,
                      fontSize: 15)),
            ],
          ),
        ),
      ),
    );
  }
}
