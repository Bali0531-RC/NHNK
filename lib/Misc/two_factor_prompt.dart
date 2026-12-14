import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../API/totp.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../storage.dart';

String _t(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

/// What the 2FA prompt hands to its caller. [toString] is the code, so a caller that
/// only wants the code can keep using `answer.toString()`.
class TwoFactorAnswer {
  final String code;

  /// The secret to store once the code is accepted; null when the person typed a code
  /// or chose not to keep the secret. Never stored before Neptun accepts the code.
  final String? secretToSave;

  const TwoFactorAnswer(this.code, {this.secretToSave});

  @override
  String toString() => code;
}

/// Real setup keys are 16+ base32 characters (80+ bits). Anything shorter is a key
/// still being typed, and answering with it would burn a login attempt.
const int _minSecretLength = 16;

/// Returns the cleaned secret only when it is complete enough to use.
String? usableTotpSecret(String input) {
  final secret = Totp.extractSecret(input);
  if (secret == null || secret.replaceAll('=', '').length < _minSecretLength) return null;
  return secret;
}

/// The 2FA step: a code from an authenticator app, or the setup key itself, with what
/// each one does spelled out.
class TwoFactorPrompt extends StatefulWidget {
  /// Completes when Neptun has answered. The prompt stays usable for a retry.
  final Future<void> Function(TwoFactorAnswer answer) onSubmit;
  final VoidCallback onCancel;

  const TwoFactorPrompt({super.key, required this.onSubmit, required this.onCancel});

  @override
  State<TwoFactorPrompt> createState() => _TwoFactorPromptState();
}

class _TwoFactorPromptState extends State<TwoFactorPrompt> {
  bool _useSecret = false;
  final _code = TextEditingController();
  final _secret = TextEditingController();
  String? _validSecret;
  bool _keepSecret = true;
  bool _submitting = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Redraws the code preview and its countdown while a key is entered.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _useSecret && _validSecret != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _code.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _submit(TwoFactorAnswer answer) async {
    if (_submitting) return;
    AppHaptics.lightImpact();
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(answer);
    } finally {
      // Still here means the code was not accepted: clear it for the next one.
      if (mounted) {
        if (!_useSecret) _code.clear();
        setState(() => _submitting = false);
      }
    }
  }

  void _onCode(String value) {
    if (value.length == 6) _submit(TwoFactorAnswer(value));
  }

  void _onSecret(String value) {
    setState(() => _validSecret = usableTotpSecret(value));
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _secret.text = text;
    _onSecret(text);
  }

  void _submitSecret() {
    final secret = _validSecret;
    if (secret == null) return;
    final code = Totp.generate(secret);
    if (code == null) return;
    _submit(TwoFactorAnswer(code, secretToSave: _keepSecret ? secret : null));
  }

  Widget _modeButton(String label, IconData icon, bool selected, VoidCallback onTap) {
    final theme = AppColors.getTheme();
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.medium),
          onTap: () {
            AppHaptics.lightImpact();
            onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: selected ? theme.onPrimaryContainer.withValues(alpha: 0.12) : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.medium),
              border: Border.all(
                color: selected ? theme.onPrimaryContainer : theme.textColor.withValues(alpha: 0.16),
                width: selected ? 1.5 : 1.2,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: selected ? theme.onPrimaryContainer : AppColors.mutedText(0.6)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? theme.onPrimaryContainer : AppColors.mutedText(0.7),
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      )),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _field({String? hint, Widget? suffix}) {
    final theme = AppColors.getTheme();
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: AppColors.mutedText(0.35), fontSize: 13),
      counterText: '',
      filled: true,
      fillColor: theme.textColor.withValues(alpha: 0.04),
      suffixIcon: suffix,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.medium),
        borderSide: BorderSide(color: theme.textColor.withValues(alpha: 0.16), width: 1.2),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.medium),
        borderSide: BorderSide(color: theme.onPrimaryContainer, width: 1.5),
      ),
    );
  }

  Widget _note(IconData icon, String text, {Color? color}) {
    final c = color ?? AppColors.mutedText(0.65);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 15, color: c)),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: c, fontSize: 12.5, height: 1.35))),
        ],
      ),
    );
  }

  Widget _codeMode() {
    final theme = AppColors.getTheme();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _code,
          autofocus: true,
          enabled: !_submitting,
          keyboardType: TextInputType.number,
          maxLength: 6,
          autofillHints: const [AutofillHints.oneTimeCode],
          // A secret pasted here must not be cut to six characters and sent as a code.
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textAlign: TextAlign.center,
          style: TextStyle(color: theme.textColor, fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.bold),
          decoration: _field(hint: '000000'),
          onChanged: _onCode,
        ),
        _note(Icons.timer_outlined,
            _t('A hitelesítő alkalmazásodból. Az utolsó számjegy után magától elküldjük.',
                'From your authenticator app. Sent as soon as you type the last digit.')),
      ],
    );
  }

  Widget _secretMode() {
    final theme = AppColors.getTheme();
    final secret = _validSecret;
    final preview = secret == null ? null : Totp.generate(secret);
    final typed = _secret.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _secret,
          enabled: !_submitting,
          autocorrect: false,
          enableSuggestions: false,
          style: TextStyle(color: theme.textColor, fontSize: 14, fontFamily: 'monospace'),
          decoration: _field(
            hint: _t('Titkos kulcs vagy otpauth:// link', 'Secret key or otpauth:// link'),
            suffix: IconButton(
              tooltip: _t('Beillesztés', 'Paste'),
              icon: Icon(Icons.content_paste_rounded, color: theme.onPrimaryContainer),
              onPressed: _submitting ? null : _paste,
            ),
          ),
          onChanged: _onSecret,
        ),
        if (typed && secret == null)
          _note(Icons.error_outline_rounded,
              _t('Még nem teljes kulcs (legalább 16 karakter, A–Z és 2–7).',
                  'Not a complete key yet (16+ characters, A–Z and 2–7).'),
              color: theme.errorRed.withValues(alpha: 0.85)),
        if (preview != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: theme.onPrimaryContainer.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadius.medium),
              border: Border.all(color: theme.onPrimaryContainer.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_t('Most ezt a kódot küldjük:', 'Code that will be sent:'),
                          style: TextStyle(color: AppColors.mutedText(0.65), fontSize: 12)),
                      Text(Totp.formatCode(preview),
                          style: TextStyle(
                              color: theme.onPrimaryContainer,
                              fontSize: 24,
                              letterSpacing: 3,
                              fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
                SizedBox(
                  width: 34,
                  height: 34,
                  child: Stack(alignment: Alignment.center, children: [
                    CircularProgressIndicator(
                      value: 1 - Totp.windowProgress(),
                      strokeWidth: 3,
                      color: theme.onPrimaryContainer,
                      backgroundColor: theme.textColor.withValues(alpha: 0.1),
                    ),
                    Text('${Totp.remainingSeconds()}',
                        style: TextStyle(color: theme.textColor, fontSize: 11, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        CheckboxListTile(
          value: _keepSecret,
          onChanged: _submitting ? null : (v) => setState(() => _keepSecret = v ?? false),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: theme.onPrimaryContainer,
          title: Text(_t('Kulcs mentése ezen a telefonon', 'Keep the key on this phone'),
              style: TextStyle(color: theme.textColor, fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: Text(
            _keepSecret
                ? _t('Ezután magától lép be. A két lépcsőből egy lesz ezen a telefonon.',
                    'Signs in by itself from then on. Two steps become one on this phone.')
                : _t('Csak ehhez a belépéshez.', 'For this sign-in only.'),
            style: TextStyle(
                color: AppColors.mutedText(0.6),
                fontSize: 12,
                height: 1.35),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 52,
          child: OutlinedButton(
            onPressed: preview == null || _submitting ? null : _submitSecret,
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.onPrimaryContainer,
              backgroundColor: theme.onPrimaryContainer.withValues(alpha: 0.12),
              side: BorderSide(
                  color: preview == null ? theme.textColor.withValues(alpha: 0.16) : theme.onPrimaryContainer,
                  width: 1.5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.large)),
            ),
            child: Text(_t('Belépés ezzel a kóddal', 'Sign in with this code'),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final host = Uri.tryParse(DataCache.getInstituteUrl() ?? '')?.host ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_t('Kétlépcsős azonosítás', 'Two-factor sign-in'),
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.onPrimaryContainer, fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(
          host.isEmpty
              ? _t('A jelszó jó, még egy kód kell.', 'Password accepted, one more code needed.')
              : _t('A jelszó jó, még egy kód kell · $host', 'Password accepted, one more code needed · $host'),
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.mutedText(0.65), fontSize: 13, height: 1.35),
        ),
        const SizedBox(height: 16),
        Row(children: [
          _modeButton(_t('Kód', 'Code'), Icons.pin_outlined, !_useSecret, () => setState(() => _useSecret = false)),
          const SizedBox(width: 8),
          _modeButton(_t('Titkos kulcs', 'Secret key'), Icons.key_rounded, _useSecret,
              () => setState(() => _useSecret = true)),
        ]),
        const SizedBox(height: 16),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: _useSecret ? _secretMode() : _codeMode(),
        ),
        if (_submitting)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(
              color: theme.onPrimaryContainer,
              backgroundColor: theme.textColor.withValues(alpha: 0.08),
            ),
          ),
        if (DataCache.hasTotpSecret())
          _note(Icons.info_outline_rounded,
              _t('A mentett kulcs kódját a Neptun elutasította. Egy új kulcs lecseréli.',
                  'Neptun refused the saved key\'s code. A new key replaces it.')),
        const SizedBox(height: 8),
        TextButton(
          onPressed: widget.onCancel,
          child: Text(_t('Mégse', 'Cancel'),
              style: TextStyle(color: theme.textColor.withValues(alpha: 0.7), fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
