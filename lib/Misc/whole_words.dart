import 'package:flutter/material.dart';

/// Text that wraps between words only. A word wider than the line, as with
/// large system text on a small phone, is shrunk instead of being cut in two.
class WholeWords extends StatelessWidget {
  final String text;
  final TextStyle style;
  final WrapAlignment alignment;

  const WholeWords(this.text, {super.key, required this.style, this.alignment = WrapAlignment.start});

  @override
  Widget build(BuildContext context) {
    final space = MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) * 0.25;
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Wrap(
        alignment: alignment,
        spacing: space,
        children: [
          for (final word in text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty))
            FittedBox(fit: BoxFit.scaleDown, child: Text(word, style: style)),
        ],
      ),
    );
  }
}
