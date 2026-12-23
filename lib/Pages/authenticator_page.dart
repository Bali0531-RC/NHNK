import '../Misc/two_factor_prompt.dart' show usableTotpSecret;
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../API/totp.dart';
import '../biometric_lock.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../storage.dart';

/// Built-in RFC 6238 TOTP code generator for Neptun 2FA.
///
/// Uses the same Keystore-backed TOTP secret that enables automatic session
/// renewal, allowing users to also generate 6-digit codes for web Neptun
/// without needing an external authenticator app.
class AuthenticatorPage extends StatefulWidget {
  final String? initialSecretOverride;
  final DateTime Function()? nowProvider;
  final bool? demoModeOverride;
  final String? accountLabelOverride;

  const AuthenticatorPage({
    super.key,
    this.initialSecretOverride,
    this.nowProvider,
    this.demoModeOverride,
    this.accountLabelOverride,
  });

  @override
  State<AuthenticatorPage> createState() => _AuthenticatorPageState();
}

class _AuthenticatorPageState extends State<AuthenticatorPage> {
  static const String _demoSampleSecret = 'JBSWY3DPEHPK3PXP';

  final TextEditingController _setupController = TextEditingController();
  Timer? _timer;
  String? _savedSecret;
  String? _setupParsedSecret;
  bool _loading = true;

  bool get _isHu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _isHu ? hu : en;

  DateTime _now() => (widget.nowProvider ?? DateTime.now)();

  bool get _isDemoAccount =>
      widget.demoModeOverride ?? (DataCache.getIsDemoAccount() ?? false);

  bool get _usingDemoFallback =>
      (_savedSecret == null || _savedSecret!.isEmpty) && _isDemoAccount;

  String? get _effectiveSecret {
    if (_savedSecret != null && _savedSecret!.isNotEmpty) {
      return _savedSecret;
    }
    if (_isDemoAccount) return _demoSampleSecret;
    return null;
  }

  @override
  void initState() {
    super.initState();
    _loadSecret();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadSecret() async {
    if (widget.initialSecretOverride != null) {
      _savedSecret = widget.initialSecretOverride;
      _loading = false;
      return;
    }
    final stored = await DataCache.getTotpSecret();
    if (!mounted) return;
    setState(() {
      _savedSecret = stored;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _setupController.dispose();
    super.dispose();
  }

  String _accountLabel() {
    if (widget.accountLabelOverride != null &&
        widget.accountLabelOverride!.isNotEmpty) {
      return widget.accountLabelOverride!;
    }
    if (_usingDemoFallback) return 'DEMO';

    final user = (DataCache.getUsername() ?? '').trim();
    final rawUrl = (DataCache.getInstituteUrl() ?? '').trim();
    final host = rawUrl
        .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
        .replaceAll(RegExp(r'/MobileService\.svc$', caseSensitive: false), '')
        .replaceAll(RegExp(r'/$'), '');

    if (user.isNotEmpty && host.isNotEmpty) return '$user · $host';
    if (user.isNotEmpty) return user;
    if (host.isNotEmpty) return host;
    return 'Neptun';
  }

  Future<void> _copyText(String text, String snackMessage) async {
    // Everything copied here is a 2FA key or code.
    try {
      await BiometricLock.channel.invokeMethod('copySensitive', {'text': text});
    } on MissingPluginException {
      await Clipboard.setData(ClipboardData(text: text));
    }
    AppHaptics.lightImpact();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(snackMessage),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _saveSecret(String secret) async {
    await DataCache.setTotpSecret(secret);
    AppHaptics.lightImpact();
    if (!mounted) return;
    setState(() {
      _savedSecret = secret;
      _setupController.clear();
      _setupParsedSecret = null;
    });
  }

  Future<void> _deleteSecret() async {
    final theme = AppColors.getTheme();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.rootBackground,
        title: Text(
          _t('2FA kulcs törlése', 'Delete 2FA key'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold),
        ),
        content: Text(
          _t(
            'Ha törlöd a kulcsot, az NHNK többé nem tud 2FA kódokat generálni és nem tud automatikusan visszalépni.',
            'If you delete the key, NHNK can no longer generate 2FA codes or automatically re-authenticate.',
          ),
          style: TextStyle(color: theme.textColor.withValues(alpha: 0.78)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              _t('Mégse', 'Cancel'),
              style: TextStyle(color: theme.textColor.withValues(alpha: 0.7)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              _t('Törlés', 'Delete'),
              style: TextStyle(color: theme.errorRed, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await DataCache.setTotpSecret(null);
    AppHaptics.lightImpact();
    if (!mounted) return;
    setState(() => _savedSecret = null);
  }

  void _showReplaceDialog() {
    final theme = AppColors.getTheme();
    final controller = TextEditingController();
    String? parsed;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            backgroundColor: theme.rootBackground,
            title: Text(
              _t('2FA kulcs cseréje', 'Replace 2FA key'),
              style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t(
                      'Illessz be egy új Base32 kulcsot vagy otpauth:// linket a Neptunból.',
                      'Paste a new Base32 key or otpauth:// link from Neptun.',
                    ),
                    style: TextStyle(
                      color: theme.textColor.withValues(alpha: 0.72),
                      fontSize: 12.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _TotpKeyField(
                    controller: controller,
                    parsedSecret: parsed,
                    now: _now(),
                    autofocus: true,
                    onChanged: (nextParsed) =>
                        setDialogState(() => parsed = nextParsed),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  _t('Mégse', 'Cancel'),
                  style: TextStyle(color: theme.textColor.withValues(alpha: 0.7)),
                ),
              ),
              TextButton(
                onPressed: parsed == null
                    ? null
                    : () async {
                        final toSave = parsed!;
                        Navigator.pop(ctx);
                        await _saveSecret(toSave);
                      },
                child: Text(
                  _t('Mentés', 'Save'),
                  style: TextStyle(
                    color: parsed == null
                        ? theme.textColor.withValues(alpha: 0.3)
                        : theme.secondary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ).whenComplete(controller.dispose);
  }

  Future<void> _revealAndExportSecret() async {
    final secret = _savedSecret;
    if (secret == null || secret.isEmpty) return;

    if (BiometricLock.shouldRequireLock()) {
      final ok = await BiometricLock.authenticate(
        title: _t('2FA kulcs megjelenítése', 'Reveal 2FA key'),
        subtitle: _t(
          'Azonosítsd magad a titkos kulcs és QR-kód megtekintéséhez',
          'Authenticate to view the secret key and QR code',
        ),
      );
      if (!ok || !mounted) return;
    }

    final theme = AppColors.getTheme();
    final user = (DataCache.getUsername() ?? '').trim();
    final uri = Totp.buildOtpAuthUri(
      secret: secret,
      account: user.isNotEmpty ? user : 'Neptun',
    );

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.rootBackground,
        title: Text(
          _t('2FA kulcs és QR-export', '2FA Key & QR Export'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                ),
                child: _OtpQrView(data: uri, size: 180),
              ),
              const SizedBox(height: 14),
              Text(
                _t(
                  'Másold át egy másik hitelesítő appba, vagy őrizd meg biztonságos helyen.',
                  'Scan with another authenticator app or store safely as a backup.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: theme.textColor.withValues(alpha: 0.72),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.textColor.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(AppRadius.small),
                  border: Border.all(
                    color: theme.textColor.withValues(alpha: 0.12),
                  ),
                ),
                child: SelectableText(
                  secret,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: theme.textColor,
                    fontFamily: 'monospace',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.1,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _copyText(
                secret,
                _t('Titkos kulcs másolva', 'Secret key copied'),
              );
            },
            icon: Icon(Icons.copy_rounded, size: 16, color: theme.secondary),
            label: Text(
              _t('Kulcs másolása', 'Copy key'),
              style: TextStyle(color: theme.secondary, fontWeight: FontWeight.bold),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              _t('Bezárás', 'Close'),
              style: TextStyle(color: theme.textColor.withValues(alpha: 0.75)),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final secret = _effectiveSecret;

    return Scaffold(
      backgroundColor: theme.rootBackground,
      appBar: AppBar(
        backgroundColor: theme.rootBackground,
        elevation: 0,
        iconTheme: IconThemeData(color: theme.textColor),
        title: Text(
          _t('2FA kódgenerátor', '2FA Authenticator'),
          style: TextStyle(
            color: theme.textColor,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: theme.secondary),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
              children: secret != null
                  ? _buildActiveContent(theme, secret)
                  : _buildEmptyContent(theme),
            ),
    );
  }

  List<Widget> _buildActiveContent(AppPalette theme, String secret) {
    final now = _now();
    final code = Totp.generate(secret, at: now) ?? '000000';
    final nextCode = Totp.generateNext(secret, at: now) ?? '';
    final remaining = Totp.remainingSeconds(at: now);
    final progress = Totp.windowProgress(at: now);
    final urgent = remaining <= 5;
    final accent = urgent ? theme.errorRed : theme.secondary;

    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: theme.textColor.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(
                color: theme.textColor.withValues(alpha: 0.12),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.verified_user_rounded,
                  size: 16,
                  color: theme.secondary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _accountLabel(),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textColor.withValues(alpha: 0.85),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_usingDemoFallback)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: theme.secondary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Text(
                'DEMO',
                style: TextStyle(
                  color: theme.secondary,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 16),
      Material(
        color: theme.textColor.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppRadius.large),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.large),
          onTap: () => _copyText(
            code,
            _t('Kód másolva', 'Code copied'),
          ),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.large),
              border: Border.all(
                color: accent.withValues(alpha: 0.38),
                width: 1.2,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          Totp.formatCode(code),
                          style: TextStyle(
                            color: theme.textColor,
                            fontSize: 40,
                            fontWeight: FontWeight.w800,
                            fontFamily: 'monospace',
                            letterSpacing: 2,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CircularProgressIndicator(
                            value: progress,
                            strokeWidth: 4.5,
                            backgroundColor:
                                theme.textColor.withValues(alpha: 0.12),
                            valueColor: AlwaysStoppedAnimation<Color>(accent),
                          ),
                          Text(
                            '${remaining}s',
                            style: TextStyle(
                              color: accent,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        nextCode.isEmpty
                            ? _t('Koppints a másoláshoz', 'Tap to copy')
                            : _t(
                                'Következő: ${Totp.formatCode(nextCode)}',
                                'Next: ${Totp.formatCode(nextCode)}',
                              ),
                        style: TextStyle(
                          color: theme.textColor.withValues(alpha: 0.65),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => _copyText(
                        code,
                        _t('Kód másolva', 'Code copied'),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.secondary.withValues(alpha: 0.16),
                        foregroundColor: theme.secondary,
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(_t('Másolás', 'Copy')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Text(
        _t(
          'Használd ezt a 6 jegyű kódot webes Neptun belépéshez, miközben az NHNK ugyanazzal a kulccsal automatikusan megújítja a munkamenetedet.',
          'Use this 6-digit code when signing into web Neptun, while NHNK uses the same key to renew your session automatically.',
        ),
        style: TextStyle(
          color: theme.textColor.withValues(alpha: 0.68),
          fontSize: 13,
          height: 1.4,
        ),
      ),
      if (!_usingDemoFallback) ...[
        const SizedBox(height: 24),
        Text(
          _t('Kulcs kezelése', 'Key management'),
          style: TextStyle(
            color: theme.textColor.withValues(alpha: 0.6),
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 10),
        _ActionCard(
          theme: theme,
          children: [
            ListTile(
              leading: Icon(Icons.edit_rounded, color: theme.textColor),
              title: Text(
                _t('Kulcs cseréje', 'Replace key'),
                style: TextStyle(
                  color: theme.textColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                _t(
                  'Új Base32 kulcs vagy otpauth:// link mentése',
                  'Save a new Base32 secret or otpauth:// link',
                ),
                style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 12),
              ),
              onTap: () {
                AppHaptics.lightImpact();
                _showReplaceDialog();
              },
            ),
            Divider(height: 1, color: theme.textColor.withValues(alpha: 0.08)),
            ListTile(
              leading: Icon(Icons.qr_code_2_rounded, color: theme.textColor),
              title: Text(
                _t('Kulcs megjelenítése / QR export', 'Reveal / Export key (QR)'),
                style: TextStyle(
                  color: theme.textColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                _t(
                  'Átvitel másik hitelesítő appba vagy mentéshez',
                  'Transfer to another authenticator app or back up',
                ),
                style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 12),
              ),
              onTap: () {
                AppHaptics.lightImpact();
                _revealAndExportSecret();
              },
            ),
            Divider(height: 1, color: theme.textColor.withValues(alpha: 0.08)),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: theme.errorRed),
              title: Text(
                _t('Kulcs törlése', 'Delete key'),
                style: TextStyle(
                  color: theme.errorRed,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () {
                AppHaptics.lightImpact();
                _deleteSecret();
              },
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _buildEmptyContent(AppPalette theme) {
    return [
      _ActionCard(
        theme: theme,
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, color: theme.secondary, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _t(
                    'Neptun 2FA kódgenerátor beállítása',
                    'Set up Neptun 2FA Authenticator',
                  ),
                  style: TextStyle(
                    color: theme.textColor,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _t(
              'A webes Neptunban (Saját adatok → Beállítások → Kétfaktoros hitelesítés) kapott titkos kulcsot vagy otpauth:// linket ide beillesztve az NHNK automatikusan megújítja a belépésedet, és külön hitelesítő app nélkül is generál 6 jegyű kódokat a webes Neptunhoz.',
              'Paste the setup key or otpauth:// link from web Neptun (Personal data → Settings → Two-factor authentication). Saving it lets NHNK renew your session automatically and act as your 2FA code generator for web Neptun.',
            ),
            style: TextStyle(
              color: theme.textColor.withValues(alpha: 0.78),
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _t(
              'Figyelem: ha elmented a kulcsot, a kétlépcsős védelem ezen a készüléken gyakorlatilag egylépcsőssé válik.',
              'Note: saving the secret makes two-factor protection effectively single-factor on this device.',
            ),
            style: TextStyle(
              color: theme.errorRed.withValues(alpha: 0.9),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          _TotpKeyField(
            controller: _setupController,
            parsedSecret: _setupParsedSecret,
            now: _now(),
            onChanged: (nextParsed) =>
                setState(() => _setupParsedSecret = nextParsed),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _setupParsedSecret == null
                  ? null
                  : () => _saveSecret(_setupParsedSecret!),
              style: FilledButton.styleFrom(
                backgroundColor: theme.secondary,
                foregroundColor: theme.onSecondary,
                disabledBackgroundColor:
                    theme.textColor.withValues(alpha: 0.12),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                ),
              ),
              child: Text(
                _t('Mentés', 'Save'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ),
          ),
        ],
      ),
    ];
  }
}

class _TotpKeyField extends StatelessWidget {
  final TextEditingController controller;
  final String? parsedSecret;
  final DateTime now;
  final ValueChanged<String?> onChanged;
  final bool autofocus;

  const _TotpKeyField({
    required this.controller,
    required this.parsedSecret,
    required this.now,
    required this.onChanged,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final isHu = AppStrings.getCurrentLangCode() == 'hu';
    final preview =
        parsedSecret == null ? null : Totp.generate(parsedSecret!, at: now);
    final hasInput = controller.text.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: controller,
          autofocus: autofocus,
          autocorrect: false,
          enableSuggestions: false,
          style: TextStyle(
            color: theme.textColor,
            fontSize: 13.5,
            fontFamily: 'monospace',
          ),
          decoration: InputDecoration(
            hintText: isHu
                ? 'pl. JBSWY3DPEHPK3PXP vagy otpauth://...'
                : 'e.g. JBSWY3DPEHPK3PXP or otpauth://...',
            hintStyle: TextStyle(
              color: AppColors.mutedText(0.35),
              fontSize: 12.5,
            ),
            filled: true,
            fillColor: theme.textColor.withValues(alpha: 0.06),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.medium),
              borderSide: BorderSide.none,
            ),
          ),
          onChanged: (val) => onChanged(usableTotpSecret(val)),
        ),
        if (hasInput) ...[
          const SizedBox(height: 10),
          Text(
            preview == null
                ? (isHu ? 'Érvénytelen kulcs' : 'Invalid key')
                : (isHu
                    ? 'Jelenlegi kód: ${Totp.formatCode(preview)}'
                    : 'Current code: ${Totp.formatCode(preview)}'),
            style: TextStyle(
              color: preview == null ? theme.errorRed : theme.secondary,
              fontWeight: FontWeight.bold,
              fontSize: 13.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

class _ActionCard extends StatelessWidget {
  final AppPalette theme;
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  const _ActionCard({
    required this.theme,
    required this.children,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );

    return Material(
      color: theme.textColor.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.large),
        side: BorderSide(color: theme.textColor.withValues(alpha: 0.1)),
      ),
      clipBehavior: Clip.antiAlias,
      child: padding == null
          ? content
          : Padding(padding: padding!, child: content),
    );
  }
}

class _OtpQrView extends StatelessWidget {
  final String data;
  final double size;

  const _OtpQrView({required this.data, required this.size});

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    return CustomPaint(
      size: Size.square(size),
      painter: _OtpQrPainter(qrImage: QrImage(qrCode)),
    );
  }
}

class _OtpQrPainter extends CustomPainter {
  final QrImage qrImage;

  const _OtpQrPainter({required this.qrImage});

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final moduleSize = size.width / count;
    final paint = Paint()..color = Colors.black;
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (qrImage.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(
              col * moduleSize,
              row * moduleSize,
              moduleSize + 0.35,
              moduleSize + 0.35,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OtpQrPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage;
}
