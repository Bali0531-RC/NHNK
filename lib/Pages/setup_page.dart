import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:typed_data' show Uint8List;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:nhnk/API/diag_log.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/haptics.dart';
import 'package:nhnk/language.dart';
import '../API/api_coms.dart' as api;
import '../Misc/custom_snackbar.dart';
import '../biometric_lock.dart';
import '../accounts.dart';
import '../storage.dart' as storage;
import '../storage.dart';
import 'main_page.dart' as main_page;
import 'onboarding/onboarding_shell.dart';
import 'onboarding/onboarding_steps.dart' as onboarding;
import '../Popups/popups.dart';

class SetupPageURLInput extends StatefulWidget{
  const SetupPageURLInput({super.key});
  @override
  State<StatefulWidget> createState() => _SetupPageURLInputState();
}
class _SetupPageURLInputState extends State<SetupPageURLInput>{

  bool _canProceed = false;

  void proceedToLogin(){
    if(!_canProceed){
      return;
    }

    PageDTO.customURL = PageDTO.normalizeCustomNeptunUrl(_rawNeptunURL);

    Navigator.push(context, MaterialPageRoute(builder: (context) => const SetupPageLogin()));
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: AppColors.isDarktheme() ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: AppColors.getTheme().rootBackground, // navigation bar color
      statusBarColor: AppColors.getTheme().rootBackground, // status bar color
    ));

    AppColors.subThemeChangeCallback((){
      if(!mounted){
        return;
      }
      setState(() {

      });
    });

    FlutterNativeSplash.remove();
  }

  String _snackbarMessage = "";
  Duration _displayDuration = Duration.zero;
  bool _shouldShowSnackbar = false;

  void _showSnackbar(String text, int displayDurationSec){
    if(!mounted){
      return;
    }
    setState(() {
      _shouldShowSnackbar = true;
      _displayDuration = Duration(seconds: displayDurationSec);
      _snackbarMessage = text;
    });
  }

  double _horizontalDrag = 0;
  bool _dragDebounce = false;
  String _rawNeptunURL = "";
  Timer? _warnTimer;

  @override
  void dispose() {
    _warnTimer?.cancel();
    super.dispose();
  }

  void _onUrlChanged(String value){
    AppHaptics.textEditingImpact();
    setState(() {
      _canProceed = false;
      PageDTO.validatedURL = false;
    });
    _rawNeptunURL = value.trim();
    _warnTimer?.cancel();
    final isValid = PageDTO.isValidCustomNeptunUrl(_rawNeptunURL);
    PageDTO.validatedURL = isValid;
    if(_rawNeptunURL.isEmpty){
      return;
    }
    if(isValid){
      setState(() {
        _canProceed = true;
      });
      return;
    }
    _warnTimer = Timer(const Duration(seconds: 2),(){
      _showSnackbar(AppStrings.getLanguagePack().urlLogin_setupPage_InstituteNeptunUrlInvalid, 18);
      AppHaptics.attentionLightImpact();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final pack = AppStrings.getLanguagePack();
    return GestureDetector(
      onHorizontalDragStart: (_){
        _horizontalDrag = 0;
        _dragDebounce = false;
      },
      onHorizontalDragEnd: (_){
        _horizontalDrag = 0;
        _dragDebounce = false;
      },
      onHorizontalDragUpdate: (e){
        _horizontalDrag += e.delta.dx;
        if(_horizontalDrag <= -25 && !_dragDebounce){
          _horizontalDrag = 0;
          _dragDebounce = true;

          if(!_canProceed){
            _showSnackbar(pack.urlLogin_setupPage_InvalidUrl, 5);
            AppHaptics.attentionLightImpact();
            return;
          }

          AppHaptics.lightImpact();
          proceedToLogin();
        }
        else if(_horizontalDrag >= 25 && !_dragDebounce){
          _horizontalDrag = 0;
          _dragDebounce = true;

          AppHaptics.lightImpact();
          Navigator.pop(context);
        }
      },
      child: OnboardingShell(
        // Alternative to step 3, so it shows the same position in the flow.
        step: 3,
        totalSteps: 4,
        title: pack.urlLogin_setupPage_LoginViaURlHeader,
        primaryLabel: pack.any_setupPage_ProceedLogin,
        onPrimary: _canProceed ? proceedToLogin : null,
        secondary: OnboardingQuietButton(
          icon: Icons.help_outline_rounded,
          label: pack.urlLogin_setupPage_WhereIsURLHelper,
          onTap: (){
            _showSnackbar(pack.urlLogin_setupPage_WhereIsURLHelperDescription, 18);
            AppHaptics.attentionLightImpact();
          },
        ),
        overlays: [
            Visibility(
              visible: _shouldShowSnackbar,
              child: AppSnackbar(text: _snackbarMessage, displayDuration: _displayDuration, changer: (){
                if(!mounted){
                  return;
                }
                AppSnackbar.cancelTimer();
                setState(() {
                  _shouldShowSnackbar = false;
                });
              }, state: _shouldShowSnackbar,
              ),
            ),
        ],
        child: TextField(
          keyboardType: TextInputType.url,
          decoration: onboardingFieldDecoration(
            label: pack.urlLogin_setupPage_InstituteNeptunUrl,
            suffix: Icon(Icons.link_rounded, color: theme.textColor.withValues(alpha: .7)),
          ),
          style: TextStyle(fontSize: 16, color: theme.textColor, fontWeight: FontWeight.w600),
          autofocus: true,
          enableSuggestions: false,
          autocorrect: false,
          onChanged: _onUrlChanged,
        ),
      ),
    );
  }
}

class SetupPageLogin extends StatefulWidget{
  const SetupPageLogin({super.key});
  @override
  State<StatefulWidget> createState() => _SetupPageLoginState();
}
class _SetupPageLoginState extends State<SetupPageLogin>{

  String _username = '';
  String _password = '';

  TextEditingController _usernameController = TextEditingController();
  TextEditingController _passwordController = TextEditingController();

  bool _obscureText = true;
  bool _canProceed = false;
  //bool _canGoBack = true;

  bool _isLoading = false;

  bool _paintRed = false;

  Timer? _loadingTimer;
  // Static, so that leaving the page and coming back does not reset them.
  static DateTime? _cooldownUntil;
  Timer? _cooldownTimer;

  int get _cooldownRemaining {
    if (_cooldownUntil == null) return 0;
    final diff = _cooldownUntil!.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    if (seconds <= 0) {
      _cooldownUntil = null;
      return;
    }
    _cooldownUntil = DateTime.now().add(Duration(seconds: seconds));
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_cooldownRemaining <= 0) {
        t.cancel();
        setState(() => _cooldownUntil = null);
      } else {
        setState(() {});
      }
    });
  }

  @override
  void initState() {
    super.initState();
    if (_cooldownRemaining > 0) _startCooldown(_cooldownRemaining);
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: AppColors.isDarktheme() ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: AppColors.getTheme().rootBackground, // navigation bar color
      statusBarColor: AppColors.getTheme().rootBackground, // status bar color
    ));

    AppColors.subThemeChangeCallback((){
      if(!mounted){
        return;
      }
      setState(() {

      });
    });

    FlutterNativeSplash.remove();

    _username = PageDTO.username ?? "";
    _password = PageDTO.password ?? "";

    _usernameController.text = _username;
    _passwordController.text = _password;

    _canProceed = _password.isNotEmpty && _username.isNotEmpty;
  }

  bool _showNeptunServerError = false;

  Future<void> _performFullCleanReset() async {
    AppHaptics.lightImpact();
    await AccountStore.logoutEverything();
    PageDTO.institutes = null;
    PageDTO.selected = null;
    PageDTO.username = null;
    PageDTO.password = null;
    PageDTO.customURL = null;
    PageDTO.validatedURL = false;
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const onboarding.OnboardingTermsPage()),
      (route) => false,
    );
  }

  Future<void> _offerCleanResetDialog({String? reason}) async {
    if (!mounted) return;
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final theme = AppColors.getTheme();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.rootBackground,
        title: Text(
          hu ? 'Adatok alaphelyzetbe állítása' : 'Reset app data',
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 18),
        ),
        content: Text(
          reason ??
              (hu
                  ? 'Ha frissítés vagy újratelepítés után beragadtak a korábbi titkosított adatok, egy érintéssel teljesen törölheted az alkalmazás gyorsítótárát és tisztán újrakezdheted a beállítást.'
                  : 'If encrypted data from a previous install got stuck after an update or reinstall, you can wipe all app data and start fresh from the welcome screen.'),
          style: TextStyle(color: theme.textColor.withValues(alpha: 0.8), fontSize: 14, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              hu ? 'Mégse' : 'Cancel',
              style: TextStyle(color: theme.textColor.withValues(alpha: 0.6)),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: theme.errorRed),
            onPressed: () {
              Navigator.of(ctx).pop();
              _performFullCleanReset();
            },
            child: Text(
              hu ? 'Összes adat törlése és újrakezdés' : 'Wipe all data & start fresh',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  void finishLogin(){
    api.Institute selected = api.Institute('ERROR', '');
    try {
      if(PageDTO.validatedURL){
        if(PageDTO.customURL != null && PageDTO.customURL!.isNotEmpty){
          RegExp regex = RegExp(r'/hallgato/login\.aspx');
          var correctedURL = PageDTO.customURL!.trim().toLowerCase();

          if(correctedURL.contains(regex)){
            correctedURL = correctedURL.replaceAll(regex, '/hallgato/MobileService.svc');
            PageDTO.customURL = correctedURL;
          }
          // ÚJ: Óbudai Egyetem linkjének megtisztítása
          else if (correctedURL.contains("uni-obuda.hu/ujhallgato")) {
            correctedURL = correctedURL.replaceAll(RegExp(r'/login/?$'), '');
            PageDTO.customURL = correctedURL;
          }

          selected = api.Institute('URL', PageDTO.customURL!);
        }
      }
      else if (PageDTO.institutes != null && PageDTO.selected != null) {
        for(var item in PageDTO.institutes!){
          if(item.Name == PageDTO.selected){
            selected = item;
            break;
          }
        }
      }
    } catch (_) {}

    if (selected.URL.isEmpty) {
      final fallbackUrl = storage.DataCache.getInstituteUrl() ?? '';
      if (fallbackUrl.isNotEmpty) {
        selected = api.Institute(PageDTO.selected ?? 'URL', fallbackUrl);
      } else {
        _offerCleanResetDialog(
          reason: AppStrings.getCurrentLangCode() == 'hu'
              ? 'Nem található a kiválasztott intézmény címe (érvénytelen gyorsítótár). Töröld az adatokat a tiszta újrakezdéshez.'
              : 'Selected institution URL is missing (invalid cache). Wipe app data to start fresh.',
        );
        return;
      }
    }

    if (_cooldownRemaining > 0) {
      _showSnackbar(
        AppStrings.getCurrentLangCode() == 'hu'
            ? 'Várj $_cooldownRemaining mp-et a következő próbálkozás előtt.'
            : 'Wait ${_cooldownRemaining}s before trying again.',
        4,
      );
      return;
    }

    setState(() {
      _canProceed = false;
      //_canGoBack = false;
      _isLoading = true;
      _showNeptunServerError = false;
    });

    _loadingTimer?.cancel();

    _loadingTimer = Timer(const Duration(seconds: 7), (){
      if(!_isLoading || !mounted){
        return;
      }
      setState(() {
        _showNeptunServerError = true;
      });
    });

    api.InstitutesRequest.validateLoginCredentials(selected, _username.trim().toUpperCase(), _password).then((value) async
    {
      if(value == 1){ // 1: SIKERES BELÉPÉS
        await storage.DataCache.setUsername(_username.trim().toUpperCase());
        await storage.DataCache.setPassword(_password);
        if ((storage.DataCache.getInstituteUrl() ?? '').isEmpty) {
          await storage.DataCache.setInstituteUrl(selected.URL);
        }
        _failedAttempts = 0;
        await storage.DataCache.setHasLogin(1);
        await AccountStore.adoptParked();
        BiometricLock.markSessionUnlocked();
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (context) => const main_page.HomePage()),
          (route) => false,
        );
        return;
      }
      else if(value == 2){ // 2: 2FA SZÜKSÉGES
        if (!mounted) return;
        setState(() {
          _isLoading = false; // Kikapcsoljuk a töltőképernyőt a 2FA-hoz!
        });
        // The popup closes itself once a code is accepted, so the home page is
        // pushed only after it is gone. Navigating while it was still animating out
        // used to pop the new home page and leave a black screen.
        final accepted = await showTwoFactorPopup(
          context,
          onSubmit: (answer) async {
            final isOk = await api.InstitutesRequest.submitTwoFactorCode(
                _username.trim().toUpperCase(), _password, answer.code);
            if (isOk) {
              await storage.DataCache.setUsername(_username.trim().toUpperCase());
              await storage.DataCache.setPassword(_password);
              if ((storage.DataCache.getInstituteUrl() ?? '').isEmpty) {
                await storage.DataCache.setInstituteUrl(selected.URL);
              }
              // The pasted key is stored only now that Neptun accepted its code.
              if (answer.secretToSave != null) {
                await storage.DataCache.setTotpSecret(answer.secretToSave);
              }
              await storage.DataCache.setHasLogin(1);
              await AccountStore.adoptParked();
              BiometricLock.markSessionUnlocked();
              _failedAttempts = 0;
              return true;
            }
            _failedAttempts++;
            Fluttertoast.showToast(
              msg: api.InstitutesRequest.lastLoginThrottled
                  ? (AppStrings.getCurrentLangCode() == 'hu'
                      ? "A Neptun átmenetileg letiltotta a próbálkozást. Várj, mielőtt újra megadnál kódot."
                      : "Neptun is blocking attempts for now. Wait before entering another code.")
                  : (AppStrings.getCurrentLangCode() == 'hu'
                      ? "Hibás vagy lejárt kód, próbáld újra"
                      : "Wrong or expired code, try again"),
              toastLength: Toast.LENGTH_LONG,
              gravity: ToastGravity.SNACKBAR,
              backgroundColor: AppColors.getTheme().rootBackground,
              textColor: AppColors.getTheme().textColor,
            );
            return false;
          },
        );
        if (!mounted) return;
        if (accepted) {
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (context) => const main_page.HomePage()),
            (route) => false,
          );
          return;
        }
        // Cancelled without a valid code: let the user try the login again, after
        // a pause if the codes were refused.
        final pause = PageDTO.loginCooldownSeconds(_failedAttempts);
        if (pause > 0) _startCooldown(pause);
        setState(() {
          _isLoading = false;
          _canProceed = _password.isNotEmpty && _username.isNotEmpty;
        });
        return;
      }
      else { // 0: HIBÁS JELSZÓ VAGY NEPTUN KÓD
        AppHaptics.attentionLightImpact();
        _failedAttempts++;
        final cooldownSec = PageDTO.loginCooldownSeconds(_failedAttempts);
        if (cooldownSec > 0 && !api.InstitutesRequest.lastLoginWasNetworkFailure) {
          _startCooldown(cooldownSec);
        }

        // Neptun suspends an account after enough failed attempts, and the app used to
        // show every failure as a wrong password, so the obvious response was to try
        // again. Say what the server actually said, and say when to stop.
        final serverSaid = api.InstitutesRequest.lastLoginMessage;
        final diag = api.InstitutesRequest.lastLoginDiagnostics;
        final diagSuffix = (DiagLog.enabled && diag != null && diag.isNotEmpty) ? '\n[$diag]' : '';
        if(api.InstitutesRequest.lastLoginWasNetworkFailure){
          _showSnackbar(
              (AppStrings.getCurrentLangCode() == 'hu'
                  ? 'Nem sikerült elérni a Neptunt. Ez nem a jelszavadon múlik.'
                  : 'Could not reach Neptun. This is not about your password.') +
                  diagSuffix,
              diagSuffix.isEmpty ? 6 : 15);
        }
        else if(serverSaid != null && serverSaid.isNotEmpty){
          _showSnackbar(serverSaid, 8);
        }
        else if(diagSuffix.isNotEmpty){
          _showSnackbar(
              (AppStrings.getCurrentLangCode() == 'hu'
                  ? 'Az ELTE belépés nem sikerült.'
                  : 'ELTE login failed.') +
                  diagSuffix,
              15);
        }
        else if(_failedAttempts >= 3){
          _showSnackbar(
              AppStrings.getCurrentLangCode() == 'hu'
                  ? 'Több sikertelen próbálkozás. A Neptun zárolhatja a fiókodat, ellenőrizd a jelszavad a Neptun weben.'
                  : 'Several failed attempts. Neptun can suspend your account, so check your password on the Neptun website.',
              8);
        }

        if (mounted) {
          setState(() {
            _paintRed = true;
            _canProceed = true;
            _isLoading = false;
            _showNeptunServerError = false;
          });
        }
      }
    }).catchError((Object err) {
      if (mounted) {
        setState(() {
          _paintRed = true;
          _canProceed = true;
          _isLoading = false;
          _showNeptunServerError = false;
        });
        _offerCleanResetDialog(
          reason: AppStrings.getCurrentLangCode() == 'hu'
              ? 'Váratlan hiba történt a belépés során ($err). Szeretnéd törölni a beragadt alkalmazásadatokat és tisztán újrakezdeni?'
              : 'An unexpected error occurred during sign-in ($err). Would you like to wipe all cached app data and start fresh?',
        );
      }
    });
  }

  @override
  void dispose() {
    _loadingTimer?.cancel();
    _cooldownTimer?.cancel();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String _snackbarMessage = "";
  Duration _displayDuration = Duration.zero;
  bool _shouldShowSnackbar = false;

  /// Counted so the app can warn before Neptun locks the account, rather than after.
  static final Map<String, int> _failures = {};
  int get _failedAttempts => _failures[_username.trim().toUpperCase()] ?? 0;
  set _failedAttempts(int n) => _failures[_username.trim().toUpperCase()] = n;

  void _showSnackbar(String text, int displayDurationSec){
    if(!mounted){
      return;
    }
    setState(() {
      _shouldShowSnackbar = true;
      _displayDuration = Duration(seconds: displayDurationSec);
      _snackbarMessage = text;
    });
  }

  String _testLogText() => DiagLog.dump(
        header: 'distribution=${const String.fromEnvironment('NHNK_DISTRIBUTION', defaultValue: 'unset')}',
      );

  Future<void> _copyTestLog() async {
    await Clipboard.setData(ClipboardData(text: _testLogText()));
    AppHaptics.lightImpact();
    Fluttertoast.showToast(
      msg: AppStrings.getCurrentLangCode() == 'hu' ? 'Napló a vágólapra másolva' : 'Log copied',
    );
  }

  Future<void> _saveTestLog() async {
    try {
      final saved = await FilePicker.saveFile(
        dialogTitle: AppStrings.getCurrentLangCode() == 'hu' ? 'Napló mentése' : 'Save log',
        fileName: 'nhnk-teszt-naplo.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList(utf8.encode(_testLogText())),
      );
      if (saved != null) {
        Fluttertoast.showToast(
          msg: AppStrings.getCurrentLangCode() == 'hu' ? 'Napló elmentve' : 'Log saved',
        );
      }
    } catch (_) {
      // Saving is best effort; copying always works.
      await _copyTestLog();
    }
  }

  Widget _buildTestLogButtons() {
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final color = AppColors.getTheme().textColor.withValues(alpha: 0.75);
    return Column(
      children: [
        Text(
          hu
              ? 'Tesztverzió: a napló nem tartalmaz jelszót, tokent vagy személyes adatot.'
              : 'Test build: the log contains no passwords, tokens or personal data.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: color),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _copyTestLog,
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(hu ? 'Napló másolása' : 'Copy log'),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _saveTestLog,
              icon: const Icon(Icons.save_alt_rounded, size: 16),
              label: Text(hu ? 'Mentés fájlba' : 'Save to file'),
            ),
          ],
        ),
      ],
    );
  }

  double _horizontalDrag = 0;
  bool _dragDebounce = false;

  String get _instituteLabel => PageDTO.validatedURL
      ? PageDTO.customURL!.replaceAll(RegExp(r'/hallgato/login\.aspx'), '').replaceAll(RegExp(r'/hallgato/MobileService\.svc'), "").replaceAll("https://", '')
      : (PageDTO.selected ?? AppStrings.getLanguagePack().loginPage_setupPage_ActivityCacheInvalidHelper);

  void _onCredentialChanged(){
    AppHaptics.textEditingImpact();
    setState(() {
      _canProceed = _password.isNotEmpty && _username.isNotEmpty;
      _paintRed = false;
    });
  }

  Widget _instituteCard(){
    final theme = AppColors.getTheme();
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    return Semantics(
      button: true,
      label: '$_instituteLabel, ${hu ? 'módosítás' : 'change'}',
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: (){
            AppHaptics.lightImpact();
            Navigator.pop(context);
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 58),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: theme.onPrimaryContainer.withValues(alpha: 0.08),
              borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large + 2)),
              border: Border.all(color: theme.onPrimaryContainer, width: 1.5),
            ),
            child: Row(
              children: [
                Icon(Icons.account_balance_rounded, size: 20, color: theme.onPrimaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _instituteLabel,
                    style: TextStyle(color: theme.onPrimaryContainer, fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  hu ? 'módosítás' : 'change',
                  style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final pack = AppStrings.getLanguagePack();
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final fieldText = TextStyle(
      color: _paintRed ? theme.errorRed : theme.textColor,
      fontWeight: FontWeight.w600,
      fontSize: 16,
    );
    return PopScope(
      // Leaving would not stop the sign-in that is under way.
      canPop: !_isLoading,
      child: GestureDetector(
      onHorizontalDragStart: (_){
        _horizontalDrag = 0;
        _dragDebounce = false;
      },
      onHorizontalDragEnd: (_){
        _horizontalDrag = 0;
        _dragDebounce = false;
      },
      onHorizontalDragUpdate: (e){
        _horizontalDrag += e.delta.dx;
        if(_horizontalDrag <= -25 && !_dragDebounce){
          _horizontalDrag = 0;
          _dragDebounce = true;

          if(!_canProceed){
            _showSnackbar(pack.loginPage_setupPage_InvalidCredentials, 5);
            AppHaptics.attentionLightImpact();
            return;
          }

          AppHaptics.lightImpact();
          finishLogin();
        }
        else if(_horizontalDrag >= 25 && !_dragDebounce){
          _horizontalDrag = 0;
          _dragDebounce = true;

          AppHaptics.lightImpact();
          if(!_isLoading) Navigator.pop(context);
        }
      },
      child: OnboardingShell(
        // Last step of the onboarding flow.
        step: 4,
        totalSteps: 4,
        title: pack.loginPage_setupPage_LoginHeaderText,
        primaryLabel: _cooldownRemaining > 0 ? '${_cooldownRemaining}s' : pack.loginPage_setupPage_LogInButton,
        onPrimary: (_canProceed && _cooldownRemaining == 0) ? finishLogin : null,
        secondary: Column(
          children: [
            TextButton.icon(
              onPressed: () => _offerCleanResetDialog(),
              icon: Icon(
                Icons.restart_alt_rounded,
                size: 18,
                color: _paintRed ? theme.errorRed : theme.textColor.withValues(alpha: 0.55),
              ),
              label: Text(
                hu
                    ? 'Belépési hiba? Összes adat törlése és tiszta újrakezdés'
                    : 'Trouble signing in? Wipe all data & start fresh',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: _paintRed ? FontWeight.w700 : FontWeight.w500,
                  color: _paintRed ? theme.errorRed : theme.textColor.withValues(alpha: 0.55),
                ),
              ),
            ),
            // Pre-release test builds only (NHNK_DEBUG_LOG); compile-time
            // false everywhere else, so this never shows in a store build.
            if (DiagLog.enabled) ...[
              const SizedBox(height: 8),
              _buildTestLogButtons(),
            ],
          ],
        ),
        overlays: [
            Visibility(
              visible: _shouldShowSnackbar,
              child: AppSnackbar(text: _snackbarMessage, displayDuration: _displayDuration, /*dragAmmount: _snackbarDelta,*/ changer: (){
                if(!mounted){
                  return;
                }
                AppSnackbar.cancelTimer();
                setState(() {
                  _shouldShowSnackbar = false;
                });
              }, state: _shouldShowSnackbar,
              ),
            ),
            Visibility(
              visible: _isLoading,
              child: Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                  child: Container(
                      color: Colors.black.withValues(alpha: 0.4),
                      child: Column(
                        mainAxisSize: MainAxisSize.max,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              AppStrings.getLanguagePack().loginPage_setupPage_LoginInProgress,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.getTheme().textColor,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 28
                              ),
                            ),
                          ),
                          const SizedBox(height: 60),
                          Center(
                            child: CircularProgressIndicator(
                              color: AppColors.getTheme().textColor,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              api.Generic.randomLoadingComment(DataCache.getNeedFamilyFriendlyComments()!),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                  fontWeight: FontWeight.w300,
                                  fontSize: 10
                              ),
                            ),
                          ),
                          const SizedBox(height: 60),
                          Visibility(
                            visible: _showNeptunServerError,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 20),
                              child: Text(
                                AppStrings.getLanguagePack().loginPage_setupPage_LoginInProgressSlow,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: AppColors.getTheme().textColor.withValues(alpha: .3),
                                    fontWeight: FontWeight.w300,
                                    fontSize: 14
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                  ),
                ),
              ),
            ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _instituteCard(),
            const SizedBox(height: 12),
            TextField(
              decoration: onboardingFieldDecoration(
                label: pack.loginPage_setupPage_NeptunCode,
                error: _paintRed,
                suffix: Icon(Icons.person_2_rounded, color: _paintRed ? theme.errorRed : theme.textColor.withValues(alpha: .7)),
              ),
              autofocus: true,
              enableSuggestions: false,
              autocorrect: false,
              controller: _usernameController,
              textInputAction: TextInputAction.next,
              style: fieldText,
              onChanged: (value) {
                _username = value;
                _onCredentialChanged();
              },
            ),
            const SizedBox(height: 12),
            TextField(
              decoration: onboardingFieldDecoration(
                label: pack.loginPage_setupPage_Password,
                error: _paintRed,
                suffix: IconButton(
                  tooltip: hu ? 'Jelszó megjelenítése' : 'Show password',
                  icon: Icon(
                    _obscureText ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                    color: _paintRed ? theme.errorRed : theme.textColor.withValues(alpha: .7),
                  ),
                  onPressed: () {
                    AppHaptics.lightImpact();
                    setState(() {
                      _obscureText = !_obscureText;
                    });
                  },
                ),
              ),
              controller: _passwordController,
              obscureText: _obscureText,
              enableSuggestions: false,
              autocorrect: false,
              style: fieldText,
              onChanged: (value) {
                _password = value;
                _onCredentialChanged();
              },
            ),
            if (_paintRed)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 12, 6, 0),
                child: Text(
                  pack.loginPage_setupPage_InvalidCredentialsEntered,
                  style: TextStyle(color: theme.errorRed, fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    ),
    );
  }
}

class PageDTO{
  static List<api.Institute>? institutes;
  static String? selected;
  static String? username;
  static String? password;
  static String? customURL;
  static bool validatedURL = false;

  static final RegExp _legacyPath = RegExp(r'/hallgato/login\.aspx$', caseSensitive: false);
  static final RegExp _trailingLogin = RegExp(r'/login/?$', caseSensitive: false);

  static bool isValidCustomNeptunUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    // https only: the password is sent to this address, so plain http is never accepted.
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.host.isEmpty || !uri.host.contains('.')) return false;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    return segments.isNotEmpty;
  }

  static String normalizeCustomNeptunUrl(String raw) {
    // A pasted browser address may carry "?returnUrl=…" or "#/login"; the API
    // path is appended to this, so both have to go.
    var trimmed = raw.trim().split('#').first.split('?').first;
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (_legacyPath.hasMatch(trimmed)) {
      return trimmed.replaceFirst(RegExp(r'/login\.aspx$', caseSensitive: false), '/MobileService.svc');
    }
    trimmed = trimmed.replaceFirst(_trailingLogin, '');
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static int loginCooldownSeconds(int failedAttempts) {
    if (failedAttempts < 3) return 0;
    final exp = failedAttempts - 3;
    final raw = 15 * (1 << (exp > 10 ? 10 : exp));
    return raw > 300 ? 300 : raw;
  }
}