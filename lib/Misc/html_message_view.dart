import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../colors.dart';

class HtmlMessageView extends StatelessWidget {
  final String html;
  final TextStyle baseStyle;

  const HtmlMessageView({
    super.key,
    required this.html,
    required this.baseStyle,
  });

  static String decodeEntities(String input) {
    var out = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&ndash;', '–')
        .replaceAll('&mdash;', '—')
        .replaceAll('&hellip;', '…')
        .replaceAll('&bull;', '•')
        .replaceAll('&laquo;', '«')
        .replaceAll('&raquo;', '»');

    out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final code = int.tryParse(m.group(1)!, radix: 16);
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    });
    out = out.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1)!);
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    });
    return out;
  }

  static Future<void> _openUrl(String raw) async {
    var target = raw.trim();
    if (target.startsWith('www.')) target = 'https://$target';
    final uri = Uri.tryParse(target);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  static String _stripTags(String raw) =>
      decodeEntities(raw.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]*>'), '')).trim();

  static List<InlineSpan> _parseInline(String fragment, TextStyle style, Color linkColor) {
    final spans = <InlineSpan>[];
    final tokenRe = RegExp(
      r'<br\s*/?>|<a\b([^>]*)>([\s\S]*?)</a>|<(b|strong|i|em|u)\b[^>]*>([\s\S]*?)</\3>|https?://[^\s<>"\x27]+|mailto:[^\s<>"\x27]+',
      caseSensitive: false,
    );

    var cursor = 0;
    for (final m in tokenRe.allMatches(fragment)) {
      if (m.start > cursor) {
        final plain = decodeEntities(fragment.substring(cursor, m.start).replaceAll(RegExp(r'<[^>]*>'), ''));
        if (plain.isNotEmpty) spans.add(TextSpan(text: plain, style: style));
      }
      final whole = m.group(0)!;
      if (whole.toLowerCase().startsWith('<br')) {
        spans.add(TextSpan(text: '\n', style: style));
      } else if (m.group(2) != null) {
        final attrs = m.group(1) ?? '';
        final labelHtml = m.group(2)!;
        final hrefMatch = RegExp(r'''href\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(attrs);
        final href = decodeEntities(hrefMatch?.group(1) ?? _stripTags(labelHtml));
        final label = _stripTags(labelHtml);
        if (label.isNotEmpty) {
          spans.add(TextSpan(
            text: label,
            style: style.copyWith(color: linkColor, decoration: TextDecoration.underline),
            recognizer: TapGestureRecognizer()..onTap = () => _openUrl(href),
          ));
        }
      } else if (m.group(3) != null) {
        final tag = m.group(3)!.toLowerCase();
        final inner = m.group(4) ?? '';
        final nextStyle = switch (tag) {
          'b' || 'strong' => style.copyWith(fontWeight: FontWeight.w700),
          'i' || 'em' => style.copyWith(fontStyle: FontStyle.italic),
          'u' => style.copyWith(decoration: TextDecoration.underline),
          _ => style,
        };
        spans.addAll(_parseInline(inner, nextStyle, linkColor));
      } else {
        final url = decodeEntities(whole);
        spans.add(TextSpan(
          text: url,
          style: style.copyWith(color: linkColor, decoration: TextDecoration.underline),
          recognizer: TapGestureRecognizer()..onTap = () => _openUrl(url),
        ));
      }
      cursor = m.end;
    }

    if (cursor < fragment.length) {
      final tail = decodeEntities(fragment.substring(cursor).replaceAll(RegExp(r'<[^>]*>'), ''));
      if (tail.isNotEmpty) spans.add(TextSpan(text: tail, style: style));
    }
    return spans;
  }

  Widget _buildTable(String tableHtml, AppPalette theme) {
    final rowRe = RegExp(r'<tr\b[^>]*>([\s\S]*?)</tr>', caseSensitive: false);
    final cellRe = RegExp(r'<(t[hd])\b[^>]*>([\s\S]*?)</\1>', caseSensitive: false);
    final rows = <List<({bool isHeader, String text})>>[];
    int maxCols = 0;

    for (final rm in rowRe.allMatches(tableHtml)) {
      final rowCells = <({bool isHeader, String text})>[];
      for (final cm in cellRe.allMatches(rm.group(1)!)) {
        rowCells.add((
          isHeader: cm.group(1)!.toLowerCase() == 'th',
          text: _stripTags(cm.group(2)!),
        ));
      }
      if (rowCells.isNotEmpty) {
        if (rowCells.length > maxCols) maxCols = rowCells.length;
        rows.add(rowCells);
      }
    }
    if (rows.isEmpty || maxCols == 0) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: theme.textColor.withValues(alpha: 0.16), width: 1),
          children: [
            for (final row in rows)
              TableRow(
                decoration: row.any((c) => c.isHeader)
                    ? BoxDecoration(color: theme.secondary.withValues(alpha: 0.12))
                    : null,
                children: [
                  for (int c = 0; c < maxCols; c++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      child: Text(
                        c < row.length ? row[c].text : '',
                        style: baseStyle.copyWith(
                          fontSize: (baseStyle.fontSize ?? 14) - 1,
                          fontWeight: (c < row.length && row[c].isHeader)
                              ? FontWeight.w700
                              : baseStyle.fontWeight,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final linkColor = theme.onPrimaryContainer;
    final clean = html
        .replaceAll(RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
        .trim();

    if (clean.isEmpty) {
      return Text('-', style: baseStyle);
    }

    final blocks = <Widget>[];
    final blockRe = RegExp(
      r'<table\b[^>]*>[\s\S]*?</table>|<hr\b[^>]*/?>|<(h[1-4]|blockquote|li|p|div)\b[^>]*>([\s\S]*?)</\1>',
      caseSensitive: false,
    );

    void addInlineText(String raw, {TextStyle? style, EdgeInsets padding = const EdgeInsets.only(bottom: 8)}) {
      final spans = _parseInline(raw, style ?? baseStyle, linkColor);
      final nonEmpty = spans.any((s) => s is TextSpan && (s.text ?? '').trim().isNotEmpty);
      if (!nonEmpty) return;
      blocks.add(
        Padding(
          padding: padding,
          child: SelectableText.rich(TextSpan(children: spans, style: style ?? baseStyle)),
        ),
      );
    }

    var cursor = 0;
    for (final m in blockRe.allMatches(clean)) {
      if (m.start > cursor) {
        addInlineText(clean.substring(cursor, m.start));
      }
      final whole = m.group(0)!;
      final lower = whole.toLowerCase();
      if (lower.startsWith('<table')) {
        blocks.add(_buildTable(whole, theme));
      } else if (lower.startsWith('<hr')) {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: theme.textColor.withValues(alpha: 0.16)),
        ));
      } else {
        final tag = (m.group(1) ?? '').toLowerCase();
        final inner = m.group(2) ?? '';
        if (tag == 'li') {
          final spans = _parseInline(inner, baseStyle, linkColor);
          blocks.add(
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('•  ', style: baseStyle.copyWith(fontWeight: FontWeight.bold, color: theme.secondary)),
                  Expanded(child: SelectableText.rich(TextSpan(children: spans, style: baseStyle))),
                ],
              ),
            ),
          );
        } else if (tag == 'blockquote') {
          final spans = _parseInline(inner, baseStyle.copyWith(fontStyle: FontStyle.italic), linkColor);
          blocks.add(
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: theme.textColor.withValues(alpha: 0.04),
                border: Border(left: BorderSide(color: theme.secondary, width: 3)),
              ),
              child: SelectableText.rich(TextSpan(children: spans, style: baseStyle)),
            ),
          );
        } else if (tag.startsWith('h')) {
          final sizeBoost = switch (tag) { 'h1' => 5.0, 'h2' => 3.5, 'h3' => 2.0, _ => 1.0 };
          addInlineText(
            inner,
            style: baseStyle.copyWith(
              fontWeight: FontWeight.w800,
              fontSize: (baseStyle.fontSize ?? 14) + sizeBoost,
            ),
            padding: const EdgeInsets.only(top: 6, bottom: 8),
          );
        } else {
          // Divs/paragraphs may themselves contain nested tables or lists.
          if (RegExp(r'<table\b|<li\b|<h[1-4]\b', caseSensitive: false).hasMatch(inner)) {
            blocks.add(HtmlMessageView(html: inner, baseStyle: baseStyle));
          } else {
            addInlineText(inner);
          }
        }
      }
      cursor = m.end;
    }

    if (cursor < clean.length) {
      addInlineText(clean.substring(cursor));
    }

    if (blocks.isEmpty) {
      return SelectableText(_stripTags(clean), style: baseStyle);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks,
    );
  }
}
