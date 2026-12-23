import 'package:flutter/material.dart';

import '../API/neptun_extras_api.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';

class NeptunItemList extends StatefulWidget {
  final List<NeptunListItem> items;
  final bool loading;
  final Future<void> Function() onRefresh;
  final String emptyText;
  final IconData emptyIcon;

  const NeptunItemList({
    super.key,
    required this.items,
    required this.loading,
    required this.onRefresh,
    required this.emptyText,
    required this.emptyIcon,
  });

  @override
  State<NeptunItemList> createState() => _NeptunItemListState();
}

class _NeptunItemListState extends State<NeptunItemList> {
  final Set<String> _expanded = {};

  String _formatDate(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    return '${dt.year}.${dt.month.toString().padLeft(2, '0')}.${dt.day.toString().padLeft(2, '0')}.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();

    if (widget.loading && widget.items.isEmpty) {
      return Center(
        child: CircularProgressIndicator(color: theme.secondary),
      );
    }

    return RefreshIndicator(
      color: theme.secondary,
      backgroundColor: theme.rootBackground,
      onRefresh: () async {
        AppHaptics.lightImpact();
        await widget.onRefresh();
      },
      child: widget.items.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              children: [
                SizedBox(height: MediaQuery.of(context).size.height * 0.24),
                Center(
                  child: Column(
                    children: [
                      Icon(widget.emptyIcon, size: 48, color: theme.textColor.withValues(alpha: 0.25)),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Text(
                          !identical(widget.items, NeptunExtrasApi.loadFailed)
                              ? widget.emptyText
                              : AppStrings.getCurrentLangCode() == 'hu'
                                  ? 'Nem sikerült betölteni. Húzd le az újrapróbáláshoz.'
                                  : 'Could not load. Pull down to retry.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              itemCount: widget.items.length,
              itemBuilder: (context, index) {
                final item = widget.items[index];
                final isOpen = _expanded.contains(item.id);
                final canExpand = item.rows.isNotEmpty;
                final dateLabel = _formatDate(item.dateMs);

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.medium),
                    onTap: canExpand
                        ? () {
                            AppHaptics.lightImpact();
                            setState(() {
                              if (isOpen) {
                                _expanded.remove(item.id);
                              } else {
                                _expanded.add(item.id);
                              }
                            });
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.textColor.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(AppRadius.medium),
                        border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  item.title,
                                  style: TextStyle(
                                    color: theme.textColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                              if (canExpand) ...[
                                const SizedBox(width: 8),
                                Icon(
                                  isOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                                  color: AppColors.mutedText(0.55),
                                  size: 20,
                                ),
                              ],
                            ],
                          ),
                          if (item.subtitle.isNotEmpty || dateLabel.isNotEmpty || item.status.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (item.status.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: theme.secondary.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(AppRadius.small),
                                    ),
                                    child: Text(
                                      item.status,
                                      style: TextStyle(
                                        color: theme.secondary,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ),
                                if (item.subtitle.isNotEmpty)
                                  Text(
                                    item.subtitle,
                                    style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12.5),
                                  ),
                                if (dateLabel.isNotEmpty)
                                  Text(
                                    dateLabel,
                                    style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12),
                                  ),
                              ],
                            ),
                          ],
                          if (isOpen && item.rows.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Divider(height: 1, color: theme.textColor.withValues(alpha: 0.08)),
                            const SizedBox(height: 10),
                            for (final row in item.rows)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 118,
                                      child: Text(
                                        row.label,
                                        style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 12),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        row.value,
                                        style: TextStyle(
                                          color: theme.textColor,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
