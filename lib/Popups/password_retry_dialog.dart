import 'package:flutter/material.dart';

import '../API/api_coms.dart' as api;
import '../colors.dart';
import '../language.dart';

/// Asks for the new password after Neptun refused the saved one. Pops with the
/// login result (1 signed in, 2 a code is needed) or null when dismissed.
class PasswordRetryDialog extends StatefulWidget {
  const PasswordRetryDialog({super.key});

  @override
  State<PasswordRetryDialog> createState() => _PasswordRetryDialogState();
}

class _PasswordRetryDialogState extends State<PasswordRetryDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _busy = false;

  /// After a refusal the button rests a little: every press is a real Neptun
  /// login, and a string of refused ones is what locks the account.
  DateTime? _cooldownUntil;

  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';

  static String _waitText(Duration d, bool hu) => d.inMinutes >= 1
      ? (hu ? '${d.inMinutes + 1} percet' : '${d.inMinutes + 1} minutes')
      : (hu ? '${d.inSeconds + 1} másodpercet' : '${d.inSeconds + 1} seconds');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _controller.text;
    if (password.isEmpty || _busy) return;
    final wait = _cooldownUntil?.difference(DateTime.now());
    if (wait != null && !wait.isNegative) {
      setState(() => _error = _hu
          ? 'Várj még ${_waitText(wait, true)}, nehogy a Neptun zárolja a fiókot.'
          : 'Wait ${_waitText(wait, false)} more so Neptun does not lock the account.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    final result = await api.InstitutesRequest.retryWithNewPassword(password);
    if (!mounted) return;
    if (result != 0) {
      Navigator.of(context).pop(result);
      return;
    }
    final rejected = api.InstitutesRequest.lastLoginRejected;
    if (api.InstitutesRequest.lastLoginThrottled) {
      // A captcha or "too many attempts" is not about this password, and another
      // try now only extends the lockout.
      setState(() {
        _busy = false;
        _cooldownUntil = DateTime.now().add(const Duration(minutes: 30));
        _error = _hu
            ? 'A Neptun túl sok próbálkozást érzékelt (captchát kér). Várj fél órát, vagy lépj be egyszer a Neptun weboldalán, aztán próbáld újra.'
            : 'Neptun saw too many attempts (it asks for a captcha). Wait half an hour, or sign in once on the Neptun website, then try again.';
      });
      return;
    }
    setState(() {
      _busy = false;
      if (rejected) _cooldownUntil = DateTime.now().add(const Duration(seconds: 15));
      _error = api.InstitutesRequest.lastLoginWasNetworkFailure
          ? (_hu ? 'Nem érhető el a Neptun. Próbáld újra később.' : 'Neptun is unreachable. Try again later.')
          : rejected
              ? (api.InstitutesRequest.lastLoginMessage ??
                  (_hu ? 'A Neptun ezt a jelszót sem fogadta el.' : 'Neptun refused this password too.'))
              // Not a verdict on the password (server error, maintenance, odd reply).
              : (api.InstitutesRequest.lastLoginMessage ??
                  (_hu ? 'A Neptun most nem tudott beléptetni. Próbáld újra később.' : 'Neptun could not sign you in right now. Try again later.'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final hu = _hu;
    return AlertDialog(
        scrollable: true,
      backgroundColor: theme.rootBackground,
      title: Text(hu ? 'Jelentkezz be újra' : 'Sign in again',
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 18)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hu
                ? 'A Neptun nem fogadta el a mentett jelszavadat (talán megváltoztattad). Az app nem próbálkozik tovább magától, nehogy a Neptun zárolja a fiókodat. Add meg az új jelszót; az adataid megmaradnak.'
                : 'Neptun refused your saved password (maybe you changed it). The app stops trying on its own so Neptun does not lock your account. Enter the new password; your data is kept.',
            style: TextStyle(color: theme.textColor.withValues(alpha: 0.8), fontSize: 14, height: 1.45),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            obscureText: true,
            autofocus: true,
            enabled: !_busy,
            style: TextStyle(color: theme.textColor),
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: hu ? 'Új jelszó' : 'New password',
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(hu ? 'Később' : 'Later', style: TextStyle(color: theme.textColor)),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(hu ? 'Bejelentkezés' : 'Sign in'),
        ),
      ],
    );
  }
}
