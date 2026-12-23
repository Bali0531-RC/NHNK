import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';

import '../storage.dart' as storage;
import '../biometric_lock.dart';
import '../accounts.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../Pages/onboarding/onboarding_steps.dart' as onboarding;
import '../Pages/startup_page.dart' as root_page;

String _t(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

/// One saved or active account as a card row.
class AccountTile extends StatelessWidget {
  final SavedAccount account;
  final bool active;
  final VoidCallback? onTap;
  final VoidCallback? onForget;

  const AccountTile({super.key, required this.account, this.active = false, this.onTap, this.onForget});

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final initial = account.username.isEmpty ? '?' : account.username.substring(0, 1).toUpperCase();
    return Semantics(
      button: onTap != null,
      selected: active,
      label: '${account.username}, ${account.host}${active ? _t(', aktív', ', active') : ''}',
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: active ? theme.onPrimaryContainer.withValues(alpha: 0.08) : theme.textColor.withValues(alpha: 0.03),
          borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large + 2)),
          border: Border.all(
            color: active ? theme.onPrimaryContainer : theme.textColor.withValues(alpha: 0.16),
            width: active ? 1.5 : 1.2,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large + 2)),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 19,
                    backgroundColor: theme.onPrimaryContainer.withValues(alpha: 0.18),
                    child: Text(initial, style: TextStyle(color: theme.onPrimaryContainer, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(account.username,
                            style: TextStyle(color: theme.textColor, fontSize: 15, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(account.host,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12.5)),
                      ],
                    ),
                  ),
                  if (active)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Icon(Icons.check_circle_rounded, color: theme.onPrimaryContainer),
                    )
                  else if (onForget != null)
                    IconButton(
                      tooltip: _t('Fiók eltávolítása erről a telefonról', 'Remove account from this phone'),
                      icon: Icon(Icons.delete_outline_rounded, color: AppColors.mutedText(0.6)),
                      onPressed: onForget,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Runs [work] behind a blocking spinner, then restarts the UI from the start page.
Future<void> _runAndRestart(BuildContext context, Future<void> Function() work, {Widget? landOn}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: Center(child: CircularProgressIndicator(color: AppColors.getTheme().onPrimaryContainer)),
    ),
  );
  try {
    await work();
  } catch (e, stack) {
    // The startup screen sorts out whatever state is left (it re-checks the
    // login); the person at least learns the switch did not happen.
    debugPrint('Account change failed: $e\n$stack');
    Fluttertoast.showToast(
      msg: AppStrings.getCurrentLangCode() == 'hu'
          ? 'A fiókváltás nem sikerült. Jelentkezz be újra, ha kell.'
          : 'Could not change account. Sign in again if needed.',
      toastLength: Toast.LENGTH_LONG,
    );
  } finally {
    nav.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => landOn ?? const root_page.Splitter()),
      (route) => false,
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String body, String action) async {
  final theme = AppColors.getTheme();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title, style: TextStyle(color: theme.onPrimaryContainer, fontWeight: FontWeight.w700)),
      content: Text(body, style: TextStyle(color: theme.textColor, height: 1.4)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(_t('Mégse', 'Cancel'), style: TextStyle(color: theme.textColor)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action, style: TextStyle(color: theme.onPrimaryContainer, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// A sign-in proves a Neptun password, not that this is the phone's owner, so
/// saved accounts want the screen lock unless it was passed. True when there is
/// nothing to protect.
Future<bool> confirmSavedAccountAccess() async {
  if (!storage.DataCache.getBiometricLockEnabled()) return true;
  if (BiometricLock.isOwnerVerified) return true;
  if ((await AccountStore.others()).isEmpty) return true;
  return BiometricLock.authenticate();
}

/// Switches to [account] and restarts the UI on it.
Future<void> switchToAccount(BuildContext context, SavedAccount account) async {
  AppHaptics.lightImpact();
  if (!await confirmSavedAccountAccess() || !context.mounted) return;
  await _runAndRestart(context, () => AccountStore.switchTo(account));
}

/// Asks, then removes [account] from this phone. True when it was removed.
Future<bool> forgetAccount(BuildContext context, SavedAccount account) async {
  final ok = await _confirm(
    context,
    _t('Fiók eltávolítása?', 'Remove account?'),
    _t('A(z) ${account.username} fiók jelszava és adatai törlődnek erről a telefonról.',
        'The password and data of ${account.username} are deleted from this phone.'),
    _t('Eltávolítás', 'Remove'),
  );
  if (!ok || !await confirmSavedAccountAccess()) return false;
  await AccountStore.forget(account);
  return true;
}

/// The drawer's "Switch account" sheet: the active account, the saved ones and a way
/// to add another.
Future<void> showAccountSwitcher(BuildContext context) async {
  final active = await AccountStore.current();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => _AccountSheet(active: active, hostContext: context),
  );
}

class _AccountSheet extends StatefulWidget {
  final SavedAccount? active;
  final BuildContext hostContext;
  const _AccountSheet({required this.active, required this.hostContext});

  @override
  State<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<_AccountSheet> {
  List<SavedAccount>? _others;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final others = await AccountStore.others();
    if (mounted) setState(() => _others = others);
  }

  Future<void> _addAccount() async {
    final host = widget.hostContext;
    Navigator.pop(context);
    final ok = await _confirm(
      host,
      _t('Új fiók hozzáadása', 'Add another account'),
      _t('A jelenlegi fiókod elmentjük ezen a telefonon, és bármikor visszaválthatsz rá. '
          'Ha mégsem lépsz be, a belépő képernyőn a mentett fiókjaid között megtalálod.',
          'Your current account is kept on this phone and you can switch back any time. '
          'If you do not finish signing in, it is listed under saved accounts on the sign-in screen.'),
      _t('Tovább', 'Continue'),
    );
    if (!ok || !host.mounted) return;
    await _runAndRestart(host, AccountStore.prepareForNewAccount, landOn: const onboarding.OnboardingConnectPage());
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final others = _others;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 14),
              child: Text(_t('Fiókváltás', 'Switch account'),
                  style: TextStyle(color: theme.onPrimaryContainer, fontSize: 22, fontWeight: FontWeight.w700)),
            ),
            if (widget.active != null) AccountTile(account: widget.active!, active: true),
            if (others == null)
              const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
            else
              for (final account in others)
                AccountTile(
                  account: account,
                  onTap: () {
                    final host = widget.hostContext;
                    Navigator.pop(context);
                    switchToAccount(host, account);
                  },
                  onForget: () async {
                    if (await forgetAccount(context, account)) _reload();
                  },
                ),
            const SizedBox(height: 4),
            OutlinedButton.icon(
              onPressed: widget.active == null ? null : _addAccount,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: Text(_t('Fiók hozzáadása', 'Add account')),
              style: OutlinedButton.styleFrom(
                foregroundColor: theme.onPrimaryContainer,
                minimumSize: const Size.fromHeight(52),
                side: BorderSide(color: theme.onPrimaryContainer, width: 1.5),
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(AppRadius.large))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
