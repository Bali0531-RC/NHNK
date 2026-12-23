import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:url_launcher/url_launcher.dart';
import '../API/training_switcher.dart';
import '../Pages/main_page.dart';
import '../colors.dart';
import '../haptics.dart';
import '../Pages/startup_page.dart' as root_page;
import '../Misc/emojirich_text.dart';
import '../Widgets/glass_surface.dart';
import '../language.dart';
import '../storage.dart' show DataCache;
import '../Pages/settings_page.dart';
import '../Pages/about_page.dart';
import '../Pages/authenticator_page.dart';
import '../Pages/documents_page.dart';
import '../Pages/exam_center_page.dart';
import '../Pages/profile_page.dart';
import '../Pages/questionnaires_page.dart';
import '../Pages/requests_page.dart';
import '../Pages/statistics_page.dart';
import '../Pages/subject_graph_page.dart';
import '../Pages/teachers_page.dart';
import '../Pages/upcoming_page.dart';
import '../biometric_lock.dart';
import '../accounts.dart';
import 'account_switcher.dart';
import 'package:nhnk/platform_support.dart';

/// Requests, documents and questionnaires exist only on the modern API; the
/// old one would show them as empty.
bool get _hasModernPages => (DataCache.getIsDemoAccount() ?? false) || DataCache.getIsModernApi();

class AppDrawer extends StatelessWidget {
  final String loggedInUsername;
  final String loggedInURL;

  const AppDrawer({super.key, required this.loggedInUsername, required this.loggedInURL});

  String _t(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final glass = LiquidGlass.of(context);
    // With predictive back Android closes the whole app unless Flutter asks for
    // the gesture, and an open drawer does not do that on its own. This content
    // only exists while the drawer is open.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Scaffold.of(context).closeDrawer();
      },
      child: Drawer(
      backgroundColor: glass ? Colors.transparent : theme.rootBackground,
      elevation: glass ? 0 : null,
      shadowColor: glass ? Colors.transparent : null,
      child: GlassSurface(
        // Plain: a transparent pass-through, the Drawer paints the background.
        color: glass ? theme.rootBackground : Colors.transparent,
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(AppRadius.large)),
        child: SafeArea( // this solves navbar overlap!
        child: _DrawerBody(
          // --- header (welcome) ---
          header: InkWell(
              onTap: () {
                AppHaptics.lightImpact();
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const ProfilePage()),
                );
              },
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                    color: theme.textColor.withValues(alpha: 0.05),
                    border: Border(bottom: BorderSide(color: theme.textColor.withValues(alpha: 0.1), width: 1))
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: theme.currentClassGreen,
                          radius: 30,
                          child: Text(
                            loggedInUsername.isNotEmpty ? loggedInUsername[0].toUpperCase() : '?',
                            style: TextStyle(color: theme.rootBackground, fontSize: 24, fontWeight: FontWeight.bold),
                          ),
                        ),
                        const Spacer(),
                        Icon(Icons.chevron_right_rounded, color: theme.textColor.withValues(alpha: 0.45)),
                      ],
                    ),
                    const SizedBox(height: 15),
                    EmojiRichText(
                      text: AppStrings.getStringWithParams(AppStrings.getLanguagePack().topmenu_Greet, [loggedInUsername]),
                      defaultStyle: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 18),
                      emojiStyle: TextStyle(color: theme.textColor, fontSize: 20, fontFamily: "Noto Color Emoji"),
                    ),
                    const SizedBox(height: 5),
                    // The demo account has no institute to name.
                    if (loggedInURL.isNotEmpty) EmojiRichText(
                      text: AppStrings.getStringWithParams(AppStrings.getLanguagePack().topmenu_LoginPlace, [loggedInURL]),
                      defaultStyle: TextStyle(color: theme.textColor.withValues(alpha: 0.7), fontSize: 13),
                      emojiStyle: TextStyle(color: theme.textColor.withValues(alpha: 0.7), fontSize: 13, fontFamily: "Noto Color Emoji"),
                    ),
                  ],
                ),
              ),
            ),
          // --- menus ---
          menu: [
                  const _TrainingSwitcherTile(),
                  ListTile(
                    leading: Icon(Icons.person_rounded, color: theme.textColor),
                    title: Text(
                      _t('Adatlap', 'Profile'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const ProfilePage()),
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.event_rounded, color: theme.textColor),
                    title: Text(
                      _t('Közelgő', 'Upcoming'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const UpcomingPage()),
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.assignment_rounded, color: theme.textColor),
                    title: Text(
                      _t('Vizsgák', 'Exams'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const ExamCenterPage()),
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.school_rounded, color: theme.textColor),
                    title: Text(
                      _t('Oktatók', 'Teachers'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const TeachersPage()),
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.account_tree_rounded, color: theme.textColor),
                    title: Text(
                      _t('Tárgygráf', 'Subject Graph'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const SubjectGraphPage()),
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.insights_rounded, color: theme.textColor),
                    title: Text(
                      _t('Statisztika', 'Statistics'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const StatisticsPage()),
                      );
                    },
                  ),
                  if (_hasModernPages)
                  ListTile(
                    leading: Icon(Icons.description_rounded, color: theme.textColor),
                    title: Text(
                      _t('Kérvények', 'Requests'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const RequestsPage()),
                      );
                    },
                  ),
                  if (_hasModernPages)
                  ListTile(
                    leading: Icon(Icons.folder_rounded, color: theme.textColor),
                    title: Text(
                      _t('Dokumentumok', 'Documents'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const DocumentsPage()),
                      );
                    },
                  ),
                  if (_hasModernPages)
                  ListTile(
                    leading: Icon(Icons.quiz_rounded, color: theme.textColor),
                    title: Text(
                      _t('Kérdőívek', 'Questionnaires'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const QuestionnairesPage()),
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.key_rounded, color: theme.textColor),
                    title: Text(
                      _t('2FA kódgenerátor', '2FA Authenticator'),
                      style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600),
                    ),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const AuthenticatorPage()),
                      );
                    },
                  ),
                  Divider(color: theme.textColor.withValues(alpha: 0.08)),
                  ListTile(
                    leading: Icon(Icons.settings_rounded, color: theme.textColor),
                    title: Text(AppStrings.getLanguagePack().topmenu_buttons_Settings, style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600)),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context); // closes drawer

                      // open new page >> old popup dart
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const SettingsPage()),
                      ).then((_) {
                        // check if calendar needs to refresh if closing menu
                        HomePageState.settingsUserWeekOffsetChangeDetect();
                      });
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.favorite_rounded, color: Colors.pinkAccent),
                    title: Text(AppStrings.getLanguagePack().topmenu_buttons_SupportDev, style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600)),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      if(AppPlatform.isMobile){
                        launchUrl(Uri.parse('https://nhnk.hu/tamogatas')).whenComplete(() {
                          Fluttertoast.showToast(msg: '❤️', toastLength: Toast.LENGTH_SHORT, gravity: ToastGravity.SNACKBAR, backgroundColor: AppColors.getTheme().rootBackground, textColor: AppColors.getTheme().textColor);
                        });
                      }
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.bug_report_rounded, color: theme.textColor),
                    title: Text(AppStrings.getLanguagePack().topmenu_buttons_Bugreport, style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600)),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      if(AppPlatform.isMobile){
                        launchUrl(Uri.parse('https://github.com/Bali0531-RC/NHNK/issues/new/choose'));
                      }
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.info_outline_rounded, color: theme.textColor),
                    title: Text(AppStrings.getLanguagePack().topmenu_buttons_About, style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600)),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const AboutPage()),
                      );
                    },
                  ),
                ],
          footer: [
            // --- bottom (accounts, logout) ---
            Divider(color: theme.textColor.withValues(alpha: 0.1)),
            if (AccountStore.isSupported)
              ListTile(
                leading: Icon(Icons.switch_account_rounded, color: theme.textColor),
                title: Text(AppStrings.getCurrentLangCode() == 'hu' ? 'Fiókváltás' : 'Switch account',
                    style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600)),
                onTap: () {
                  AppHaptics.lightImpact();
                  final host = Navigator.of(context).context;
                  Navigator.pop(context);
                  showAccountSwitcher(host);
                },
              ),
            ListTile(
              leading: Icon(Icons.logout_rounded, color: AppColors.getTheme().errorRed),
              title: Text(AppStrings.getLanguagePack().topmenu_buttons_Logout, style: TextStyle(color: AppColors.getTheme().errorRed, fontWeight: FontWeight.w700)),
              onTap: () async {
                AppHaptics.lightImpact();
                final nav = Navigator.of(context);
                // With other saved accounts, logout only drops this one; they stay
                // reachable from the sign-in screen.
                if (AccountStore.isSupported && (await AccountStore.others()).isNotEmpty) {
                  await AccountStore.logoutActiveKeepOthers();
                  nav.pushAndRemoveUntil(
                    MaterialPageRoute(builder: (context) => const root_page.Splitter()),
                    (route) => false,
                  );
                  return;
                }
                BiometricLock.resetSession();
                await AccountStore.logoutEverything();
                nav.pushAndRemoveUntil(
                  MaterialPageRoute(builder: (context) => const root_page.Splitter()),
                  (route) => false,
                );
                if(AppPlatform.isMobile){
                  Fluttertoast.showToast(msg: AppStrings.getLanguagePack().topmenu_buttons_LogoutSuccessToast, toastLength: Toast.LENGTH_SHORT, gravity: ToastGravity.SNACKBAR, backgroundColor: AppColors.getTheme().rootBackground, textColor: AppColors.getTheme().textColor);
                }
              },
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
      ),
    ),
    );
  }
}

class _TrainingSwitcherTile extends StatefulWidget {
  const _TrainingSwitcherTile();

  @override
  State<_TrainingSwitcherTile> createState() => _TrainingSwitcherTileState();
}

class _TrainingSwitcherTileState extends State<_TrainingSwitcherTile> {
  List<StudentTraining> _trainings = const [];
  String? _preferredKey;

  bool get _isHu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _isHu ? hu : en;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      TrainingSwitcher.fetchTrainings(),
      TrainingSwitcher.getPreferredTrainingKey(),
    ]);
    if (!mounted) return;
    setState(() {
      _trainings = results[0] as List<StudentTraining>;
      _preferredKey = results[1] as String?;
    });
  }

  void _openSheet(String activeId) {
    final rootNav = Navigator.of(context, rootNavigator: true);
    final theme = AppColors.getTheme();

    showGlassAwareBottomSheet<void>(
      context: context,
      backgroundColor: theme.rootBackground,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      builder: (_) => TrainingSwitcherSheet(
        trainings: _trainings,
        activeId: activeId,
        onSelect: (training) => TrainingSwitcher.switchTo(training),
        onSuccess: () {
          rootNav.pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const HomePage()),
            (route) => false,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_trainings.length <= 1) return const SizedBox.shrink();

    final theme = AppColors.getTheme();
    final active = TrainingSwitcher.resolveActive(
      _trainings,
      preferredKey: _preferredKey,
    );
    if (active == null) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: Icon(Icons.swap_horiz_rounded, color: theme.secondary),
          title: Text(
            active.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            _t('Képzés váltása', 'Switch program'),
            style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 12),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: theme.textColor.withValues(alpha: 0.45),
          ),
          onTap: () {
            AppHaptics.lightImpact();
            _openSheet(active.id);
          },
        ),
        Divider(color: theme.textColor.withValues(alpha: 0.08)),
      ],
    );
  }
}

/// Bottom sheet displaying all student trainings with active selection state
/// and inline switching feedback.
class TrainingSwitcherSheet extends StatefulWidget {
  final List<StudentTraining> trainings;
  final String activeId;
  final Future<bool> Function(StudentTraining training) onSelect;
  final VoidCallback? onSuccess;

  const TrainingSwitcherSheet({
    super.key,
    required this.trainings,
    required this.activeId,
    required this.onSelect,
    this.onSuccess,
  });

  @override
  State<TrainingSwitcherSheet> createState() => _TrainingSwitcherSheetState();
}

class _TrainingSwitcherSheetState extends State<TrainingSwitcherSheet> {
  String? _switchingId;

  bool get _isHu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _isHu ? hu : en;

  Future<void> _handleTap(StudentTraining training) async {
    if (_switchingId != null) return;
    if (training.id == widget.activeId) {
      Navigator.pop(context);
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    AppHaptics.lightImpact();
    setState(() => _switchingId = training.id);

    final ok = await widget.onSelect(training);
    // Even if the sheet was swiped away meanwhile: the server has switched, and
    // the home screen must not go on showing the old training.
    if (ok && widget.onSuccess != null) {
      if (mounted) setState(() => _switchingId = null);
      widget.onSuccess!();
      return;
    }
    if (!mounted) return;

    if (ok) {
      setState(() => _switchingId = null);
      nav.pop();
      return;
    }

    setState(() => _switchingId = null);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          _t(
            'Nem sikerült váltani a képzést. Próbáld újra.',
            'Could not switch program. Please try again.',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _t('Képzés váltása', 'Switch program'),
              style: TextStyle(
                color: theme.textColor,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.trainings.length,
                separatorBuilder: (_, __) =>
                    Divider(height: 1, color: theme.textColor.withValues(alpha: 0.08)),
                itemBuilder: (_, index) {
                  final training = widget.trainings[index];
                  final isActive = training.id == widget.activeId;
                  final isBusy = _switchingId == training.id;
                  final sub = training.subtitle;

                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    title: Text(
                      training.name,
                      style: TextStyle(
                        color: theme.textColor,
                        fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                      ),
                    ),
                    subtitle: sub.isEmpty
                        ? null
                        : Text(
                            sub,
                            style: TextStyle(
                              color: AppColors.mutedText(0.6),
                              fontSize: 12,
                            ),
                          ),
                    trailing: isBusy
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: theme.secondary,
                            ),
                          )
                        : (isActive
                            ? Icon(Icons.check_rounded, color: theme.secondary)
                            : null),
                    onTap: () => _handleTap(training),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Header and account actions stay put around the scrolling menu. On a short
/// screen, or with large text, that would leave a strip of two or three entries,
/// so there everything scrolls together.
class _DrawerBody extends StatelessWidget {
  final Widget header;
  final List<Widget> menu;
  final List<Widget> footer;

  const _DrawerBody({required this.header, required this.menu, required this.footer});

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxHeight < 700 * textScale) {
        return ListView(
          padding: const EdgeInsets.only(bottom: 8),
          children: [header, const SizedBox(height: 8), ...menu, ...footer],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Expanded(
            child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: menu),
          ),
          ...footer,
        ],
      );
    });
  }
}
