import 'whole_words.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../colors.dart';
import '../haptics.dart';
import '../language.dart';

class CopyRow extends StatefulWidget {
  final String label;
  final String value;
  final IconData? icon;

  const CopyRow({
    super.key,
    required this.label,
    required this.value,
    this.icon,
  });

  @override
  State<CopyRow> createState() => _CopyRowState();
}

class _CopyRowState extends State<CopyRow> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    AppHaptics.lightImpact();
    await Clipboard.setData(ClipboardData(text: widget.value));
    if (!mounted) return;
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final isHu = AppStrings.getCurrentLangCode() == 'hu';

    return Semantics(
      button: true,
      label: '${widget.label}: ${widget.value}',
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.medium),
        onTap: _copy,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: theme.textColor.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(AppRadius.medium),
            border: Border.all(
              color: _copied
                  ? theme.currentClassGreen.withValues(alpha: 0.6)
                  : theme.textColor.withValues(alpha: 0.08),
            ),
          ),
          child: Row(
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, color: theme.secondary, size: 20),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WholeWords(
                      widget.label,
                      style: TextStyle(
                        color: AppColors.mutedText(0.55),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        widget.value,
                        maxLines: 1,
                        style: TextStyle(
                          color: theme.textColor,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: (_copied ? theme.currentClassGreen : theme.secondary)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _copied ? Icons.check_rounded : Icons.copy_rounded,
                      size: 14,
                      color: _copied ? theme.currentClassGreen : theme.secondary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _copied ? (isHu ? 'Másolva' : 'Copied') : (isHu ? 'Másolás' : 'Copy'),
                      style: TextStyle(
                        color: _copied ? theme.currentClassGreen : theme.secondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
