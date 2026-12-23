import 'package:flutter/material.dart';
import '../Pages/main_page.dart';
import '../colors.dart';
import '../haptics.dart';
import '../Widgets/glass_surface.dart';
import '../Misc/emojirich_text.dart';
import '../language.dart';

class TopNavigatorWidget extends StatelessWidget{
  final HomePageState homePage;
  final String displayString;
  final String smallHintText;

  final String loggedInUsername;
  final String loggedInURL;
  final Widget? trailingAction;
  const TopNavigatorWidget({super.key, required this.homePage, required this.displayString, required this.smallHintText, required this.loggedInUsername, required this.loggedInURL, this.trailingAction});

  @override
  Widget build(BuildContext context) {
    return Container(
      // Under Liquid Glass the header sits on a glass surface (GlassPageLayout).
      color: LiquidGlass.of(context) ? Colors.transparent : AppColors.getTheme().rootBackground,
      padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top + 10),
      child: GestureDetector(
        onHorizontalDragStart: (_){
          homePage.bottomNavCanNavigate = true;
          homePage.bottomNavSwitchValue = 0.0;
        },
        onHorizontalDragEnd: (_){
          homePage.bottomNavCanNavigate = false;
          homePage.bottomNavSwitchValue = 0.0;
        },
        onHorizontalDragUpdate: (e){
          if(!homePage.bottomNavCanNavigate){
            return;
          }
          if(homePage.bottomNavSwitchValue < -50){
            homePage.bottomNavCanNavigate = false;
            final val = homePage.stepView(1);
            homePage.switchView(val);
            AppHaptics.lightImpact();
            return;
          }
          else if(homePage.bottomNavSwitchValue > 50){
            homePage.bottomNavCanNavigate = false;
            final val = homePage.stepView(-1);
            homePage.switchView(val);
            AppHaptics.lightImpact();
            return;
          }
          homePage.bottomNavSwitchValue -= e.delta.dx;
        },
        // Sized by the room there is: a side cutout makes it less than the screen.
        child: LayoutBuilder(builder: (context, constraints) => SingleChildScrollView(
          physics: const BouncingScrollPhysics(
              decelerationRate: ScrollDecelerationRate.fast
          ),
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: constraints.maxWidth,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.start,
              mainAxisSize: MainAxisSize.max,
              children: <Widget>[
                Container(
                  margin: const EdgeInsets.fromLTRB(10, 0, 18, 6),
                  child: IconButton(
                    tooltip: AppStrings.getCurrentLangCode() == 'hu' ? 'Menü megnyitása' : 'Open menu',
                    onPressed: (){
                      AppHaptics.lightImpact();
                      // EZ  MEG AZ ÚJ side menu!
                      Scaffold.of(context).openDrawer();
                    },
                    style: ButtonStyle(
                      padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
                    ),
                    icon: Icon(
                      Icons.menu_rounded,
                      color: AppColors.getTheme().onPrimaryContainer,
                      size: 24,
                    ),
                  ),
                ),
                Flexible(
                  fit: FlexFit.tight,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        margin: const EdgeInsets.fromLTRB(10, 0, 10, 1),
                        child: Text(
                            displayString,
                            style: TextStyle(
                              color: AppColors.getTheme().onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                              fontSize: 22.0
                            ),
                        ),
                      ),
                      Container(
                        margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                        child: EmojiRichText(
                          text: smallHintText,
                          defaultStyle: TextStyle(
                            fontSize: 12.0,
                            color: AppColors.getTheme().textColor,
                          ),
                          emojiStyle: TextStyle(
                            fontSize: 13.5,
                            color: AppColors.getTheme().textColor,
                            fontFamily: "Noto Color Emoji"
                          )
                        ),
                      )
                    ],
                  ),
                ),
                if (trailingAction != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: trailingAction!,
                  ),
              ],
            ),
          ),
        )),
      ),
    );
  }
}