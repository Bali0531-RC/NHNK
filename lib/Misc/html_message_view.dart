import 'link_text.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../colors.dart';
import '../language.dart';

class HtmlMessageView extends StatelessWidget {
  final String html;
  final TextStyle baseStyle;

  const HtmlMessageView({
    super.key,
    required this.html,
    required this.baseStyle,
  });

  static const Map<String, String> _namedEntities = {
    'nbsp': ' ',
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'ndash': '–',
    'mdash': '—',
    'hellip': '…',
    'bull': '•',
    'laquo': '«',
    'raquo': '»',
    'bdquo': '„',
    'rdquo': '”',
    'ldquo': '“',
    'lsquo': '‘',
    'rsquo': '’',
    'copy': '©',
    'euro': '€',
    'deg': '°',
    'aacute': 'á',
    'eacute': 'é',
    'iacute': 'í',
    'oacute': 'ó',
    'uacute': 'ú',
    'ouml': 'ö',
    'uuml': 'ü',
    'odblac': 'ő',
    'udblac': 'ű',
    'Aacute': 'Á',
    'Eacute': 'É',
    'Iacute': 'Í',
    'Oacute': 'Ó',
    'Uacute': 'Ú',
    'Ouml': 'Ö',
    'Uuml': 'Ü',
    'Odblac': 'Ő',
    'Udblac': 'Ű',
    'otilde': 'õ',
    'Otilde': 'Õ',
    'ucirc': 'û',
    'Ucirc': 'Û',
    'auml': 'ä',
    'Auml': 'Ä',
    'szlig': 'ß',
  };

  static final RegExp _entityRe = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);');

  static String _decodeOnce(String input) {
    return input.replaceAllMapped(_entityRe, (m) {
      final token = m.group(1)!;
      if (token.startsWith('#')) {
        final isHex = token.length > 1 && (token[1] == 'x' || token[1] == 'X');
        final code = int.tryParse(token.substring(isHex ? 2 : 1), radix: isHex ? 16 : 10);
        if (code != null && code > 0 && code < 0x110000) {
          return String.fromCharCode(code);
        }
        return '';
      }
      return _namedEntities[token] ?? _namedEntities[token.toLowerCase()] ?? m.group(0)!;
    });
  }

  static String decodeEntities(String input) {
    if (!input.contains('&')) return input;
    var out = _decodeOnce(input);
    if (out != input && out.contains('&')) out = _decodeOnce(out);
    // "&#55357;&#56832;" is one emoji in two halves; half of one cannot be drawn.
    return out.replaceAll(_loneSurrogateRe, '\uFFFD');
  }

  static final RegExp _loneSurrogateRe =
      RegExp(r'[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]');

  /// Only web and mail links are followed. Message HTML is written by other people, and
  /// `launchUrl` would otherwise hand `intent:`, `tel:`, `sms:`, `market:` and similar
  /// schemes to the system.
  static Uri? safeUri(String raw) {
    var target = raw.trim();
    if (target.toLowerCase().startsWith('www.')) target = 'https://$target';
    final uri = Uri.tryParse(target);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' || scheme == 'https') {
      return uri.host.isEmpty ? null : uri;
    }
    if (scheme == 'mailto') return uri.path.isEmpty ? null : uri;
    return null;
  }

  /// True when the visible text names a different site than the link goes to, which is
  /// what a phishing link looks like: "neptun.elte.hu" pointing somewhere else.
  static bool labelMismatch(String label, Uri target) {
    if (!target.scheme.startsWith('http')) return false;
    // "neptun.elte.hu." is still shown as an address.
    final text = trimLinkPunctuation(label.trim());
    if (text.contains(RegExp(r'\s'))) return false;
    final looksLikeAddress = RegExp(r'^(https?://|www\.)', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+(/.*)?$', caseSensitive: false).hasMatch(text);
    if (!looksLikeAddress) return false;
    final shown = safeUri(text.contains('://') ? text : 'https://$text');
    if (shown == null) return true;
    String bare(String h) => h.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    return bare(shown.host) != bare(target.host);
  }

  static Future<void> _openLink(BuildContext context, String rawHref, String label) async {
    final uri = safeUri(rawHref);
    if (uri == null) return;
    if (labelMismatch(label, uri)) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final theme = AppColors.getTheme();
          final hu = AppStrings.getCurrentLangCode() == 'hu';
          return AlertDialog(
            backgroundColor: theme.rootBackground,
            title: Text(
              hu ? 'A link máshová mutat' : 'This link goes somewhere else',
              style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold),
            ),
            content: SelectableText(
              hu
                  ? 'A látható szöveg: $label\n\nA link valójában ide visz:\n${uri.toString()}'
                  : 'The text shown: $label\n\nThe link actually opens:\n${uri.toString()}',
              style: TextStyle(color: theme.textColor.withValues(alpha: 0.85)),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(hu ? 'Mégse' : 'Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(hu ? 'Megnyitás' : 'Open anyway'),
              ),
            ],
          );
        },
      );
      if (go != true) return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  static String _stripTags(String raw) =>
      decodeEntities(raw.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]*>'), '')).trim();

  static List<InlineSpan> _parseInline(BuildContext context, String fragment, TextStyle style, Color linkColor) {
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
            recognizer: TapGestureRecognizer()..onTap = () => _openLink(context, href, label),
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
        spans.addAll(_parseInline(context, inner, nextStyle, linkColor));
      } else {
        final link = trimLinkPunctuation(whole);
        final url = decodeEntities(link);
        spans.add(TextSpan(
          text: url,
          style: style.copyWith(color: linkColor, decoration: TextDecoration.underline),
          recognizer: TapGestureRecognizer()..onTap = () => _openLink(context, url, url),
        ));
        // The trimmed punctuation is drawn with the text that follows.
        cursor = m.start + link.length;
        continue;
      }
      cursor = m.end;
    }

    if (cursor < fragment.length) {
      final tail = decodeEntities(fragment.substring(cursor).replaceAll(RegExp(r'<[^>]*>'), ''));
      if (tail.isNotEmpty) spans.add(TextSpan(text: tail, style: style));
    }
    return spans;
  }

  Widget _buildTable(BuildContext context, String tableHtml, AppPalette theme, Color linkColor) {
    final rowRe = RegExp(r'<tr\b[^>]*>([\s\S]*?)</tr>', caseSensitive: false);
    final cellRe = RegExp(r'<(t[hd])\b[^>]*>([\s\S]*?)</\1>', caseSensitive: false);
    final rows = <List<({bool isHeader, String html})>>[];
    int maxCols = 0;

    for (final rm in rowRe.allMatches(tableHtml)) {
      final rowCells = <({bool isHeader, String html})>[];
      for (final cm in cellRe.allMatches(rm.group(1)!)) {
        rowCells.add((
          isHeader: cm.group(1)!.toLowerCase() == 'th',
          html: cm.group(2)!.trim(),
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
                      // Capped so a paragraph in a cell wraps; links stay links.
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Text.rich(TextSpan(
                          children: c < row.length
                              ? _parseInline(
                                  context,
                                  row[c].html,
                                  baseStyle.copyWith(
                                    fontSize: (baseStyle.fontSize ?? 14) - 1,
                                    fontWeight: row[c].isHeader ? FontWeight.w700 : baseStyle.fontWeight,
                                  ),
                                  linkColor,
                                )
                              : const [],
                        )),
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
      final spans = _parseInline(context, raw, style ?? baseStyle, linkColor);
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
        blocks.add(_buildTable(context, whole, theme, linkColor));
      } else if (lower.startsWith('<hr')) {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: theme.textColor.withValues(alpha: 0.16)),
        ));
      } else {
        final tag = (m.group(1) ?? '').toLowerCase();
        final inner = m.group(2) ?? '';
        if (tag == 'li') {
          final spans = _parseInline(context, inner, baseStyle, linkColor);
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
          final spans = _parseInline(context, inner, baseStyle.copyWith(fontStyle: FontStyle.italic), linkColor);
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
