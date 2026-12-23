import 'dart:async';
import 'package:flutter/material.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import '../../API/api_coms.dart' as api;
import '../../haptics.dart';
import '../../storage.dart' as storage;
import '../../Navigator/bottomnavigator.dart' as bottomnav;
import '../../Navigator/topnavigator.dart' as topnav;
import '../../Widgets/glass_surface.dart';
import '../../Misc/app_drawer.dart';
import '../main_page.dart';

class MailsPageWidget extends StatelessWidget{
  final HomePageState homePage;
  const MailsPageWidget({super.key, required this.homePage});

  Future<void> onRefresh() async{
    AppHaptics.lightImpact();
    homePage.onMailRefresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        drawer: AppDrawer(
            loggedInUsername: storage.DataCache.getUsername()!,
            loggedInURL: storage.DataCache.getInstituteUrl()!.replaceAll(RegExp(r'/hallgato/MobileService\.svc'), '').replaceAll("https://", '')
        ),
        body: SafeArea(
          child: Stack(
          children: [
            GlassPageLayout(
              header: <Widget>[
                topnav.TopNavigatorWidget(homePage: homePage, displayString: AppStrings.getLanguagePack().view_header_Messages, smallHintText: AppStrings.getStringWithParams(AppStrings.getLanguagePack().topheader_messages_UnreadMessages, [homePage.unreadMailCount]), loggedInUsername: storage.DataCache.getUsername()!, loggedInURL: storage.DataCache.getInstituteUrl()!.replaceAll(RegExp(r'/hallgato/MobileService\.svc'), '').replaceAll("https://", '')),
                HomePageState.getSeparatorLine(context),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                  child: TextField(
                    style: TextStyle(color: AppColors.getTheme().textColor, fontSize: 14),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: AppStrings.getCurrentLangCode() == 'hu' ? 'Keresés tárgyra vagy feladóra' : 'Search subject or sender',
                      hintStyle: TextStyle(color: AppColors.mutedText(0.35), fontSize: 13),
                      prefixIcon: Icon(Icons.search_rounded, size: 18, color: AppColors.getTheme().textColor.withValues(alpha: 0.5)),
                      filled: true,
                      fillColor: AppColors.getTheme().textColor.withValues(alpha: 0.05),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.medium), borderSide: BorderSide.none),
                    ),
                    onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                    onChanged: (v){
                      homePage.mailSearchQuery = v;
                      homePage.setupMails(clear: true);
                    },
                  ),
                ),
                SizedBox(
                  height: 38,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    children: [
                      for (final (val, labelHu, labelEn) in const [
                        (0, 'Mind', 'All'),
                        (1, 'Olvasatlan', 'Unread'),
                        (2, 'Olvasott', 'Read'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(AppStrings.getCurrentLangCode() == 'hu' ? labelHu : labelEn,
                                style: const TextStyle(fontSize: 12)),
                            selected: homePage.mailReadFilter == val,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              AppHaptics.lightImpact();
                              homePage.mailReadFilter = val;
                              homePage.setupMails();
                            },
                          ),
                        ),
                      for (final (days, labelHu, labelEn) in const [
                        (0, 'Bármikor', 'Any date'),
                        (7, '7 nap', '7d'),
                        (30, '30 nap', '30d'),
                        (90, '90 nap', '90d'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(AppStrings.getCurrentLangCode() == 'hu' ? labelHu : labelEn,
                                style: const TextStyle(fontSize: 12)),
                            selected: homePage.mailDateDays == days,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              AppHaptics.lightImpact();
                              homePage.mailDateDays = days;
                              homePage.setupMails();
                            },
                          ),
                        ),
                      ChoiceChip(
                        label: Text(
                          homePage.mailSortOldest
                              ? (AppStrings.getCurrentLangCode() == 'hu' ? 'Legrégebbi elöl' : 'Oldest first')
                              : (AppStrings.getCurrentLangCode() == 'hu' ? 'Legújabb elöl' : 'Newest first'),
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: homePage.mailSortOldest,
                        visualDensity: VisualDensity.compact,
                        onSelected: (on) {
                          AppHaptics.lightImpact();
                          homePage.mailSortOldest = on;
                          homePage.setupMails();
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
              ],
              body: (context, insets) => RefreshIndicator(
                        onRefresh: onRefresh,
                        edgeOffset: insets.top,
                        child: SingleChildScrollView(
                          padding: insets,
                          physics: const AlwaysScrollableScrollPhysics(),
                          scrollDirection: Axis.vertical,
                          controller: homePage.currentMailPageController,
                          child: Container(
                            margin: const EdgeInsets.all(15),
                            decoration: BoxDecoration(
                              color: homePage.mailList.isNotEmpty ? AppColors.getTheme().textColor.withValues(alpha: 0.03) : Colors.transparent,
                              borderRadius: BorderRadius.circular(AppRadius.medium),
                            ),
                            child: Column(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                mainAxisSize: MainAxisSize.max,
                                children: <Widget>[
                                  ...(homePage.mailList.isNotEmpty ? homePage.mailList : <Widget>[
                                  Center(
                                    child: SizedBox(
                                      height: MediaQuery.of(context).size.width < MediaQuery.of(context).size.height ? MediaQuery.of(context).size.width * 0.10 : MediaQuery.of(context).size.height * 0.10,
                                      width: MediaQuery.of(context).size.width < MediaQuery.of(context).size.height ? MediaQuery.of(context).size.width * 0.10 : MediaQuery.of(context).size.height * 0.10,
                                      child: CircularProgressIndicator(
                                        color: AppColors.getTheme().textColor,
                                      ),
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
                                ]),
                                  // A search or filter only sees what is loaded, and a short
                                  // result cannot be scrolled to load more.
                                  if (homePage.hasOlderMails &&
                                      (homePage.mailSearchQuery.trim().isNotEmpty ||
                                          homePage.mailReadFilter != 0 ||
                                          homePage.mailDateDays != 0))
                                    TextButton(
                                      onPressed: homePage.loadOlderMails,
                                      child: Text(AppStrings.getCurrentLangCode() == 'hu'
                                          ? 'Régebbi üzenetek betöltése'
                                          : 'Load older messages'),
                                    ),
                                ]
                            ),
                          ),
                        )
                    ),
              footerDivider: HomePageState.getSeparatorLine(context),
              footer: bottomnav.BottomNavigatorWidget(homePage: homePage),
            ),
          ],
        ),
        )
    );
  }
}
