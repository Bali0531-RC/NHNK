/// Search that ignores letter case and Hungarian accents, so "jegyzokonyv" finds
/// "Jegyzőkönyv" and "oktato" finds "Oktató".
class TextSearch {
  static const _from = 'áéíóöőúüűàâäãåčçèêëìîïñòôõøšùûýÿž';
  static const _to = 'aeiooouuuaaaaacceeeiiinoooosuuyyz';

  static String fold(String text) {
    final lower = text.toLowerCase();
    final buf = StringBuffer();
    for (final rune in lower.runes) {
      final ch = String.fromCharCode(rune);
      final i = _from.indexOf(ch);
      buf.write(i >= 0 ? _to[i] : ch);
    }
    return buf.toString();
  }

  /// Whether [text] contains [query], ignoring case and accents. An already folded
  /// query can be passed with [queryFolded] to avoid folding it for every item.
  static bool matches(String text, String query, {bool queryFolded = false}) {
    final q = queryFolded ? query : fold(query.trim());
    if (q.isEmpty) return true;
    return fold(text).contains(q);
  }
}
