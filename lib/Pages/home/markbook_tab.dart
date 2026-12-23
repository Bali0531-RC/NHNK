import '../../Misc/whole_words.dart';
import 'dart:async';
import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/Misc/emojirich_text.dart';
import '../../API/api_coms.dart' as api;
import '../../haptics.dart';
import '../../storage.dart' as storage;
import '../../Navigator/bottomnavigator.dart' as bottomnav;
import '../../Navigator/topnavigator.dart' as topnav;
import '../../Widgets/glass_surface.dart';
import '../../Misc/app_drawer.dart';
import '../../Misc/average_calculator.dart';
import '../main_page.dart';

class MarkbookPageWidget extends StatefulWidget{
  final HomePageState homePage;
  final int totalCredits;
  final double totalAvg;
  final double totalAvg30;
  const MarkbookPageWidget({super.key, required this.homePage, required this.totalCredits, required this.totalAvg, required this.totalAvg30});

  @override
  State<MarkbookPageWidget> createState() => _MarkbookPageWidgetState();
}

/// Owns the "every subject finished" confetti, which used to live in the home
/// page's state and was started from inside build.
class _MarkbookPageWidgetState extends State<MarkbookPageWidget> with SingleTickerProviderStateMixin{
  HomePageState get homePage => widget.homePage;
  int get totalCredits => widget.totalCredits;
  double get totalAvg => widget.totalAvg;
  double get totalAvg30 => widget.totalAvg30;

  final List<Widget> _confettiList = [];
  late final AnimationController _confettiController = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );
  late final Animation<double> _confettiAnimation = Tween<double>(begin: -0.2, end: 1.0).animate(
    CurvedAnimation(parent: _confettiController, curve: Curves.linear),
  );
  bool _confettiCanGetFreshAnim = true;
  bool _confettiRefreshRetrigger = true;

  @override
  void dispose() {
    _confettiController.dispose();
    super.dispose();
  }

  Future<void> onRefresh() async{
    AppHaptics.lightImpact();
    _confettiRefreshRetrigger = true;
    homePage.onMarkbookRefresh();
  }

  void _maybePlayConfetti(){
    if(!homePage.confettiCanBePlayed || !_confettiCanGetFreshAnim || !_confettiRefreshRetrigger) return;
    _confettiCanGetFreshAnim = false;
    _confettiRefreshRetrigger = false;
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted) return;
      _confettiController.forward().whenComplete((){
        if(!mounted) return;
        setState(() {
          _confettiCanGetFreshAnim = true;
          _confettiList.clear();
        });
        _confettiController.reset();
      });
    });
  }

  List<Widget> _getConfetti(BuildContext context){
    if(_confettiList.isNotEmpty){
      return _confettiList;
    }
    final confettiAmount = 55 + Random().nextInt(234243) % 30;
    for(int i = 0; i < confettiAmount; i++){
      final randomRed = 0xCC000000 + Random().nextInt(0x33000000);
      final randomGreen = 0x00CC0000 + Random().nextInt(0x0033000);
      final randomBlue = 0x0000CC00 + Random().nextInt(0x00003300);
      final alpha = 0x000000FF;
      final added = randomRed + randomBlue + randomGreen + alpha;
      final confetti = ConfettiHelper(
        confettiColor: Color(added),
        startOffset: Offset(lerpDouble(0, MediaQuery.of(context).size.width, Random().nextDouble() % 0.9999)!, lerpDouble(-MediaQuery.of(context).size.height, -50, Random().nextDouble() % 0.9999)!),
        startRotation: Random().nextDouble() % 360.0,
        rotationMultiplier: -60 + Random().nextInt(60*2),
        startSize: Size((8 + Random().nextInt(12)).toDouble(), (8 + Random().nextInt(12)).toDouble()),
        offsetMultiplier: -200 + Random().nextInt(200*2),
        startRadius: BorderRadius.only(topLeft: Radius.circular(4 + 12 * Random().nextDouble() % 0.999), topRight: Radius.circular(4 + 12 * Random().nextDouble() % 0.999), bottomRight: Radius.circular(4 + 12 * Random().nextDouble() % 0.999), bottomLeft: Radius.circular(4 + 12 * Random().nextDouble() % 0.999))
      );
            _confettiList.add(
        IgnorePointer(
          child: AnimatedBuilder(
            animation: _confettiController,
            builder: (context, _) {
              return Transform.translate(
                offset: Offset(
                    confetti.startOffset.dx + confetti.offsetMultiplier * _confettiAnimation.value,
                    lerpDouble(confetti.startOffset.dy, confetti.startOffset.dy + MediaQuery.of(context).size.height * 2 + (confetti.offsetMultiplier < 0 ? -confetti.offsetMultiplier : confetti.offsetMultiplier) * 6 * _confettiAnimation.value, _confettiAnimation.value)!
                ),
                child: Transform.rotate(
                  angle: confetti.startRotation + confetti.rotationMultiplier * _confettiAnimation.value,
                  child: Container(
                    decoration: BoxDecoration(
                      color: confetti.confettiColor,
                      borderRadius: confetti.startRadius
                    ),
                    width: confetti.startSize.width,
                    height: confetti.startSize.height,
                  ),
                ),
              );
            }
          ),
        )
      );
    }
    return _confettiList;
  }

  @override
  Widget build(BuildContext context){
    _maybePlayConfetti();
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
              topnav.TopNavigatorWidget(homePage: homePage, displayString: AppStrings.getLanguagePack().view_header_Subjects, smallHintText: AppStrings.getStringWithParams(AppStrings.getLanguagePack().topheader_subjects_CreditsInSemester, [totalCredits]), loggedInUsername: storage.DataCache.getUsername()!, loggedInURL: storage.DataCache.getInstituteUrl()!.replaceAll(RegExp(r'/hallgato/MobileService\.svc'), '').replaceAll("https://", '')),
              HomePageState.getSeparatorLine(context),
            ],
            body: (context, insets) => RefreshIndicator(
                    onRefresh: onRefresh,
                    edgeOffset: insets.top,
                    child: SingleChildScrollView(
                      padding: insets,
                        physics: const AlwaysScrollableScrollPhysics(),
                        scrollDirection: Axis.vertical,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          mainAxisSize: MainAxisSize.max,
                          children: [
                            Visibility(
                              visible: homePage.markbookList.isNotEmpty,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(15, 12, 15, 10),
                                child: _AverageTiles(
                                  arithmetic: homePage.arithmeticAvg,
                                  weighted: totalAvg,
                                  scholarship: totalAvg30,
                                ),
                              ),
                            ),
                            Visibility(
                              visible: homePage.markbookList.isNotEmpty,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 15),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    onPressed: (){
                                      AppHaptics.lightImpact();
                                      showAverageCalculator(context, totalAvg, homePage.gradedCredits);
                                    },
                                    icon: Icon(Icons.calculate_outlined, size: 18, color: AppColors.getTheme().secondary),
                                    label: Text(
                                      AppStrings.getCurrentLangCode() == 'hu' ? 'Átlagszámító' : 'Average calculator',
                                      style: TextStyle(color: AppColors.getTheme().secondary, fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: BorderSide(color: AppColors.getTheme().secondary.withValues(alpha: 0.4)),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.medium)),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Container(
                              // The subject cards carry their own outline and side margin.
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                mainAxisSize: MainAxisSize.max,
                                children: homePage.markbookList.isNotEmpty ? homePage.markbookList : <Widget>[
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
                          ],
                        ),
                    )
                  ),
            footerDivider: HomePageState.getSeparatorLine(context),
            footer: bottomnav.BottomNavigatorWidget(homePage: homePage),
          ),
          Stack(
            children: _getConfetti(context),
          )
        ],
      ),
      ),
    );
  }
}

/// The three averages as side-by-side tiles; a missing one shows a dash.
class _AverageTiles extends StatelessWidget {
  final double arithmetic;
  final double weighted;
  final double scholarship;
  const _AverageTiles({required this.arithmetic, required this.weighted, required this.scholarship});

  @override
  Widget build(BuildContext context) {
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    return Row(
      children: [
        Expanded(child: _tile(hu ? 'Számtani' : 'Arithmetic', arithmetic, withReaction: false)),
        const SizedBox(width: 8),
        Expanded(child: _tile(hu ? 'Súlyozott' : 'Weighted', weighted)),
        const SizedBox(width: 8),
        Expanded(child: _tile(hu ? 'Ösztöndíj' : 'Scholarship', scholarship)),
      ],
    );
  }

  Widget _tile(String label, double value, {bool withReaction = true}) {
    final theme = AppColors.getTheme();
    final has = !value.isNaN && value > 0;
    final reaction = has && withReaction ? ' ${api.Generic.reactionForAvg(value)}' : '';
    return Semantics(
      label: '$label: ${has ? value.toStringAsFixed(2) : '-'}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        decoration: BoxDecoration(
          color: theme.textColor.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(AppRadius.large),
          border: Border.all(color: theme.textColor.withValues(alpha: 0.16), width: 1.2),
        ),
        child: Column(
          children: [
            WholeWords(label, alignment: WrapAlignment.center,
                style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12, fontWeight: FontWeight.w500)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: EmojiRichText(
                text: '${has ? value.toStringAsFixed(2) : '–'}$reaction',
                defaultStyle: TextStyle(color: theme.onPrimaryContainer, fontWeight: FontWeight.w800, fontSize: 22),
                emojiStyle: TextStyle(color: theme.onPrimaryContainer, fontSize: 16, fontFamily: "Noto Color Emoji"),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ConfettiHelper{
  final Color confettiColor;
  final Offset startOffset;
  final double startRotation;
  final int rotationMultiplier;
  final Size startSize;
  final int offsetMultiplier;
  final BorderRadius startRadius;

  const ConfettiHelper({required this.startRadius, required this.confettiColor, required this.startOffset, required this.startRotation, required this.rotationMultiplier, required this.startSize, required this.offsetMultiplier});
}
