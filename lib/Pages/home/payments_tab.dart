import 'dart:async';
import 'package:flutter/material.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import '../../API/api_coms.dart' as api;
import '../top_up_page.dart';
import '../../haptics.dart';
import '../../storage.dart' as storage;
import '../../Navigator/bottomnavigator.dart' as bottomnav;
import '../../Navigator/topnavigator.dart' as topnav;
import '../../Widgets/glass_surface.dart';
import '../../Misc/app_drawer.dart';
import '../main_page.dart';

class PaymentsPageWidget extends StatelessWidget{
  final HomePageState homePage;
  final int totalMoney;
  const PaymentsPageWidget({super.key, required this.homePage, required this.totalMoney});

  Future<void> onRefresh() async{
    AppHaptics.lightImpact();
    homePage.onPaymentsRefresh();
  }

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
              topnav.TopNavigatorWidget(homePage: homePage, displayString: AppStrings.getLanguagePack().view_header_Payments, smallHintText: AppStrings.getStringWithParams(AppStrings.getLanguagePack().topheader_payments_TotalMoneySpent, [totalMoney]), loggedInUsername: storage.DataCache.getUsername()!, loggedInURL: storage.DataCache.getInstituteUrl()!.replaceAll(RegExp(r'/hallgato/MobileService\.svc'), '').replaceAll("https://", '')),
              HomePageState.getSeparatorLine(context),
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 10, 15, 0),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                  onTap: () {
                    AppHaptics.lightImpact();
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TopUpPage()),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: AppColors.getTheme().secondary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppRadius.medium),
                      border: Border.all(
                        color: AppColors.getTheme().secondary.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.account_balance_wallet_rounded,
                          color: AppColors.getTheme().secondary,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            AppStrings.getCurrentLangCode() == 'hu'
                                ? 'Utalási adatok és gyűjtőszámla'
                                : 'Top up & bank transfer details',
                            style: TextStyle(
                              color: AppColors.getTheme().textColor,
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.getTheme().secondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 10, 15, 0),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    // The default selected fill comes from the Material scheme and
                    // matched the theme's text colour, hiding the selected label.
                    style: ButtonStyle(
                      backgroundColor: WidgetStateProperty.resolveWith((states) =>
                          states.contains(WidgetState.selected) ? AppColors.getTheme().secondary : Colors.transparent),
                      foregroundColor: WidgetStateProperty.resolveWith((states) =>
                          states.contains(WidgetState.selected) ? AppColors.getTheme().rootBackground : AppColors.getTheme().textColor),
                      side: WidgetStatePropertyAll(BorderSide(color: AppColors.getTheme().textColor.withValues(alpha: 0.25))),
                    ),
                    segments: [
                      ButtonSegment(value: false, label: Text(AppStrings.getCurrentLangCode() == 'hu' ? 'Lista' : 'List')),
                      ButtonSegment(value: true, label: Text(AppStrings.getCurrentLangCode() == 'hu' ? 'Idővonal' : 'Timeline')),
                    ],
                    selected: {homePage.paymentsTimelineView},
                    onSelectionChanged: (v) {
                      AppHaptics.lightImpact();
                      homePage.setPaymentsTimelineView(v.first);
                    },
                  ),
                ),
              ),
            ],
            body: (context, insets) => RefreshIndicator(
                      onRefresh: onRefresh,
                      edgeOffset: insets.top,
                      child: SingleChildScrollView(
                        padding: insets,
                        physics: const AlwaysScrollableScrollPhysics(),
                        scrollDirection: Axis.vertical,
                        child: Container(
                          margin: const EdgeInsets.all(15),
                          width: MediaQuery.of(context).size.width,
                          decoration: BoxDecoration(
                            color: homePage.paymentsList.isNotEmpty ? AppColors.getTheme().textColor.withValues(alpha: 0.03) : Colors.transparent,
                            borderRadius: BorderRadius.circular(AppRadius.medium),
                          ),
                          child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              mainAxisSize: MainAxisSize.max,
                              children: homePage.paymentsList.isNotEmpty ? (homePage.paymentsTimelineView ? <Widget>[homePage.buildPaymentsTimeline()] : homePage.paymentsList) : <Widget>[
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
