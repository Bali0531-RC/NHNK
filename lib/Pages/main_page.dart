import 'package:nhnk/home_widgets.dart';
import '../Popups/password_retry_dialog.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:ui';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:linked_scroll_controller/linked_scroll_controller.dart';
import 'package:nhnk/API/ics_calendar.dart';
import 'package:nhnk/Misc/demo_notice.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/notifications.dart';
import '../API/api_coms.dart' as api;
import '../accounts.dart';
import '../API/neptun_extras_api.dart';
import '../Misc/auto_updater.dart';
import '../Misc/whats_new_service.dart';
import '../class_end_overrides.dart';
import '../background_worker.dart';
import '../grade_alerts.dart';
import '../haptics.dart';
import '../hidden_classes.dart';
import '../mail_alerts.dart';
import '../payments_timeline.dart';
import '../PaymentsElements/payments_timeline_view.dart';
import '../storage.dart' as storage;
import '../startup_trace.dart';
import '../study_week.dart';
import '../teachers.dart';
import '../timetable_sync.dart';
import '../TimetableElements/timetable_element_widget.dart' as t_table;
import '../Widgets/glass_surface.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import '../Pages/startup_page.dart' as root_page;
import '../Misc/app_drawer.dart';
import '../Misc/average_calculator.dart';
import '../Misc/offline_notice.dart';
import '../Popups/app_popup.dart';
import 'home/calendar_tab.dart';
import 'home/markbook_tab.dart';
import 'home/payments_tab.dart';
import 'home/periods_tab.dart';
import 'home/mails_tab.dart';
import 'home/home_lists.dart';
import 'home/week_builder.dart';
import '../Popups/popups.dart';
import 'package:nhnk/platform_support.dart';
import '../Misc/text_search.dart';
import 'package:url_launcher/url_launcher.dart';

class HomePage extends StatefulWidget{
  const HomePage({super.key});

  @override
  State<HomePage> createState() => HomePageState();
}

class HomePageState extends State<HomePage> with TickerProviderStateMixin, WidgetsBindingObserver{
  DateTime _shownDay = DateUtils.dateOnly(DateTime.now());

  /// Left in the background over midnight, the page still shows the old day or week.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state != AppLifecycleState.resumed || !mounted) return;
    final today = DateUtils.dateOnly(DateTime.now());
    if(today == _shownDay) return;
    setupCalendarGreetText();
    setState(() => weeksSinceStart = calcPassedWeeks());
    // Offline the old rows stay, and the next resume tries again.
    if(!storage.DataCache.getHasNetwork() && !(storage.DataCache.getHasICSFile() ?? false)) return;
    _shownDay = today;
    currentWeekOffset = 1;
    onCalendarRefresh(false);
  }




  /// Every subject is finished: the grades tab celebrates once.
  bool confettiCanBePlayed = false;

  /// The home page on screen, for the settings page and drawer, which change
  /// things it shows. Registered when it mounts and cleared when it is disposed:
  /// it used to be set in the constructor and never cleared, so after a logout
  /// it pointed at a dead page that popups and settings then reached into.
  /// The account this page was opened for; see DataCache.accountGeneration.
  final int _generation = storage.DataCache.accountGeneration;

  /// The app was logged out or switched account since this page opened: replies
  /// to its requests belong to the previous account and are dropped.
  bool get _accountChanged => _generation != storage.DataCache.accountGeneration;

  static HomePageState? _registered;
  static HomePageState? get _live => (_registered?.mounted ?? false) ? _registered : null;

  late List<api.CalendarEntry> calendarEntries = <api.CalendarEntry>[].toList();
  late List<api.Subject> markbookEntries = <api.Subject>[].toList();
  late List<api.CashinEntry> paymentsEntries = <api.CashinEntry>[].toList();
  late List<api.PeriodEntry> periodEntries = <api.PeriodEntry>[].toList();
  late List<api.MailEntry> mailEntries = <api.MailEntry>[].toList();

  /// The timetable's days, Monday first.
  final List<List<Widget>> calendarDays = List.generate(7, (_) => <Widget>[]);

  late final List<Widget> markbookList = <Widget>[].toList();

  late final List<Widget> paymentsList = <Widget>[].toList();
  late final List<Widget> periodList = <Widget>[].toList();
  late final List<Widget> mailList = <Widget>[].toList();

  late final LinkedScrollControllerGroup bottomnavScrollCntroller;
  late final ScrollController bottomnavController;

  late final TextEditingController settingsUserWeekOffset;
  late int settingsUserWeekOffsetPrev;
  String prevSettingsUserWeekOffset = '';
  static TextEditingController getUserWeekOffsetTextController(){
    return _live?.settingsUserWeekOffset ?? TextEditingController();
  }
  static Timer? settingsUserWeekOffsetPeriodicLooper = null;

  bool canDoCalendarPaging = false;
  int weeksSinceStart = 1;
  int currentWeekOffset = 1;
  late TabController calendarTabController;
  int currentView = 0;

  /// Cache timestamp per tab, so the offline banner can say how old the figures are.
  final Map<int, DateTime?> _lastUpdated = {};
  StreamSubscription? _connectivitySub;

  static const Map<int, String> _cacheTimeKeys = {
    0: 'CalendarCacheTime',
    1: 'MarkbookCacheTime',
    2: 'PaymentsCacheTime',
    3: 'PeriodsCacheTime',
    4: 'MailCacheTime',
  };

  Future<void> refreshLastUpdated() async{
    for(final entry in _cacheTimeKeys.entries){
      final raw = await storage.getString(entry.value);
      _lastUpdated[entry.key] = raw == null ? null : DateTime.tryParse(raw);
    }
    // CalendarCacheTime is rounded down to midnight so the cache expires daily; the
    // banner needs the real write time or it says "20h ago" for this evening's data.
    final calendarWrittenAt = await storage.getInt('CalendarCacheWrittenAt');
    if(calendarWrittenAt != null && calendarWrittenAt > 0){
      _lastUpdated[0] = DateTime.fromMillisecondsSinceEpoch(calendarWrittenAt);
    }
    if(mounted) setState((){});
  }
  String calendarGreetText = "";

  int totalCredits = 0;
  int totalMoney = 0;
  double totalAvg = 0;
  double totalAvg30 = 0;
  double arithmeticAvg = double.nan;
  /// Credits that carry a grade, which is what the average is weighted over.
  int gradedCredits = 0;

  int currentSemester = -1;
  int countActivePeriods = 0;
  int countFuturePeriods = 0;
  int countExpiredPeriods = 0;

  int unreadMailCount = 0;
  int totalMailCount = 0;
  int allLoadedMailCount = 0;

  double bottomNavSwitchValue = 0.0;
  bool bottomNavCanNavigate = true;
  static const int maxBottomNavWidgets = 5;

  double calendarWeekSwitchValue = 0.0;
  bool calendarWeekCanNavigate = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _registered = this;

    StartupTrace.mark('HomePage initState');
    HiddenClasses.onChanged = _reapplyHiddenClasses;
    FlutterNativeSplash.remove();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: AppColors.isDarktheme() ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: AppColors.getTheme().rootBackground, // navigation bar color
      statusBarColor: AppColors.getTheme().rootBackground, // status bar color
    ));

    Future.microtask(() => NeptunExtrasApi.setServerLanguage(AppStrings.getCurrentLangCode()));

    if(storage.DataCache.getHasICSFile() ?? false){
      ICSCalendar.initialize();
    }

    api.InstitutesRequest.onCorruptedSessionDetected = () {
      if (mounted) {
        _showCorruptedSessionDialog();
      }
    };
    api.InstitutesRequest.onCredentialsRejected = () {
      if (mounted) _showCredentialsRejectedDialog();
    };
    if (storage.DataCache.getCredentialsRejected()) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showCredentialsRejectedDialog());
    }

    api.InstitutesRequest.onTwoFactorNeededForRenewal = () {
      if (mounted) {
        _promptRenewalTwoFactor();
      } else {
        api.InstitutesRequest.renewalPromptGate.closed(succeeded: false);
      }
    };

    if (api.InstitutesRequest.twoFactorPromptPending) {
      api.InstitutesRequest.twoFactorPromptPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (api.InstitutesRequest.renewalPromptGate.tryOpen()) _promptRenewalTwoFactor();
      });
    }

    Future.microtask(() async {
      if (await storage.DataCache.isSessionCorrupted()) {
        if (!mounted) return;
        _showCorruptedSessionDialog();
      }
    });

    // Sampled now, before the updater below writes its own markers, so a fresh
    // install can be told apart from an update.
    final whatsNewHadPrior = WhatsNewService.hadPriorData();

    Future.delayed(const Duration(seconds: 4), () async {
      if (!mounted) return;
      // Az új letöltő meghívása
      await AppUpdater.checkAndInstallUpdate(context);
      // After the updater so the two dialogs never stack, and only once the app
      // has settled. Skipped if an update dialog sent the user elsewhere.
      final hadPrior = await whatsNewHadPrior;
      if (!mounted) return;
      await WhatsNewService.maybeShowAfterUpdate(context, hadPrior: hadPrior);
    });

    Future.delayed(Duration(seconds: 4),()async{
      if (!mounted) return;
      await LanguageManager.suggestLang(context, null, null);
    });
    Future.delayed(Duration(seconds: 1),()async{
      await LanguageManager.refreshAllDownloadedLangs();
    });

    if(AppPlatform.isMobile){
      Future.delayed(Duration.zero, ()async{
        tz.initializeTimeZones();
        final timeZoneInfo = await FlutterTimezone.getLocalTimezone();
        final String timeZone = timeZoneInfo.identifier;
        tz.setLocalLocation(tz.getLocation(timeZone));
      });
    }

    if(AppPlatform.isAndroid && storage.DataCache.getIsInstalledFromGPlay() != 0){
      Future.delayed(const Duration(seconds: 4), ()async{
        final cacheTime = await storage.getInt('UpdateCacheTime') ?? -1;
        if(cacheTime <= 0){ // fresh app version
          storage.saveInt('UpdateCacheTime', DateTime.now().millisecondsSinceEpoch);
          return;
        }

        final results = await Connectivity().checkConnectivity();
        final isOffline = results.isEmpty || results.every((r) => r == ConnectivityResult.none);
        if((DateTime.now().millisecondsSinceEpoch - cacheTime) < const Duration(hours: 24).inMilliseconds || // once a day update check
        isOffline) // only check for updates, if there is internet
        {return;}

        final appupdateInfo = await InAppUpdate.checkForUpdate();
        storage.saveInt('UpdateCacheTime', DateTime.now().millisecondsSinceEpoch); // save last checked update time
        if(appupdateInfo.updateAvailability == UpdateAvailability.updateAvailable){ // has new version
          AppHaptics.attentionImpact();
          // Completing restarts the app, so that is the user's to choose.
          if (await InAppUpdate.startFlexibleUpdate() != AppUpdateResult.success) return;
          if (!mounted) return;
          final hu = AppStrings.getCurrentLangCode() == 'hu';
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            duration: const Duration(days: 1),
            showCloseIcon: true,
            content: Text(hu ? 'A frissítés letöltődött.' : 'The update is downloaded.'),
            action: SnackBarAction(
              label: hu ? 'Újraindítás' : 'Restart',
              onPressed: InAppUpdate.completeFlexibleUpdate,
            ),
          ));
        }
      });
    }

    bottomnavScrollCntroller = LinkedScrollControllerGroup();
    bottomnavController = bottomnavScrollCntroller.addAndGet();

    final userWeekOffserValue = storage.DataCache.getUserWeekOffset()!;
    settingsUserWeekOffset = TextEditingController(text: (userWeekOffserValue == 0 ? '' : userWeekOffserValue.toString()));
    prevSettingsUserWeekOffset = settingsUserWeekOffset.text;
    settingsUserWeekOffsetPrev = storage.DataCache.getUserWeekOffset()!;
    settingsUserWeekOffset.addListener(() {
      if(settingsUserWeekOffset.text != prevSettingsUserWeekOffset){
        changedSettingsUserWeekOffset = true;
        settingsUserWeekOffsetSetup();
      }
    });

    currentMailPageController = ScrollController();
    currentMailPageController.addListener(() {
      //debug.log(currentMailPageController.position.atEdge.toString() + " " + currentMailPageController.position.userScrollDirection.toString());
      if(currentMailPageController.position.atEdge && currentMailPageController.position.userScrollDirection == ScrollDirection.reverse){
        loadOlderMails();
      }
    });

    BackgroundWorker.sync();
    refreshLastUpdated();
    // The banner has to react on its own; nothing else rebuilds when the radio drops.
    _connectivitySub = Connectivity().onConnectivityChanged.listen((_){
      if(mounted) setState((){});
    });
    Future.delayed(Duration.zero, ()async{
      if(((await storage.getInt('NextFirstWeekCacheTime')) ?? 0) < DateTime.now().millisecondsSinceEpoch){
        storage.DataCache.setHasCachedFirstWeekEpoch(0);
        storage.saveInt('NextFirstWeekCacheTime', DateTime.now().add(Duration(days: 1)).millisecondsSinceEpoch);
      }
      if(storage.DataCache.getHasCachedFirstWeekEpoch()!){
        return;
      }
      final firstWeekOfSemester = await api.InstitutesRequest.getFirstStudyweek();
      // A failed fetch (null) used to be cached as 0 for a day, which skewed the study
      // week number until the next refresh. Leave the flag unset so it is retried.
      if (firstWeekOfSemester == null) return;
      storage.DataCache.setHasCachedFirstWeekEpoch(1);
      await storage.DataCache.setFirstWeekEpoch(firstWeekOfSemester);
    }).whenComplete((){
      Future.delayed(const Duration(seconds: 1), (){
        if (!mounted) return;
        setState(() {weeksSinceStart = calcPassedWeeks();});
      });
    });

    // The permission dialog is asked for separately, once the first frame is on
    // screen. Loading used to wait for the user's answer to it, so on a first launch
    // the home screen stayed blank until the app was closed and reopened.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) AppNotifications.requestPermission();
      });
    });

    // A failing notification setup must not take the whole home screen with it.
    AppNotifications.initialize().catchError((Object _) {}).then((_){
      Future.delayed(Duration.zero, () async{
        await fetchCalendar();
        StartupTrace.mark('fetchCalendar');
      }).then((value) async {
        await HiddenClasses.load();
        await ClassEndOverrides.load();
        Future.delayed(Duration.zero,() async{
          if(!storage.DataCache.getHasNetwork()){
            return;
          }
          final reminders = storage.DataCache.getNeedExamNotifications()!;
          if(reminders){
            await _skimForExams();
          }
          // The widget needs one lookup even with reminders off, or a calendar file.
          if((!reminders || (storage.DataCache.getHasICSFile() ?? false)) &&
              await HomeWidgets.needsExamLookup()){
            await api.CalendarRequest.fetchUpcoming();
          }
        });
        setupCalendar(true);
        StartupTrace.finish('timetable visible');
        _maybePromptPlayStoreReview();
      });

      Future.delayed(Duration.zero, () async{
        await _refreshFinancialStatus();
      });

      Future.delayed(Duration.zero, () async{
        await fetchMarkbook();
      }).then((value) {
        setupMarkbook();
      });

      Future.delayed(Duration.zero, () async{
        await fetchPayments();
      }).then((value) {
        setupPayments();
      });

      Future.delayed(Duration.zero, () async{
        await fetchPeriods();
      }).then((value) {
        setupPeriods();
      });

      Future.delayed(Duration.zero, () async{
        await fetchMails();
      }).then((value) {
        setupMails();
      });
    });

    setupCalendarGreetText();
    setupCalendarController(true, true);

    AppColors.clearThemeChangeCallbacks();
    AppColors.subThemeChangeCallback((){
      if(!mounted){
        return;
      }
      // New colours only: the rows are rebuilt from what is loaded. This used to
      // refetch all five tabs from Neptun (and blank them) on every theme pick,
      // Liquid Glass toggle, system dark-mode flip and app-level rebuild.
      // Not while a week is loading: that would show it as loaded (and empty).
      if(!isLoadingCalendar) setupCalendar(false);
      // Render, not setup: setup also clears the ghost grades the user set.
      setState(_renderMarkbook);
      setupPayments();
      setupPeriods();
      setupMails();
    });
  }

  bool _showingCorruptedDialog = false;
  bool _showingRejectedDialog = false;
  /// "Later" holds until the next start, instead of reopening on every request.
  bool _rejectedDialogSnoozed = false;

  /// Neptun refused the saved password. Cached data stays readable; nothing logs
  /// in again by itself, because repeated refused logins suspend the account.
  /// Signing in here only replaces the password: no data is deleted.
  Future<void> _showCredentialsRejectedDialog() async {
    if (_showingRejectedDialog || _rejectedDialogSnoozed || !mounted) return;
    _showingRejectedDialog = true;
    final result = await showDialog<int>(context: context, builder: (_) => const PasswordRetryDialog());
    _showingRejectedDialog = false;
    if (!mounted) return;
    // "Later", BACK or a tap outside all hold until the next start; otherwise
    // the dialog reopened on every request burst.
    if (result == null) {
      _rejectedDialogSnoozed = true;
      return;
    }
    if (result == 2 && api.InstitutesRequest.renewalPromptGate.tryOpen()) {
      _promptRenewalTwoFactor();
    } else if (result == 1) {
      onCalendarRefresh(false);
      onMarkbookRefresh();
    }
  }

  /// Prompts a Play Store user to rate the app at most ONCE ever, only after 14 days
  /// of usage, and only when they are not in a class or within 30 minutes of one.
  void _maybePromptPlayStoreReview() {
    if (!AppPlatform.isAndroid) return;
    const String dist = String.fromEnvironment('NHNK_DISTRIBUTION', defaultValue: 'github');
    if (dist != 'playstore' && storage.DataCache.getIsInstalledFromGPlay() != 1) {
      return;
    }
    if (storage.DataCache.getIsDemoAccount() ?? false) return;
    if (storage.DataCache.getHasShownRatePrompt()) return;

    final firstUsed = storage.DataCache.getFirstUsedEpoch();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (firstUsed <= 0 || now - firstUsed < const Duration(days: 14).inMilliseconds) {
      return;
    }

    // Never bother a student during a class/exam or within 30 minutes before it starts.
    const int bufferMs = 30 * 60 * 1000;
    for (final entry in calendarEntries) {
      if (HiddenClasses.isHidden(entry)) continue;
      if (now >= entry.startEpoch - bufferMs && now <= entry.endEpoch) {
        return;
      }
    }

    Future.delayed(const Duration(seconds: 6), () async {
      if (!mounted || _showingCorruptedDialog || storage.DataCache.getHasShownRatePrompt()) {
        return;
      }
      // Mark shown immediately so even dismissing the dialog never prompts again.
      await storage.DataCache.setHasShownRatePrompt(true);
      if (!mounted) return;
      if (!await showRateAppPopup(context)) return;
      final uri = Uri.parse(
        'https://play.google.com/store/apps/details?id=hu.bali0531.nhnk.app',
      );
      try {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {}
    });
  }

  /// The session expired and the silent re-login stopped at the 2FA step (no stored TOTP
  /// secret). Ask for a code here, otherwise every request keeps failing.
  Future<void> _promptRenewalTwoFactor() async {
    final gate = api.InstitutesRequest.renewalPromptGate;
    if (isAppPopupOpen) {
      // Another popup is up; try again after the snooze rather than stacking them.
      gate.closed(succeeded: false, snooze: const Duration(seconds: 20));
      return;
    }
    final succeeded = await showTwoFactorPopup(
      context,
      onSubmit: (answer) async {
        final username = storage.DataCache.getUsername();
        final password = await storage.DataCache.getPassword();
        if (username == null || password == null) return false;
        final ok = await api.InstitutesRequest.submitTwoFactorCode(username, password, answer.code);
        if (ok) {
          if (answer.secretToSave != null) {
            await storage.DataCache.setTotpSecret(answer.secretToSave);
          }
          return true;
        }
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
    gate.closed(succeeded: succeeded);
    if (succeeded && mounted) onCalendarRefresh(false);
  }

  void _showCorruptedSessionDialog() {
    if (_showingCorruptedDialog || !mounted) return;
    _showingCorruptedDialog = true;
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final theme = AppColors.getTheme();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.rootBackground,
        title: Text(
          hu ? 'Adatok helyreállítása szükséges' : 'Session recovery required',
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 18),
        ),
        content: Text(
          hu
              ? 'A biztonsági frissítés vagy újratelepítés után a korábbi titkosított belépési adatok nem olvashatók, ezért az alkalmazás nem tudja betölteni az adatokat.\n\nEgy érintéssel törölheted a beragadt gyorsítótárat, és tisztán bejelentkezhetsz újra.'
              : 'After a security update or reinstall, your previous encrypted credentials could not be decoded.\n\nTap below to wipe stuck app data and sign in cleanly.',
          style: TextStyle(color: theme.textColor.withValues(alpha: 0.8), fontSize: 14, height: 1.45),
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: theme.errorRed),
            onPressed: () {
              Navigator.of(ctx).pop();
              userUnavailableAccountLogout();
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

  void userUnavailableAccountLogout(){
    Future.delayed(Duration.zero, ()async{
      // Other saved accounts are not affected by this one becoming unavailable.
      if (AccountStore.isSupported && (await AccountStore.others()).isNotEmpty) {
        await AccountStore.logoutActiveKeepOthers();
        return;
      }
      await AccountStore.logoutEverything();
    }).whenComplete((){
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const root_page.Splitter()),
        (route) => false,
      );
    });
  }

  bool changedSettingsUserWeekOffset = false;

  void settingsUserWeekOffsetSetup(){
    if(settingsUserWeekOffset.text == '-'){
      return;
    }
    var newVal = int.tryParse(settingsUserWeekOffset.text);
    var correctedVal = 0;
    if(newVal == null || newVal == 0){
      settingsUserWeekOffset.text = '';
      prevSettingsUserWeekOffset = settingsUserWeekOffset.text;
      Future.delayed(Duration.zero, ()async{
        await storage.DataCache.setUserWeekOffset(correctedVal);
      });
      return;
    }
    correctedVal = clampDouble(newVal.toDouble(), -51, 51).toInt();
    settingsUserWeekOffset.text = correctedVal.toString();
    settingsUserWeekOffset.text = correctedVal.toString();
    prevSettingsUserWeekOffset = settingsUserWeekOffset.text;
    Future.delayed(Duration.zero, ()async{
      await storage.DataCache.setUserWeekOffset(correctedVal);
    });
  }

  static void settingsUserWeekOffsetAdd(int val){
    final page = _live;
    if(page == null) return;
    page.changedSettingsUserWeekOffset = true;
    final oldVal = storage.DataCache.getUserWeekOffset()!;
    var correctedVal = oldVal + val;
    correctedVal = clampDouble(correctedVal.toDouble(), -51, 51).toInt();
    page.settingsUserWeekOffset.text = correctedVal.toString();
    page.prevSettingsUserWeekOffset = page.settingsUserWeekOffset.text;
    Future.delayed(Duration.zero, ()async{
      await storage.DataCache.setUserWeekOffset(correctedVal);
    });
  }

  static void settingsUserWeekOffsetChangeDetect(){
    _live?._settingsUserWeekOffsetChangeDetect();
  }
  void _settingsUserWeekOffsetChangeDetect(){
    final currentOffset = storage.DataCache.getUserWeekOffset()!;
    if(settingsUserWeekOffsetPrev != currentOffset){
      settingsUserWeekOffsetPrev = currentOffset;
      // With nothing to refetch from, dropping the cached week would leave the
      // timetable empty on the next offline start.
      if(!_canLoadWeeks){
        setState(() => weeksSinceStart = calcPassedWeeks());
        return;
      }
      Future.delayed(Duration.zero,() async{
        await storage.DataCache.setHasCachedCalendar(0);
        // Only class reminders depend on the week numbering, and the refresh below
        // schedules them again. Cancelling everything silently dropped exam,
        // payment, period and manual exam reminders until their tabs refetched.
        await AppNotifications.cancelScheduledNotifsId(1);
      }).whenComplete(()async{
        await onCalendarRefresh(false);
      });
    }
  }

  void setupCalendarGreetText(){
    setState(() => calendarGreetText = greetingFor(DateTime.now().hour, AppStrings.getLanguagePack()));
  }

  void clearCalendar(){
    setState(() {
      weeksSinceStart = calcPassedWeeks();
      calendarEntries.clear();
      for(final day in calendarDays){ day.clear(); }
    });
  }

  void clearMarkbook(){
    setState(() {
      markbookEntries.clear();
      markbookList.clear();
    });
  }

  void clearPayments(){
    setState(() {
      paymentsEntries.clear();
      paymentsList.clear();
      _scholarshipItems = <TimelineItem>[];
      _toPayItems = <TimelineItem>[];
    });
  }
  void clearPeriods(){
    setState(() {
      periodEntries.clear();
      periodList.clear();
      currentSemester = -1;
      countActivePeriods = 0;
      countExpiredPeriods = 0;
      countFuturePeriods = 0;
    });
  }

  void clearMails(){
    setState(() {
      mailEntries.clear();
      mailList.clear();
      currentMailPage = 1;
      currentMailLoadingDebounce = false;
      unreadMailCount = 0;
      totalMailCount = 0;
      allLoadedMailCount = 0;
    });
  }

  void setupCalendar(bool thisweekCalendar){
    // Called when loads finish, which can be after the page was left.
    if (!mounted) return;
    setState(() {
      _setupCalendar(thisweekCalendar);
      canDoCalendarPaging = true;
      setupCalendarController(false, false);
    });
  }
  void setupMarkbook(){
    if (!mounted) return;
    setState(() {
      _setupMarkbook();
    });
  }

  void setupPayments(){
    if (!mounted) return;
    setState(() {
      _setupPayments();
    });
    _ensureValidView();
  }

  void setupPeriods(){
    if (!mounted) return;
    setState(() {
      _setupPeriods();
    });
  }

  void setupMails({bool clear = false}){
    if (!mounted) return;
    setState(() {
      _setupMails(clearLoader: clear);
    });
  }

  static void setupExamNotifications(){
    Future.delayed(Duration.zero, ()async{
      final page = _live;
      // Fetches: the list is empty if reminders were off at startup.
      if (page != null) await page._skimForExams();
    });
  }

  static void cancelExamNotifications(){
    Future.delayed(Duration.zero, ()async{
      await _live?._cancelExamNotifications();
    });
  }

  final _examNotificationList = <api.CalendarEntry>[];
  
  Future<void> _skimForExams()async{
    // A calendar-file user has no Neptun login to ask; fetchCalendarToList would
    // throw on the missing password at every start.
    if(storage.DataCache.getHasICSFile() ?? false) return;
    var failed = false;
    // Weeks ahead: an exam after the winter break has to be known before it.
    // Fresh, not the few hours old list: exams get booked and dropped on the web.
    final upcoming =
        await api.CalendarRequest.fetchUpcoming(force: true, onIncomplete: () => failed = true);
    // Rescheduling starts by cancelling; with a week missing that would drop
    // reminders which are already set.
    // Switched off while the weeks were loading.
    if(!(storage.DataCache.getNeedExamNotifications() ?? false)) return;
    // With a week missing, keep to what an earlier load found (it may have been
    // cancelled by switching the reminders off and on again).
    if(!failed){
      _examNotificationList
        ..clear()
        ..addAll(upcoming.where((e) => e.isExam));
    }
    else if(_examNotificationList.isEmpty){
      return;
    }
    await _setupExamNotifications(_examNotificationList);
  }
  
  Future<void> _setupExamNotifications(List<api.CalendarEntry> items)async{
    await _cancelExamNotifications();
    if(_examNotificationList.isEmpty){
      return;
    }
    final now = DateTime.now();
    for(var item in items){ // add notifiers for exams
      if(!item.isExam || now.millisecondsSinceEpoch > item.startEpoch){
        continue;
      }
      await _setupNotificationsForSkimmedExams(item, now);
    }
  }

  Future<void> _setupNotificationsForSkimmedExams(api.CalendarEntry item, DateTime now)async{
    final start = DateTime.fromMillisecondsSinceEpoch(item.startEpoch);
    final examDay = DateTime(start.year, start.month, start.day);
    // Calendar days, not elapsed 24h blocks, so an exam later today still counts as today.
    final daysTillExam = DateTime.utc(examDay.year, examDay.month, examDay.day)
        .difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final title = hu ? 'Vizsga emlékeztető!' : 'Exam reminder';
    for(final daysBefore in const [7, 3, 1, 0]){
      if(daysBefore > daysTillExam) continue;
      final when = DateTime(examDay.year, examDay.month, examDay.day - daysBefore, daysBefore == 0 ? 6 : 9, 0);
      if(!when.isAfter(now)) continue;
      final body = switch (daysBefore) {
        0 => hu ? '"${item.title}" tárgyból vizsgád lesz MA!' : 'Exam for "${item.title}" is TODAY!',
        1 => hu ? '"${item.title}" tárgyból vizsgád lesz HOLNAP!' : 'Exam for "${item.title}" is TOMORROW!',
        _ => hu ? '"${item.title}" tárgyból vizsgád lesz $daysBefore nap múlva!' : 'Exam for "${item.title}" in $daysBefore days!',
      };
      await AppNotifications.scheduleNotification(title, body, when, 0);
    }
  }

  Future<void> _cancelExamNotifications()async{
    await AppNotifications.cancelScheduledNotifsId(0);
  }

  static void setupClassesNotifications(){
    Future.delayed(Duration.zero, ()async{
      final page = _live;
      // The whole saved fortnight: today's classes alone would cancel the rest.
      if (page != null) await page._setupClassesNotifications(await TimetableSync.savedEntries());
    });
  }

  static void cancelClassesNotifications(){
    Future.delayed(Duration.zero, ()async{
      await _live?._cancelClassesNotifications();
    });
  }

  final List<api.CalendarEntry> _classesNotificationList = <api.CalendarEntry>[].toList();

  Future<void> _setupClassesNotifications(List<api.CalendarEntry> items)async{
    await TimetableSync.scheduleClasses(items);
  }
  
  Future<void> _cancelClassesNotifications()async{
    await AppNotifications.cancelScheduledNotifsId(1);
  }

  static void setupPaymentsNotifications(){
    Future.delayed(Duration.zero, ()async{
      final page = _live;
      if (page != null) await page._setupPaymentsNotification(page._paymentsNotificationList);
    });
  }

  static void cancelPaymentsNotifications(){
    Future.delayed(Duration.zero, ()async{
      await _live?._cancelPaymentsNotifications();
    });
  }

  final List<api.CashinEntry> _paymentsNotificationList = <api.CashinEntry>[].toList();

  Future<void> _setupPaymentsNotification(List<api.CashinEntry> items)async{
    // Always cancel first: an item that got paid (or a toggle turned off)
    // simply is not rescheduled below.
    await _cancelPaymentsNotifications();
    if(!(storage.DataCache.getNeedPaymentsNotifications() ?? false)){
      return;
    }
    final now = DateTime.now();
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    // Items without any deadline keep the old daily nag.
    for(final item in items){
      if(item.dueDateMs != 0) continue;
      // Today while still ahead: every start reschedules, so "tomorrow" alone
      // never arrived for someone who opens the app each morning.
      var next = DateTime(now.year, now.month, now.day, 11, 0);
      if(!next.isAfter(now)) next = DateTime(now.year, now.month, now.day + 1, 11, 0);
      final body = hu
          ? '${item.ammount} Ft-al lógsz. Fizesd be! (Nincs határidő)'
          : 'You owe ${item.ammount} Ft. Please pay it! (No deadline)';
      await AppNotifications.scheduleNotification(reminderTitle(hu), body, next, 2);
    }
    for(final plan in planReminders(_timelineItems(now), now)){
      await AppNotifications.scheduleNotification(
          reminderTitle(hu), reminderBody(plan, hu), plan.when, 2);
    }
  }

  List<TimelineItem> _scholarshipItems = <TimelineItem>[];
  List<TimelineItem> _toPayItems = <TimelineItem>[];
  bool paymentsTimelineView = false;

  void setPaymentsTimelineView(bool value){
    setState(() {
      paymentsTimelineView = value;
    });
  }

  /// Everything the timeline shows, merged from data that is already fetched:
  /// the transactions list (fees, and payouts when the scholarship list is empty),
  /// scholarship payments, and items still to be paid.
  List<TimelineItem> _timelineItems(DateTime now){
    final items = <TimelineItem>[..._scholarshipItems, ..._toPayItems];
    for(final e in paymentsEntries){
      if(e.isPayout && _scholarshipItems.isNotEmpty) continue;
      final item = TimelineItem.fromCashin(
        id: 'cashin:${e.ID}',
        ammount: e.ammount,
        dueDateMs: e.dueDateMs,
        comment: e.comment,
        completed: e.completed,
        cancelled: e.isCancelled,
        now: now,
      );
      if(item != null) items.add(item);
    }
    return items;
  }

  Widget buildPaymentsTimeline(){
    final now = DateTime.now();
    return PaymentsTimelineView(timeline: buildTimeline(_timelineItems(now), now));
  }

  Future<void> _cancelPaymentsNotifications()async{
    await AppNotifications.cancelScheduledNotifsId(2);
  }
  
  static void setupPeriodsNotifications(){
    Future.delayed(Duration.zero, ()async{
      final page = _live;
      if (page != null) await page._setupPeriodsNotification(page._periodsNotificationList);
    });
  }

  static void cancelPeriodsNotifications(){
    Future.delayed(Duration.zero, ()async{
      await _live?._cancelPeriodsNotifications();
    });
  }

  final List<api.PeriodEntry> _periodsNotificationList = <api.PeriodEntry>[].toList();
  
  Future<void> _setupPeriodsNotification(List<api.PeriodEntry> items)async{
    await _cancelPeriodsNotifications();
    if(!storage.DataCache.getNeedPeriodsNotifications()! || _periodsNotificationList.isEmpty){
      return;
    }

    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final title = hu ? 'Időszak' : 'Period';
    for(var item in items){
      final time = DateTime.fromMillisecondsSinceEpoch(item.startEpoch);
      final name = api.Generic.capitalizePeriodText(item.name);
      await AppNotifications.scheduleNotification(
        title,
        hu ? '"$name" időszak lesz HOLNAP!' : '"$name" period starts TOMORROW!',
        DateTime(time.year, time.month, time.day - 1, 11, 0),
        3,
      );
      await AppNotifications.scheduleNotification(
        title,
        hu ? '"$name" időszak van MA!' : '"$name" period starts TODAY!',
        DateTime(time.year, time.month, time.day, 6, 0),
        3,
      );
    }
  }

  Future<void> _cancelPeriodsNotifications()async{
    await AppNotifications.cancelScheduledNotifsId(3);
  }

  void _reapplyHiddenClasses(){
    if(!mounted) return;
    setState(() {
      for(final day in calendarDays){ day.clear(); }
      _setupCalendar(currentWeekOffset == 1);
      setupCalendarController(false, false);
    });
  }

  void _setupCalendar(bool thisweekCalendar){
    final now = DateTime.now();
    final week = buildWeek(
      calendarEntries,
      now: now,
      isCurrentWeek: currentWeekOffset == 1,
      isHidden: HiddenClasses.isHidden,
      effectiveEndMs: ClassEndOverrides.effectiveEndMs,
    );
    for(var d = 0; d < 7; d++){
      calendarDays[d]
        ..clear()
        ..addAll(week.days[d]);
    }
    if(thisweekCalendar){
      _classesNotificationList
        ..clear()
        ..addAll(week.today);
    }
    if(currentWeekOffset == 1) calendarTabController.index = now.weekday - 1;
  }

  List<Widget> calendarTabs = <Widget>[].toList();
  List<Widget> calendarTabViews = <Widget>[].toList();

  void setupCalendarController(bool replaceController, bool isLoading){
    calendarTabs = <Widget>[].toList();
    calendarTabViews = <Widget>[].toList();
    getCalendarTabViews(context, isLoading);
    if(replaceController) {
      calendarTabController = TabController(length: calendarTabs.length, vsync: this);
    }
    setState(() {
      isLoadingCalendar = isLoading;
    });
  }

  /// Short day names for the day tabs, so all seven fit next to their dates.
  static String _shortDayName(int dayIndex, String fullName){
    const hu = ['H', 'K', 'Sze', 'Cs', 'P', 'Szo', 'V'];
    const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    switch (AppStrings.getCurrentLangCode()) {
      case 'hu': return hu[dayIndex];
      case 'en': return en[dayIndex];
      default: return fullName.length <= 3 ? fullName : fullName.substring(0, 3);
    }
  }

  void _fillOneCalendarElement(BuildContext context, List<Widget> w, int dayIndex, String name, bool isLoading){
    final date = api.CalendarRequest.weekStartFor(currentWeekOffset).add(Duration(days: dayIndex));
    final now = DateTime.now();
    final isToday = date.year == now.year && date.month == now.month && date.day == now.day;
    // A day with nothing on it is dimmed, so the busy days stand out before tapping.
    final isEmptyDay = !isLoading && w.isEmpty;
    calendarTabs.add(Tab(
      height: 52,
      child: Semantics(
        label: '$name, ${date.month}. ${date.day}.'
            '${isToday ? (AppStrings.getCurrentLangCode() == 'hu' ? ', ma' : ', today') : ''}'
            '${isEmptyDay ? (AppStrings.getCurrentLangCode() == 'hu' ? ', nincs óra' : ', no classes') : ''}',
        excludeSemantics: true,
        child: Opacity(
          opacity: isEmptyDay ? .45 : 1,
          // Large system fonts must not push the date out of the fixed-height tab.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _shortDayName(dayIndex, name),
                maxLines: 1,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 1),
              Text(
                '${date.day}',
                maxLines: 1,
                style: TextStyle(
                  fontWeight: isToday ? FontWeight.w800 : FontWeight.w500,
                  fontSize: 12,
                  color: isToday ? AppColors.getTheme().onPrimaryContainer : null,
                ),
              ),
            ],
          ),
          ),
        ),
      ),
    ));
    calendarTabViews.add(Builder(builder: (context) {
      final glassInsets = GlassInsets.of(context);
      return RefreshIndicator(
      onRefresh: ()async{AppHaptics.lightImpact(); onCalendarRefresh(false);},
      edgeOffset: glassInsets.top,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        scrollDirection: Axis.vertical,
        padding: glassInsets,
        child: Container(
          // Each class is its own card now, so the day needs no panel behind them.
          margin: const EdgeInsets.fromLTRB(15, 12, 15, 15),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            mainAxisSize: MainAxisSize.max,
            children: w.isNotEmpty ? w : isLoading ? <Widget>[
              Center(
                child: CircularProgressIndicator(
                  color: AppColors.getTheme().textColor,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                api.Generic.randomLoadingComment(storage.DataCache.getNeedFamilyFriendlyComments()!),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.getTheme().textColor.withValues(alpha: .2),
                  fontWeight: FontWeight.w300,
                  fontSize: 10
                ),
              )
            ] : _weekLoadFailed ? <Widget>[
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  AppStrings.getCurrentLangCode() == 'hu'
                      ? 'Ezt a hetet nem sikerült betölteni. Húzd le a frissítéshez.'
                      : 'This week could not be loaded. Pull down to retry.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.mutedText(0.65)),
                ),
              ),
            ] : <Widget>[const t_table.FreedayElementWidget()],
          ),
        ),
      ),
    );
    }));
  }

  void getCalendarTabViews(BuildContext context, bool isLoading){
    _fillOneCalendarElement(context, calendarDays[0], 0, AppStrings.getLanguagePack().api_dayMon_Universal, isLoading);
    _fillOneCalendarElement(context, calendarDays[1], 1, AppStrings.getLanguagePack().api_dayTue_Universal, isLoading);
    _fillOneCalendarElement(context, calendarDays[2], 2, AppStrings.getLanguagePack().api_dayWed_Universal, isLoading);
    _fillOneCalendarElement(context, calendarDays[3], 3, AppStrings.getLanguagePack().api_dayThu_Universal, isLoading);
    _fillOneCalendarElement(context, calendarDays[4], 4, AppStrings.getLanguagePack().api_dayFri_Universal, isLoading);
    _fillOneCalendarElement(context, calendarDays[5], 5, AppStrings.getLanguagePack().api_daySat_Universal, isLoading);
    _fillOneCalendarElement(context, calendarDays[6], 6, AppStrings.getLanguagePack().api_daySun_Universal, isLoading);
  }

  /// Grades the student is trying out, per subject. Gone when the markbook reloads.
  final Map<api.Subject, int> _ghostGrades = Map.identity();

  void _mbookPopupResult(int result, api.Subject subject){
    // A reload while the popup was open replaced the subjects; the pick is moot.
    if(!mounted || !markbookEntries.any((s) => identical(s, subject))) return;
    setState(() {
      if(result == -1){
        _ghostGrades.remove(subject);
      } else {
        _ghostGrades[subject] = result + 1;
      }
      _renderMarkbook();
    });
  }

  void _setupMarkbook(){
    sortSubjects(markbookEntries);
    _ghostGrades.clear();
    _renderMarkbook();
  }

  /// Rebuilds the list from the entries, so a second call never duplicates rows.
  void _renderMarkbook(){
    final built = buildMarkbookList(markbookEntries, _ghostGrades, _mbookPopupResult, failed: _markbookFailed);
    markbookList
      ..clear()
      ..addAll(built.widgets);
    totalCredits = built.totalCredits;
    confettiCanBePlayed = built.allDone && markbookEntries.isNotEmpty;
    _applyMarkbookAverages(markbookEntries.map((subject) => (
      credit: subject.credit,
      grade: subject.grade,
      completed: subject.completed,
      ghostGrade: _ghostGrades[subject] ?? -1,
    )));
  }

  void _applyMarkbookAverages(Iterable<MarkbookGrade> subjects){
    final averages = calculateMarkbookAverages(subjects);
    arithmeticAvg = averages.arithmetic;
    totalAvg = averages.weighted;
    totalAvg30 = averages.creditIndex;
    gradedCredits = averages.gradedCredits;
  }

  void _setupPayments(){
    final built = buildPaymentsList(paymentsEntries, DateTime.now(), failed: _paymentsFailed);
    paymentsList
      ..clear()
      ..addAll(built.widgets);
    totalMoney = built.spent;
    _paymentsNotificationList
      ..clear()
      ..addAll(built.toRemind);
    Future.delayed(Duration.zero, () => _setupPaymentsNotification(_paymentsNotificationList));
  }

  void _setupPeriods(){
    final built = buildPeriodsList(periodEntries, DateTime.now(), failed: _periodsFailed);
    periodList
      ..clear()
      ..addAll(built.widgets);
    currentSemester = built.currentSemester;
    countActivePeriods = built.activeCount;
    countFuturePeriods = built.upcomingCount;
    countExpiredPeriods = built.overCount;
    _periodsNotificationList
      ..clear()
      // A period starting today already counts as running, and its 06:00
      // reminder may still be ahead. Past moments are skipped when scheduling.
      ..addAll(periodEntries.where((p) => p.endEpoch > DateTime.now().millisecondsSinceEpoch));
    // An empty fetch says nothing about reminders already set.
    if(periodEntries.isNotEmpty){
      Future.delayed(Duration.zero, () => _setupPeriodsNotification(_periodsNotificationList));
    }
  }

  bool get hasOlderMails => allLoadedMailCount < totalMailCount;

  void loadOlderMails(){
        if(!hasOlderMails){
          return;
        }
        if(currentMailLoadingDebounce){
          return;
        }
        currentMailLoadingDebounce = true;
        Future.delayed(Duration.zero, ()async{
          setState((){
            currentMailPage++;
            mailList.add(Column(
              children: [
                CircularProgressIndicator(
                  color: AppColors.getTheme().textColor,
                ),
                const Padding(padding: EdgeInsets.symmetric(vertical: 5)),
                Text(
                 api.Generic.randomLoadingCommentMini(storage.DataCache.getNeedFamilyFriendlyComments()!),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.getTheme().textColor.withValues(alpha: .4),
                    fontSize: 11,
                    fontWeight: FontWeight.w300
                  ),
                ),
                const Padding(padding: EdgeInsets.symmetric(vertical: 8)),
              ],
            ),);
          });
          await fetchMails(force: true);
          setupMails(clear: true);
        }).whenComplete((){
          currentMailLoadingDebounce = false;
        });
  }

  void _setupMails({bool clearLoader = false}){
    allLoadedMailCount = mailEntries.length;
    final q = TextSearch.fold(mailSearchQuery.trim());
    final filter = MailFilter(
      query: q,
      matches: (text) => TextSearch.matches(text, q, queryFolded: true),
      readState: mailReadFilter,
      lastDays: mailDateDays,
      oldestFirst: mailSortOldest,
    );
    mailList
      ..clear()
      ..addAll(buildMailList(mailEntries, filter, DateTime.now(), (item, tile) async{
        await MailAlerts.markCachedMailRead(tile.mailID);
        if(!mounted || tile.isRead || item.isRead) return;
        setState(() {
          item.isRead = true;
          if(unreadMailCount > 0) unreadMailCount--;
          _setupMails();
        });
      }, failed: _mailsFailed));
  }

  Future<void> stepCalendarBack() async{
    // Checked before the offset moves: offline the arrows would drift away from
    // the week on screen.
    if(!canStepCalendarBack || !_canLoadWeeks){
      return;
    }
    currentWeekOffset--;
    AppHaptics.lightImpact();
    await onCalendarRefresh(true);
  }
  Future<void> stepCalendarForward() async{
    if(!canStepCalendarForward || !_canLoadWeeks){
      return;
    }
    currentWeekOffset++;
    AppHaptics.lightImpact();
    await onCalendarRefresh(true);
  }
  Future<void> jumpToCurrentWeek() async{
    if(currentWeekOffset == 1 || !_canLoadWeeks){
      return;
    }
    currentWeekOffset = 1;
    await onCalendarRefresh(false);
  }

  // currentWeekOffset is 1 for the current week, so this allows a year either way.
  static const int minWeekOffset = -51;
  static const int maxWeekOffset = 53;
  /// A calendar file is local, so those users can page without a network.
  bool get _canLoadWeeks => storage.DataCache.getHasNetwork() || (storage.DataCache.getHasICSFile() ?? false);
  bool get canStepCalendarBack => currentWeekOffset > minWeekOffset;
  bool get canStepCalendarForward => currentWeekOffset < maxWeekOffset;

  Future<List<api.CalendarEntry>> fetchCalendarToList(int offset, {void Function()? onFailure}) async{
    //final userOffset = storage.DataCache.getUserWeekOffset()!;
    final password = (await storage.DataCache.getPassword())!;
    final request = await api.CalendarRequest.makeCalendarRequest(api.CalendarRequest.getCalendarOneWeekJSON(storage.DataCache.getUsername()!, password, currentWeekOffset + offset),
        onFailure: onFailure);
    final list = api.CalendarRequest.getCalendarEntriesFromJSON(request);
    //return list2;
    return list;
  }

  /// Set when the shown week could not be loaded, so it does not read as free.
  bool _weekLoadFailed = false;

  Future<void> fetchCalendar({bool force = false}) async{
    _weekLoadFailed = false;
    if(storage.DataCache.getHasICSFile() ?? false){
      final epochStart = api.CalendarRequest.weekStartFor(currentWeekOffset).millisecondsSinceEpoch;
      final epochEnd = api.CalendarRequest.weekEndFor(currentWeekOffset).millisecondsSinceEpoch;

      await ICSCalendar.ready();
      calendarEntries.clear();
      calendarEntries = ICSCalendar.getCalendarInterval(epochStart, epochEnd);
      // A file that could not be read is not a free term.
      if(ICSCalendar.isEmpty) _weekLoadFailed = true;
      if(currentWeekOffset == 1 && !ICSCalendar.isEmpty){
        await TimetableSync.writeCurrentWeek(calendarEntries,
            later: ICSCalendar.getCalendarInterval(
                api.CalendarRequest.weekStartFor(2).millisecondsSinceEpoch,
                api.CalendarRequest.weekEndFor(5).millisecondsSinceEpoch));
        await _setupClassesNotifications(calendarEntries);
      }
      await TeachersDirectory.syncFromEntries(calendarEntries);

      storage.DataCache.setHasCachedFirstWeekEpoch(1);
      return;
    }
    bool hasCachedCalendar = storage.DataCache.getHasCachedCalendar() ?? false;
    final cacheTime = await storage.getString('CalendarCacheTime');

    if(!hasCachedCalendar && !storage.DataCache.getHasNetwork()){
      // Nothing to show is not the same as a free week.
      _weekLoadFailed = true;
      return;
    }
    // if we had a save, and the cached value is not older than a day, we can load that up
    if(!force && currentWeekOffset == 1 && hasCachedCalendar && cacheTime != null && !DateTime.parse(cacheTime).isBefore(api.CalendarRequest.weekStartFor(1)) && (DateTime.now().millisecondsSinceEpoch - DateTime.parse(cacheTime).millisecondsSinceEpoch) < const Duration(hours: 24).inMilliseconds && !storage.DataCache.getIsDemoAccount()!) {
      calendarEntries.clear();
      final len = await storage.getInt('CachedCalendarLength');
      for(int i = 0; i < len!; i++){
        final calEntry = await storage.getString('CachedCalendar_$i');
        calendarEntries.add(api.CalendarEntry('0', '0', 'NULL', 'NULL', false).fillWithExisting(calEntry!));
      }
      storage.DataCache.setHasCachedFirstWeekEpoch(1);
      //auto get details
      api.CalendarRequest.fillMissingDetails(calendarEntries, () {
        TeachersDirectory.syncFromEntries(calendarEntries);
        if (mounted) setState(() {});
      });

      await TeachersDirectory.syncFromEntries(calendarEntries);
      await _setupClassesNotifications(calendarEntries);
      return;
    }
    //otherwise, just fetch again
    //final isWeekend = DateTime.now().weekday == DateTime.saturday || DateTime.now().weekday == DateTime.sunday ? 1 : 0;
    //final userOffset = storage.DataCache.getUserWeekOffset()!;
    final calendarPassword = (await storage.DataCache.getPassword())!;
    // The user can page while this loads: everything below is for the week asked
    // for, not whatever week is on screen when the reply lands. (Checking the live
    // offset filed another week into the widget, reminders and class silence as
    // this week.)
    final week = currentWeekOffset;
    String request;
    // A week the server listed as empty throws too, but is free, not failed.
    var failed = false;
    try{
      request = await api.CalendarRequest.makeCalendarRequest(
        api.CalendarRequest.getCalendarOneWeekJSON(storage.DataCache.getUsername()!, calendarPassword, week),
        requireSuccess: true,
        onFailure: () => failed = true,
      );
    }
    catch(_){
      if(week == 1 && currentWeekOffset == 1){
        // Only rows dated this week: the last saved week may be an older one.
        final from = api.CalendarRequest.weekStartFor(1).millisecondsSinceEpoch;
        final to = api.CalendarRequest.weekEndFor(1).millisecondsSinceEpoch;
        calendarEntries = [
          for(final e in await TimetableSync.savedEntries())
            if(e.startEpoch >= from && e.startEpoch <= to) e,
        ];
        await _setupClassesNotifications(await TimetableSync.savedEntries());
      }
      if(currentWeekOffset == week) _weekLoadFailed = failed && calendarEntries.isEmpty;
      return;
    }
    if(_accountChanged) return;
    final list = api.CalendarRequest.getCalendarEntriesFromJSON(request);
    if(week == 1){
      await TimetableSync.writeCurrentWeek(list);
      await _setupClassesNotifications(list);
    }
    storage.DataCache.setHasCachedCalendar(1);
    // Paged away meanwhile: onCalendarRefresh loads the week now on screen.
    if(currentWeekOffset != week) return;
    calendarEntries = list;

    //automatic room finder lol
    api.CalendarRequest.fillMissingDetails(calendarEntries, () {
      TeachersDirectory.syncFromEntries(calendarEntries);
      if (mounted) setState(() {});
    });
    //autofinder end

    await TeachersDirectory.syncFromEntries(calendarEntries);
  }

  /// Replaces the entries with the cached ones (appending doubled them when a
  /// refresh and the startup load overlapped).
  Future<void> _loadMarkbookFromCache() async{
    final len = await storage.getInt('CachedMarkbookLength') ?? 0;
    final cached = <api.Subject>[];
    for(int i = 0; i < len; i++){
      final entry = await storage.getString('CachedMarkbook_$i');
      if(entry == null) continue;
      cached.add(api.Subject(false, 0, 'NULL', 0, 0, 0).fillWithExisting(entry));
    }
    markbookEntries = cached;
  }

  /// Set when a tab has nothing to show because loading failed, so it does not
  /// claim there are no subjects, fees, periods or messages.
  bool _markbookFailed = false, _paymentsFailed = false, _periodsFailed = false, _mailsFailed = false;

  /// A calendar-file login has no grades, fees or mail to load, so none of
  /// those can fail.
  static bool get _hasNeptunData => !(storage.DataCache.getHasICSFile() ?? false);

  /// An unreadable reply (a maintenance page, say) counts as a failed request.
  static Future<T?> _orNull<T>(Future<T?> request) async{
    try{
      return await request;
    }
    catch(_){
      return null;
    }
  }

  Future<void> fetchMarkbook({bool force = false}) async{
    bool hasCachedMarkbook= storage.DataCache.getHasCachedMarkbook() ?? false;
    final cacheTime = await storage.getString('MarkbookCacheTime');

    if(!hasCachedMarkbook && !storage.DataCache.getHasNetwork()){
      _markbookFailed = _hasNeptunData;
      return;
    }

    // if we had a save, and the cached value is not older than a day, we can load that up
    if(!force && hasCachedMarkbook && cacheTime != null && (DateTime.now().millisecondsSinceEpoch - DateTime.parse(cacheTime).millisecondsSinceEpoch) < const Duration(hours: 24).inMilliseconds && !storage.DataCache.getIsDemoAccount()!) {
      await _loadMarkbookFromCache();
      return;
    }

    //otherwise, just fetch again
    final request = await _orNull(api.MarkbookRequest.getMarkbookSubjects());
    if(_accountChanged) return;
    if(request == null || request.isEmpty){
      // Stale beats empty: a failed request should not wipe what the user could still read.
      markbookEntries = [];
      await _loadMarkbookFromCache();
      _markbookFailed = request == null && markbookEntries.isEmpty;
      return;
    }
    _markbookFailed = false;

    // Read the previous grades before the cache below overwrites them.
    final previousGrades = await GradeAlerts.readCachedGrades();

    markbookEntries = request;
    await GradeAlerts.writeCache(markbookEntries);
    await GradeAlerts.notify(GradeAlerts.findNewGrades(previousGrades, markbookEntries));
  }

  /// Replaces (not appends to) the entries, so overlapping loads cannot double them.
  Future<void> _loadPaymentsFromCache() async{
    final len = await storage.getInt('CachedPaymentsLength') ?? 0;
    final cached = <api.CashinEntry>[];
    for(int i = 0; i < len; i++){
      final entry = await storage.getString('CachedPayments_$i');
      if(entry == null) continue;
      cached.add(api.CashinEntry(0, 0, 'NULL', "", 'NULL').fillWithExisting(entry));
    }
    paymentsEntries = cached;
  }

  Future<void> fetchPayments({bool force = false}) async{
    await _fetchCashins(force: force);
    await _fetchTimelineSources(force: force);
  }

  /// Scholarship payments and items to be paid feed the timeline and the due
  /// reminders. Raw JSON is cached so the view works offline.
  Future<void> _fetchTimelineSources({bool force = false}) async{
    final now = DateTime.now();
    Future<void> load() async{
      _scholarshipItems = parseScholarshipPayments(await storage.getString('CachedScholarshipsJson'));
      _toPayItems = parseItemsToBePayed(await storage.getString('CachedItemsToPayJson'), now: now);
    }
    if(storage.DataCache.getIsDemoAccount() ?? false){
      return;
    }
    final cacheTime = await storage.getString('TimelineSourcesCacheTime');
    final fresh = cacheTime != null &&
        now.difference(DateTime.tryParse(cacheTime) ?? DateTime(2000)) < const Duration(hours: 6);
    if((!force && fresh) || !storage.DataCache.getHasNetwork()){
      await load();
      return;
    }
    final scholarships = await api.NeptunModernClient.getData('Scholarship/GetScholarshipPayments?sortAndPage.firstRow=0&sortAndPage.lastRow=50');
    final toPay = await api.NeptunModernClient.getData('FinancialItem/GetItemsToBePayed?sortAndPage.firstRow=0&sortAndPage.lastRow=50');
    if(_accountChanged) return;
    if(scholarships != null){
      await storage.saveString('CachedScholarshipsJson', jsonEncode(scholarships));
    }
    if(toPay != null){
      await storage.saveString('CachedItemsToPayJson', jsonEncode(toPay));
    }
    if(scholarships != null && toPay != null){
      await storage.saveString('TimelineSourcesCacheTime', now.toString());
    }
    await load();
  }

  Future<void> _fetchCashins({bool force = false}) async{
    bool hasCachedPayments = storage.DataCache.getHasCachedPayments() ?? false;

    final cacheTime = await storage.getString('PaymentsCacheTime');

    if(!hasCachedPayments && !storage.DataCache.getHasNetwork()){
      _paymentsFailed = _hasNeptunData;
      return;
    }

    // if we had a save, and the cached value is not older than a day, we can load that up
    if(!force && hasCachedPayments && cacheTime != null && (DateTime.now().millisecondsSinceEpoch - DateTime.parse(cacheTime).millisecondsSinceEpoch) < const Duration(hours: 24).inMilliseconds && !storage.DataCache.getIsDemoAccount()!) {
      await _loadPaymentsFromCache();
      return;
    }

    //otherwise, just fetch again
    final request = await _orNull(api.CashinRequest.getAllCashins());
    if(_accountChanged) return;
    if(request == null || request.isEmpty){
      await _loadPaymentsFromCache();
      _paymentsFailed = request == null && paymentsEntries.isEmpty;
      return;
    }
    _paymentsFailed = false;
    paymentsEntries = request;

    await storage.saveInt('CachedPaymentsLength', paymentsEntries.length);
    //cache calendar
    for (int i = 0; i < paymentsEntries.length; i++) {
      await storage.saveString('CachedPayments_$i', paymentsEntries[i].toString());
    }
    await storage.saveString('PaymentsCacheTime', DateTime.now().toString());

    await storage.DataCache.setHasCachedPayments(1);
  }

  Future<void> _loadPeriodsFromCache() async{
    final len = await storage.getInt('CachedPeriodsLength') ?? 0;
    final cached = <api.PeriodEntry>[];
    for(int i = 0; i < len; i++){
      final entry = await storage.getString('CachedPeriods_$i');
      if(entry == null) continue;
      cached.add(api.PeriodEntry("ERROR", 0, 0, 0).fillWithExisting(entry));
    }
    periodEntries = cached;
  }

  Future<void> fetchPeriods({bool force = false}) async{
    bool hasCachedPeriods = storage.DataCache.getHasCachedPeriods() ?? false;

    final cacheTime = await storage.getString('PeriodsCacheTime');

    // The calendar-file period is built from the file, without a network.
    if(!hasCachedPeriods && !storage.DataCache.getHasNetwork() && _hasNeptunData){
      _periodsFailed = true;
      return;
    }

    // if we had a save, and the cached value is not older than a day, we can load that up
    if(!force && hasCachedPeriods && cacheTime != null && (DateTime.now().millisecondsSinceEpoch - DateTime.parse(cacheTime).millisecondsSinceEpoch) < const Duration(hours: 24).inMilliseconds && !storage.DataCache.getIsDemoAccount()!) {
      await _loadPeriodsFromCache();
      return;
    }

    //otherwise, just fetch again
    final request = await _orNull(api.PeriodsRequest.getPeriods());
    if(_accountChanged) return;
    if(request == null || request.isEmpty){
      await _loadPeriodsFromCache();
      _periodsFailed = request == null && periodEntries.isEmpty;
      return;
    }
    _periodsFailed = false;
    periodEntries = request;

    await storage.saveInt('CachedPeriodsLength', periodEntries.length);
    //cache calendar
    for (int i = 0; i < periodEntries.length; i++) {
      await storage.saveString('CachedPeriods_$i', periodEntries[i].toString());
    }
    await storage.saveString('PeriodsCacheTime', DateTime.now().toString());

    await storage.DataCache.setHasCachedPeriods(1);
  }

  int currentMailPage = 1;
  String mailSearchQuery = '';
  int mailReadFilter = 0; // 0 = all, 1 = unread, 2 = read
  int mailDateDays = 0; // 0 = any, 7, 30, 90
  bool mailSortOldest = false;
  bool currentMailLoadingDebounce = false;
  late ScrollController currentMailPageController;
  Future<void> _loadMailsFromCache() async{
    mailEntries.clear();
    final len = await storage.getInt('CachedMailsLength') ?? 0;
    unreadMailCount = (await storage.getInt('CachedMailsUnread')) ?? 0;
    totalMailCount = (await storage.getInt('CachedMailsTotal')) ?? 0;
    for(int i = 0; i < len; i++){
      final entry = await storage.getString('CachedMails_$i');
      if(entry == null) continue;
      mailEntries.add(api.MailEntry("ERROR", "ERROR", "ERROR", 0, false, "").fillWithExisting(entry));
    }
  }

  Future<void> fetchMails({bool force = false, bool ignoreCacheAge = false})async{
    bool hasCachedMails = storage.DataCache.getHasCachedMail() ?? false;

    final cacheTime = await storage.getString('MailCacheTime');

    if(!hasCachedMails && !storage.DataCache.getHasNetwork() && !force){
      _mailsFailed = _hasNeptunData;
      return;
    }

    if(!force && currentMailPage == 1 && !ignoreCacheAge && hasCachedMails && cacheTime != null && (DateTime.now().millisecondsSinceEpoch - DateTime.parse(cacheTime).millisecondsSinceEpoch) < const Duration(hours: 24).inMilliseconds) {
      await _loadMailsFromCache();

      // Reading mail on the Neptun website tells the app nothing, so the cache would
      // otherwise show it unread for a day. One cheap count says whether that
      // happened; only a mismatch is worth refetching the list for.
      if(!storage.DataCache.getHasNetwork()){
        return;
      }
      final serverUnread = await api.MailRequest.getUnreadCountFast();
      if(serverUnread == null || serverUnread == unreadMailCount){
        return;
      }
      mailEntries.clear();
    }

    final request = await _orNull(api.MailRequest.getMails(currentMailPage));
    if(_accountChanged) return;
    if(request == null || request.isEmpty){
      if(currentMailPage == 1){
        await _loadMailsFromCache();
        _mailsFailed = request == null && mailEntries.isEmpty;
      }
      else{
        // The next scroll to the bottom has to ask for this page again, unless
        // the server answered that there is nothing older.
        currentMailPage--;
        if(request != null) totalMailCount = mailEntries.length;
      }
      return;
    }

    _mailsFailed = false;

    // Only the first page is comparable; later pages are older mail that would
    // all look new against a cache holding just page one.
    final previousMailIds = currentMailPage == 1
        ? await MailAlerts.readCachedMailIds()
        : <String>{};

    if (currentMailPage == 1) {
      mailEntries = request;
    } else {
      final existingIds = mailEntries.map((m) => m.ID).toSet();
      for (final m in request) {
        if (existingIds.add(m.ID)) {
          mailEntries.add(m);
        }
      }
    }
    //debug.log(request!.toString());

    if(currentMailPage != 1){
      return;
    }
    
    // The total only exists to bound the infinite scroll, and nothing reports it but
    // the list itself, so it is fetched the expensive way only until we have one.
    final fastUnread = await api.MailRequest.getUnreadCountFast();
    if(_accountChanged) return;
    if(fastUnread != null && totalMailCount > 0){
      unreadMailCount = fastUnread;
    }
    else{
      final nums = await api.MailRequest.getUnreadMessagesAndAllMessages();
      unreadMailCount = nums[0];
      totalMailCount = nums[1];
    }

    await MailAlerts.writeCache(mailEntries, unreadMailCount, totalMailCount);

    if(currentMailPage == 1){
      await MailAlerts.notify(MailAlerts.findNewMails(previousMailIds, mailEntries));
    }
  }

  Timer? _calendarTimer;

  bool isLoadingCalendar = true;
  bool get canShareWeek => !isLoadingCalendar && canDoCalendarPaging && !_weekLoadFailed;

  /// Tabs with a pull-to-refresh in flight; a second pull on the same tab waits it out.
  final Set<int> _refreshing = {};

  /// Runs one tab's refresh at a time. The guard is released even when the
  /// request throws, which used to leave that tab unable to refresh until restart.
  Future<void> _refreshTab(int tab, Future<void> Function() body, {bool requireNetwork = true}) async{
    if((requireNetwork && !storage.DataCache.getHasNetwork()) || !_refreshing.add(tab)) return;
    try{
      await body();
    } catch(e){
      debugPrint('Refresh of tab $tab failed: $e');
    } finally{
      _refreshing.remove(tab);
    }
    if(mounted) refreshLastUpdated();
  }

  Future<void> onCalendarRefresh(bool isPaging) async{
    if(!_canLoadWeeks || _refreshing.contains(0)) return;
    _calendarTimer?.cancel();
    clearCalendar();
    setupCalendarController(false, true);
    // Paging quickly through weeks only loads the week the user stops on.
    _calendarTimer = Timer(Duration(milliseconds: isPaging ? 500 : 0), () => _refreshTab(0, requireNetwork: false, () async{
      if(mounted) setState(() { canDoCalendarPaging = false; isLoadingCalendar = true; });
      final requested = currentWeekOffset;
      try{
        // Cached rows stay valid; a failed refresh should not discard readable data.
        await fetchCalendar(force: true);
      } finally{
        if(mounted){
          setupCalendar(false);
          setState(() => isLoadingCalendar = false);
          // The user paged during the load, which this refresh's guard turned away.
          if(currentWeekOffset != requested){
            Future.delayed(const Duration(milliseconds: 50), () { if(mounted) onCalendarRefresh(false); });
          }
        }
      }
    }));
  }

  Future<void> onMarkbookRefresh() => _refreshTab(1, () async{
    // The rows stay up while the refresh runs: the pull spinner already says it
    // is loading, and an emptied list read as "0 running, 0 upcoming".
    try{
      await fetchMarkbook(force: true);
    } finally{
      setupMarkbook();
    }
  });

  Future<void> onPaymentsRefresh() => _refreshTab(2, () async{
    // The rows stay up while the refresh runs: the pull spinner already says it
    // is loading, and an emptied list read as "0 running, 0 upcoming".
    try{
      await fetchPayments(force: true);
    } finally{
      setupPayments();
    }
  });

  Future<void> onPeriodsRefresh() => _refreshTab(3, () async{
    // The rows stay up while the refresh runs: the pull spinner already says it
    // is loading, and an emptied list read as "0 running, 0 upcoming".
    try{
      await fetchPeriods(force: true);
    } finally{
      if(mounted) setupPeriods();
    }
  });

  Future<void> onMailRefresh() => _refreshTab(4, () async{
    clearMails();
    try{
      await fetchMails(ignoreCacheAge: true);
    } finally{
      if(mounted) setupMails();
    }
  });

  DateTime getClosestMondayTo(DateTime time){
    if(time.weekday == DateTime.monday){
      return time;
    }
    final result = time.add(Duration(days: 8 - time.weekday));
    return result;
  }

  int calcPassedWeeks() {
    final epochsemester = storage.DataCache.getFirstWeekEpoch()!;
    final now = DateTime.now();
    // Week 1 comes from Neptun's study period (see InstitutesRequest.getFirstStudyweek);
    // the 1 September guess is only for when no period could be read.
    final determiner = epochsemester > 0 ? DateTime.fromMillisecondsSinceEpoch(epochsemester) : getClosestMondayTo(DateTime(now.year - (now.millisecondsSinceEpoch > DateTime(now.year, 9, 1).millisecondsSinceEpoch ? 0 : 1), 9, 1));
    // Counted Monday to Monday on real dates. The old count compared month/day pairs
    // moved into years 0 and 1, which put Sundays (and in spring, Saturdays as well)
    // into the next week.
    final shown = api.CalendarRequest.weekStartFor(currentWeekOffset);
    final userOffset = storage.DataCache.getUserWeekOffset()!;
    return StudyWeek.wrap(StudyWeek.weekNumber(determiner, shown) + userOffset);
  }

  // Study weeks cycle 1..52, so paging past the end of the year rolls back to week 1
  // instead of running off the scale.
  static int wrapStudyWeek(int week) => StudyWeek.wrap(week);
  

  @override
  void dispose() {
    // After a training switch the new page has registered before this one goes.
    final wasLive = identical(_registered, this);
    if (wasLive) _registered = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
    if(HiddenClasses.onChanged == _reapplyHiddenClasses) HiddenClasses.onChanged = null;
    if (wasLive) {
      api.InstitutesRequest.onCorruptedSessionDetected = null;
      api.InstitutesRequest.onCredentialsRejected = null;
      api.InstitutesRequest.onTwoFactorNeededForRenewal = null;
    }
    _calendarTimer?.cancel();
    _calendarTimer = null;
    calendarEntries.clear();
    for(final day in calendarDays){ day.clear(); }
    markbookEntries.clear();
    markbookList.clear();
    calendarTabController.dispose();
    paymentsEntries.clear();
    paymentsList.clear();
    periodList.clear();
    periodEntries.clear();
    mailList.clear();
    mailEntries.clear();
    _connectivitySub?.cancel();
    settingsUserWeekOffset.dispose();
    currentMailPageController.dispose();
  }

  static Container getSeparatorLine(BuildContext context){
    return Container(
      width: MediaQuery.of(context).size.width / 1.2,
      height: 1,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.getTheme().textColor.withValues(alpha: 0),
            AppColors.getTheme().textColor.withValues(alpha: 0.2),
            AppColors.getTheme().textColor.withValues(alpha: 0.4),
            AppColors.getTheme().textColor.withValues(alpha: 0.4),
            AppColors.getTheme().textColor.withValues(alpha: 0.2),
            AppColors.getTheme().textColor.withValues(alpha: 0),
          ]
        ),
      ),
    );
  }

  void switchView(int to){
    if(currentView == to){
      return;
    }
    setState(() {
      currentView = to;
    });
  }

  /// Fully state-funded students have no tuition to pay, so the tab only appears for
  /// them when something is actually owed or they ask for it in the settings.
  bool get paymentsTabVisible{
    if(!storage.DataCache.isStateFunded()) return true;
    if(storage.DataCache.getAlwaysShowPayments()) return true;
    // Fees that are only listed as due still get reminders, so need their tab.
    if(_toPayItems.isNotEmpty) return true;
    return paymentsEntries.any((p) => !p.isPayout && !p.completed && !p.isCancelled);
  }

  bool _viewAvailable(int view) => view != 2 || paymentsTabVisible;

  /// For the settings page, which changes what the tab bar should show.
  static void refreshTabs(){
    final page = _live;
    if(page == null) return;
    page.setState(() {});
    page._ensureValidView();
  }

  /// The next tab in [direction], skipping any that are hidden.
  int stepView(int direction){
    var next = currentView;
    for(var i = 0; i < maxBottomNavWidgets; i++){
      next = (next + direction + maxBottomNavWidgets) % maxBottomNavWidgets;
      if(_viewAvailable(next)) return next;
    }
    return currentView;
  }

  void _ensureValidView(){
    if(!mounted || _viewAvailable(currentView)) return;
    setState(() {
      currentView = 0;
    });
  }

  Future<void> _refreshFinancialStatus() async{
    if(storage.DataCache.getIsDemoAccount() ?? false) return;
    if(!storage.DataCache.getHasNetwork()) return;
    final last = await storage.getInt('FinancialStatusTime') ?? 0;
    final fresh = DateTime.now().millisecondsSinceEpoch - last < const Duration(hours: 12).inMilliseconds;
    if(fresh && storage.DataCache.getFinancialStatus().isNotEmpty) return;
    final status = await api.FinancingRequest.fetchFinancialStatus();
    if(status == null || _accountChanged) return;
    await storage.DataCache.setFinancialStatus(status);
    if(!mounted) return;
    setState(() {});
    _ensureValidView();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        drawer: AppDrawer(
            loggedInUsername: storage.DataCache.getUsername()!,
            loggedInURL: storage.DataCache.getInstituteUrl()!.replaceAll(RegExp(r'/hallgato/MobileService\.svc'), '').replaceAll("https://", '')
        ),
      body: SafeArea(
        child: Column(
        children: [
          if (storage.DataCache.getIsDemoAccount() ?? false) const DemoModeBanner(),
          OfflineBanner(lastUpdated: _lastUpdated[currentView]),
          Expanded(
            child: Stack(
        children: [
          Visibility(
              visible: currentView == 0,
              child: CalendarPageWidget(homePage: this, greetText: calendarGreetText, calendarTabs: calendarTabs, calendarTabViews: calendarTabViews)
          ),
          Visibility(
              visible: currentView == 1,
              child: MarkbookPageWidget(homePage: this, totalCredits: totalCredits, totalAvg: totalAvg, totalAvg30: totalAvg30,)
          ),
          Visibility(
              visible: currentView == 2,
              child: PaymentsPageWidget(homePage: this, totalMoney: totalMoney)
          ),
          Visibility(
            visible: currentView == 3,
            child: PeriodsPageWidget(homePage: this, currentSemester: currentSemester),
          ),
          Visibility(
            visible: currentView == 4,
            child: MailsPageWidget(homePage: this),
          ),
        ],
      ),
          ),
        ],
      ),
      )
    );
  }
}
