import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import '../../API/api_coms.dart' as api;
import '../timetable_share_page.dart';
import '../../haptics.dart';
import '../../storage.dart' as storage;
import '../../TimetableElements/timetable_element_widget.dart' as t_table;
import '../../Navigator/bottomnavigator.dart' as bottomnav;
import '../../Navigator/topnavigator.dart' as topnav;
import '../../Widgets/glass_surface.dart';
import '../../Misc/app_drawer.dart';
import '../main_page.dart';

class CalendarPageWidget extends StatelessWidget{
  final HomePageState homePage;
  final String greetText;
  final List<Widget> calendarTabs;
  final List<Widget> calendarTabViews;
  const CalendarPageWidget({super.key, required this.homePage, required this.greetText, required this.calendarTabs, required this.calendarTabViews});

  @override
  Widget build(BuildContext context){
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
              topnav.TopNavigatorWidget(
                homePage: homePage,
                displayString: AppStrings.getLanguagePack().view_header_Calendar,
                smallHintText: greetText,
                loggedInUsername: storage.DataCache.getUsername()!,
                loggedInURL: storage.DataCache.getInstituteUrl()!.replaceAll(RegExp(r'/hallgato/MobileService\.svc'), '').replaceAll("https://", ''),
                trailingAction: storage.DataCache.getShowTimetableShareButton()
                    ? IconButton(
                        tooltip: AppStrings.getCurrentLangCode() == 'hu'
                            ? 'Órarend megosztása'
                            : 'Share timetable',
                        icon: Icon(
                          Icons.share_rounded,
                          color: AppColors.getTheme().onPrimaryContainer,
                          size: 22,
                        ),
                        onPressed: () {
                          AppHaptics.lightImpact();
                          // An unloaded week would be shared as a completely free one.
                          if (!homePage.canShareWeek) {
                            Fluttertoast.showToast(
                                msg: AppStrings.getCurrentLangCode() == 'hu'
                                    ? 'Ez a hét még nincs betöltve.'
                                    : 'This week is not loaded yet.');
                            return;
                          }
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => TimetableSharePage(
                                entries: List.of(homePage.calendarEntries),
                                weekStart: api.CalendarRequest.weekStartFor(homePage.currentWeekOffset),
                              ),
                            ),
                          );
                        },
                      )
                    : null,
              ),
              Container(
                color: LiquidGlass.of(context) ? Colors.transparent : AppColors.getTheme().rootBackground,
                width: MediaQuery.of(context).size.width,
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                child: TabBar(
                  tabs: calendarTabs,
                  // Seven short tabs fit side by side, so no day hides off screen.
                  isScrollable: false,
                  labelPadding: EdgeInsets.zero,
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  automaticIndicatorColorAdjustment: true,
                  controller: homePage.calendarTabController,
                  enableFeedback: true,
                  physics: const BouncingScrollPhysics(
                    decelerationRate: ScrollDecelerationRate.fast,
                  ),
                  indicator: BoxDecoration(
                    color: AppColors.getTheme().textColor.withValues(alpha: .1),
                    borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large))
                  ),
                  onTap: (index){
                    return;
                  },
                ),
              ),
              HomePageState.getSeparatorLine(context),
              Container(
                width: MediaQuery.of(context).size.width,
                child: t_table.WeekoffseterElementWidget(
                  week: homePage.weeksSinceStart,
                  from: homePage.calendarEntries.isEmpty ? null : DateTime.fromMillisecondsSinceEpoch(homePage.calendarEntries[0].startEpoch),
                  to: homePage.calendarEntries.isEmpty ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(homePage.calendarEntries[homePage.calendarEntries.length - 1].endEpoch),
                  onBackPressed: homePage.stepCalendarBack,
                  onForwardPressed: homePage.stepCalendarForward,
                  onHomePressed: homePage.jumpToCurrentWeek,
                  canDoPaging: homePage.canDoCalendarPaging,
                  homePage: homePage,
                  isLoading: homePage.isLoadingCalendar,
                  weekStart: api.CalendarRequest.weekStartFor(homePage.currentWeekOffset),
                  weekEnd: api.CalendarRequest.weekEndFor(homePage.currentWeekOffset),
                ),
              ),
            ],
            // The day views read the glass insets themselves (see _fillOneCalendarElement).
            body: (context, insets) => TabBarView(
              controller: homePage.calendarTabController,
              physics: const AlwaysScrollableScrollPhysics(),
              children: calendarTabViews,
            ),
            footerDivider: HomePageState.getSeparatorLine(context),
            footer: bottomnav.BottomNavigatorWidget(homePage: homePage),
          ),
          ],
        ),
      ),
    );
  }
}
