import 'package:flutter/material.dart';
import 'package:nhnk/Popups/popups.dart';
import '../API/api_coms.dart' as api;
import '../Misc/emojirich_text.dart';
import '../Pages/subject_detail_page.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../storage.dart'; // ÚJ: Betűméret lekéréséhez

typedef Callback = void Function(int, int);

class MarkbookElementWidget extends StatelessWidget{
  final String name;
  final int credit;
  final bool completed;
  final int grade;
  final bool isFailed;
  final Callback onPopupResult;
  final int listIndex;
  final int ghostGrade;
  final api.Subject? subject;

  const MarkbookElementWidget({super.key, required this.name, required this.credit, required this.completed, required this.grade, required this.isFailed, required this.onPopupResult, required this.listIndex, required this.ghostGrade, this.subject});

  /// Only subjects without a real grade can be given one to try out.
  /// A 0-credit subject (a signature-only PE class) cannot move any average.
  bool get _canGhost => grade < 2 && credit > 0;

  Future<void> _openGhostPopup(BuildContext context) async {
    final picked = await showGhostGradePopup(context, current: ghostGrade == -1 ? null : ghostGrade);
    if (picked != null) onPopupResult(picked, listIndex);
  }

  void _openDetails(BuildContext context){
    final s = subject;
    if(s == null){
      if(_canGhost) _openGhostPopup(context);
      return;
    }
    AppHaptics.lightImpact();
    Navigator.push(context, MaterialPageRoute(builder: (_) => SubjectDetailPage(subject: s)));
  }

  Color getGradeColor(){
    if(ghostGrade != -1){
      return AppColors.getTheme().textColor.withValues(alpha: .4);
    }
    switch (grade){
      case 5: return AppColors.getTheme().grade5;
      case 4: return AppColors.getTheme().grade4;
      case 3: return AppColors.getTheme().grade3;
      case 2: return AppColors.getTheme().grade2;
      case 1: return AppColors.getTheme().grade1;
      default: return AppColors.getTheme().textColor;
    }
  }

  /// A screen reader otherwise reads a bare digit with no hint of what it means.
  String get _spokenValue{
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final bits = <String>['$credit ${hu ? "kredit" : "credits"}'];
    if(completed && grade >= 1){
      bits.add(hu ? '$grade-es jegy' : 'grade $grade');
    }
    else if(completed){
      bits.add(hu ? 'teljesítve' : 'completed');
    }
    else{
      bits.add(hu ? 'nincs lezárva' : 'not completed');
    }
    if(isFailed) bits.add(hu ? 'megbukott' : 'failed');
    if(ghostGrade != -1) bits.add(hu ? '$ghostGrade-es szellemjegy' : 'ghost grade $ghostGrade');
    return bits.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    double fontScale = DataCache.getFontScale(); // ÚJ: Betűméret szorzó

    // Határozzuk meg a kártya alapszínét
    Color cardColor = (completed || ghostGrade != -1) ? getGradeColor() :
    (!completed && isFailed || grade == 1) ? AppColors.getTheme().errorRed :
    AppColors.getTheme().textColor;

    return Semantics(
      container: true,
      // Label and value are announced value-first, which buried the subject name
      // behind its credits and status. One label keeps the name in front.
      label: '${name.trim()}, $_spokenValue',
      button: true,
      child: GestureDetector(
        onTap: () => _openDetails(context),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 20),
          width: MediaQuery.of(context).size.width,
          decoration: BoxDecoration(
              color: cardColor.withValues(alpha: 0.05), // Halvány háttér a jegy színe alapján
              borderRadius: BorderRadius.circular(AppRadius.large),
              border: Border.all(
                  color: cardColor.withValues(alpha: 0.3),
                  width: 1
              )
          ),
          child: Row(
            mainAxisSize: MainAxisSize.max,
            children: [
              // Bal oldali rész: Kreditérték
              EmojiRichText(
                text: "$credit",
                defaultStyle: TextStyle(
                  color: AppColors.getTheme().onPrimaryContainer,
                  fontWeight: FontWeight.w900,
                  fontSize: 26.0 * fontScale, // Skálázott
                ),
                emojiStyle: TextStyle(
                    color: AppColors.getTheme().onPrimaryContainer,
                    fontSize: 19.0 * fontScale, // Skálázott
                    fontFamily: "Noto Color Emoji"
                ),
              ),

              // Középső rész: Tantárgy neve
              Expanded(
                flex: 2,
                child: Container(
                  margin: const EdgeInsets.fromLTRB(15, 0, 10, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          text: name,
                          style: TextStyle(
                              fontSize: 14.0 * fontScale, // Skálázott
                              decoration: completed ? TextDecoration.lineThrough : TextDecoration.none,
                              fontWeight: completed ? FontWeight.w400 : FontWeight.w600,
                              color: AppColors.getTheme().textColor,
                              decorationColor: AppColors.getTheme().textColor
                          ),
                        ),
                      ),
                      if((subject?.requirementType ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            subjectRequirementLabel(subject!.requirementType),
                            style: TextStyle(
                              fontSize: 11.5 * fontScale,
                              color: AppColors.getTheme().textColor.withValues(alpha: .5),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // Jobb oldali rész: Érdemjegy vagy bukás ikon, és a szellemjegy gombja
              Semantics(
                button: _canGhost,
                label: !_canGhost
                    ? null
                    : ghostGrade == -1
                        ? (AppStrings.getCurrentLangCode() == 'hu' ? 'Szellemjegy beállítása' : 'Set ghost grade')
                        : (AppStrings.getCurrentLangCode() == 'hu' ? 'Szellemjegy módosítása' : 'Change ghost grade'),
                child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _canGhost ? () => _openGhostPopup(context) : () => _openDetails(context),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if(_canGhost && ghostGrade == -1 && !completed && !isFailed && grade != 1)
                      Tooltip(
                        message: AppStrings.getCurrentLangCode() == 'hu' ? 'Szellemjegy' : 'Ghost grade',
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColors.getTheme().textColor.withValues(alpha: .06),
                          ),
                          child: Icon(
                            Icons.auto_awesome_rounded,
                            size: 20.0 * fontScale,
                            color: AppColors.getTheme().textColor.withValues(alpha: .55),
                          ),
                        ),
                      ),
              Visibility(
                  visible: (!completed && isFailed || grade == 1) && ghostGrade == -1,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Icon(
                        Icons.close_rounded,
                        color: AppColors.getTheme().errorRed,
                        size: 30.0 * fontScale,
                      )
                    ],
                  )
              ),
              Visibility(
                visible: completed || ghostGrade != -1,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.end,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    grade < 2 && ghostGrade == -1 ?
                    Icon(
                      Icons.check_rounded,
                      color: AppColors.getTheme().grade5,
                      size: 30.0 * fontScale,
                    ) : Text(
                      ghostGrade == -1 ? '$grade' : '$ghostGrade',
                      style: TextStyle(
                          color: getGradeColor(),
                          fontSize: 26.0 * fontScale, // Skálázott, kicsit nagyobb lett
                          fontWeight: FontWeight.bold,
                          fontFamily: "Noto Sans"
                      ),
                    ),
                  ],
                ),
              ),
                  ],
                ),
              ),
              ),
            ],
          ),
        )
    ),
    );
  }
}