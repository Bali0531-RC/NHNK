import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:url_launcher/url_launcher.dart';
import '../Pages/main_page.dart';
import '../colors.dart';
import '../haptics.dart';
import '../storage.dart' as storage;
import '../Pages/startup_page.dart' as root_page;
import '../Misc/emojirich_text.dart';
import '../language.dart';
import '../notifications.dart';
import '../background_worker.dart';
import '../startup_trace.dart';
import '../Pages/settings_page.dart';
import '../Pages/about_page.dart';
import '../Pages/authenticator_page.dart';
import '../Pages/documents_page.dart';
import '../Pages/profile_page.dart';
import '../Pages/questionnaires_page.dart';
import '../Pages/requests_page.dart';
import '../Pages/statistics_page.dart';
import '../Pages/upcoming_page.dart';
import '../biometric_lock.dart';
import '../class_silence.dart';
import '../native_calendar_sync.dart';
import '../neptun_outage_watch.dart';
import 'package:nhnk/platform_support.dart';

class AppDrawer extends StatelessWidget {
  final String loggedInUsername;
  final String loggedInURL;

  const AppDrawer({super.key, required this.loggedInUsername, required this.loggedInURL});

  String _t(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return Drawer(
      backgroundColor: theme.rootBackground,
      child: SafeArea( // this solves navbar overlap!
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // --- header (welcome) ---
            InkWell(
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
                    EmojiRichText(
                      text: AppStrings.getStringWithParams(AppStrings.getLanguagePack().topmenu_LoginPlace, [loggedInURL]),
                      defaultStyle: TextStyle(color: theme.textColor.withValues(alpha: 0.7), fontSize: 13),
                      emojiStyle: TextStyle(color: theme.textColor.withValues(alpha: 0.7), fontSize: 13, fontFamily: "Noto Color Emoji"),
                    ),
                  ],
                ),
              ),
            ),

            // --- menus ---
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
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
              ),
            ),

            // --- bottom (logout) ---
            Divider(color: theme.textColor.withValues(alpha: 0.1)),
            ListTile(
              leading: Icon(Icons.logout_rounded, color: AppColors.getTheme().errorRed),
              title: Text(AppStrings.getLanguagePack().topmenu_buttons_Logout, style: TextStyle(color: AppColors.getTheme().errorRed, fontWeight: FontWeight.w700)),
              onTap: () async {
                AppHaptics.lightImpact();
                final nav = Navigator.of(context);
                BiometricLock.resetSession();
                await storage.DataCache.fullCleanReset();
                await AppNotifications.cancelScheduledNotifs();
                await BackgroundWorker.cancel();
                await ClassSilence.cancelAll(restoreIfActive: true);
                await NativeCalendarSync.clear();
                await NeptunOutageWatch.stopWatch();
                NetTrace.clear();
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
    );
  }
}