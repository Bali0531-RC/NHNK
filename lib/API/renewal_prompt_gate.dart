/// Decides when a background session renewal may log in again or ask the user for a
/// 2FA code.
///
/// ELTE's portal has no "remember this device", so a renewal that falls back to a full
/// login reaches the TOTP prompt whenever no secret is stored. Several requests can hit
/// a 401 together, and every full login creates a new portal session. Logging in again
/// while the user is typing a code would replace the session that code belongs to, so
/// while a prompt is open, or was just dismissed, renewals must not start another login.
/// Pure Dart, so it is unit-testable without Flutter.
class RenewalPromptGate {
  RenewalPromptGate({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  bool _awaiting = false;
  DateTime? _snoozedUntil;

  bool get _snoozed => _snoozedUntil != null && _now().isBefore(_snoozedUntil!);

  /// True while a prompt is open or was dismissed recently: do not log in again.
  bool get blocksRelogin => _awaiting || _snoozed;

  /// Claims the right to show the prompt. False if one is already open.
  bool tryOpen() {
    if (_awaiting) return false;
    _awaiting = true;
    return true;
  }

  /// The prompt is gone. A dismissal without success snoozes further relogins and
  /// prompts for [snooze] so a failing screen does not nag on every request.
  void closed({required bool succeeded, Duration snooze = const Duration(minutes: 2)}) {
    _awaiting = false;
    _snoozedUntil = succeeded ? null : _now().add(snooze);
  }
}
