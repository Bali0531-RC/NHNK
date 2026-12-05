/// In-memory, PII-sanitized step log for **pre-release test builds only**.
///
/// Enabled when the build is made with `--dart-define=NHNK_DEBUG_LOG=true`
/// (only `.github/workflows/prerelease.yml` does that). In every other build
/// [enabled] is a compile-time `false`, nothing is recorded and the UI hides the
/// copy/save buttons.
///
/// Callers are expected to log *shapes* (methods, hosts, paths, status codes,
/// field names, value lengths), never bodies or values. [sanitize] is the safety
/// net on top: it removes registered secrets (username, password, tokens, …) and
/// anything that looks like a token, guid, JWT, e-mail address, Neptun code or
/// query string. Pure Dart on purpose, so it is testable without Flutter.
class DiagLog {
  static const bool _compileTime = bool.fromEnvironment('NHNK_DEBUG_LOG');
  static bool _forced = false;

  static bool get enabled => _compileTime || _forced;

  /// For tests only.
  static void debugForceEnabled(bool value) => _forced = value;

  static const int _maxLines = 1500;
  static final List<String> _lines = <String>[];
  static final Set<String> _secrets = <String>{};
  static final Stopwatch _clock = Stopwatch();

  static bool get hasEntries => _lines.isNotEmpty;

  static void clear() {
    _lines.clear();
    _secrets.clear();
    _clock
      ..stop()
      ..reset();
  }

  /// Register a value that must never appear in the log (case-insensitive).
  static void addSecret(String? value) {
    if (!enabled || value == null) return;
    final v = value.trim();
    if (v.length >= 3) _secrets.add(v);
  }

  static void log(String tag, String message) {
    if (!enabled) return;
    if (!_clock.isRunning) _clock.start();
    final line = sanitize('+${_clock.elapsedMilliseconds}ms [$tag] $message');
    if (_lines.length >= _maxLines) _lines.removeAt(0);
    _lines.add(line);
  }

  static final RegExp _query = RegExp('\\?[^\\s"\']*');
  static final RegExp _jwt =
      RegExp(r'eyJ[A-Za-z0-9_\-]{5,}\.[A-Za-z0-9_\-]{5,}\.[A-Za-z0-9_\-]*');
  static final RegExp _guid = RegExp(
      r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}');
  static final RegExp _email = RegExp(r'[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+');
  static final RegExp _longToken = RegExp(r'[A-Za-z0-9_\-]{32,}');
  static final RegExp _neptunCode = RegExp(
      r'\b(?=[A-Z0-9]*[A-Z])(?=[A-Z0-9]*[0-9])[A-Z0-9]{6}\b',
      caseSensitive: false);

  static String sanitize(String input) {
    // Query strings first: they carry the keys/guids, and redacting a secret inside
    // one would otherwise break the pattern and leave the rest of it behind.
    var out = input.replaceAll(_query, '?<query>');
    final secrets = _secrets.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final s in secrets) {
      out = out.replaceAll(RegExp(RegExp.escape(s), caseSensitive: false), '<redacted>');
    }
    out = out
        .replaceAll(_jwt, '<jwt>')
        .replaceAll(_guid, '<guid>')
        .replaceAll(_email, '<email>')
        .replaceAll(_longToken, '<token>')
        .replaceAll(_neptunCode, '<neptun-code>');
    return out;
  }

  /// The whole log, ready to paste or save. Sanitized once more on the way out.
  static String dump({String? header}) {
    final b = StringBuffer()
      ..writeln('NHNK test-build log (sanitized: no passwords, tokens, codes, cookies or '
          'personal data; only steps, hosts, paths, status codes and field names)')
      ..writeln('Please still skim it before sharing.');
    if (header != null) b.writeln(sanitize(header));
    b.writeln('---');
    for (final l in _lines) {
      b.writeln(sanitize(l));
    }
    return b.toString();
  }
}
