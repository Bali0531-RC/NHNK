import '../Misc/whole_words.dart';
import 'class_text.dart';
import 'dart:async';
import '../storage.dart' as storage;
import 'package:flutter/material.dart';
import 'package:nhnk/language.dart';
import '../API/api_coms.dart' as api;
import '../Misc/cheer.dart';
import '../Misc/emojirich_text.dart';
import '../Popups/popups.dart';
import '../Pages/main_page.dart';
import '../Pages/manual_exam_page.dart';
import '../class_end_overrides.dart';
import '../colors.dart';
import '../haptics.dart';
import '../hidden_classes.dart';

typedef Callback = Future<void> Function();

String _tt(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

/// Course details are stored with Hungarian placeholders that other code matches
/// on, so they are translated only where shown.
String _detail(String? value) => switch (value) {
      null => '',
      'Nincs tanár' || 'Nem támogatott' || 'Nem támogatott (Régi API)' => _tt(value, '—'),
      'Nincs internet' || 'Offline mód' => _tt(value, 'Offline'),
      'Hiba a betöltésnél' => _tt(value, 'Could not load'),
      _ => value,
    };

class TimetableElementWidget extends StatelessWidget {

  late final String title;
  late final String location;
  late final String displayStartTime;
  late final String displayEndTime;
  late final bool isExam;
  final bool isCurrent;

  late final DateTime endDateNormalized;

  late final bool currentOverride;

  late final bool isTask;

  /// The teacher field carries a pile of placeholder values depending on which API
  /// and cache path filled it in, and none of them are worth a line on the card.
  bool get _hasRealTeacher => displayTeachers(entry.teacher).isNotEmpty;

  /// One spoken sentence per card. Without this a screen reader reads the time, the
  /// title, the room and the teacher as four unrelated fragments.
  String get _semanticsLabel{
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final kind = isExam
        ? (hu ? 'Vizsga' : 'Exam')
        : isTask
            ? (hu ? 'Feladat' : 'Task')
            : (hu ? 'Óra' : 'Class');
    final parts = <String>[
      kind,
      title,
      '$displayStartTime - $displayEndTime',
    ];
    if(displayRoom(location).isNotEmpty) parts.add(displayRoom(location));
    if(_hasRealTeacher) parts.add(displayTeachers(entry.teacher));
    if(currentOverride) parts.add(hu ? 'most tart' : 'in progress');
    return parts.join(', ');
  }

  TimetableElementWidget(
      {super.key, required this.entry, required this.position, required this.isCurrent}) {
    isExam = entry.isExam;
    isTask = entry.isTask;
    title = entry.title;
    location = entry.location;

    // start date
    var startDate = DateTime.fromMillisecondsSinceEpoch(entry.startEpoch);
    var startHour = startDate.hour.toString().padLeft(2, '0');
    var startMinute = startDate.minute.toString().padLeft(2, '0');
    displayStartTime = "$startHour:$startMinute";

    // actual end date calc, respecting per-course-type end minute overrides
    final effectiveEnd = ClassEndOverrides.effectiveEndMs(entry);
    var endDate = DateTime.fromMillisecondsSinceEpoch(effectiveEnd);
    var endHour = endDate.hour.toString().padLeft(2, '0');
    var endMinute = endDate.minute.toString().padLeft(2, '0');
    displayEndTime = "$endHour:$endMinute";

    // --- 3. actual enddate
    endDateNormalized = endDate;

    // --- 4. active status ---
    if (endDateNormalized.millisecondsSinceEpoch < DateTime.now().millisecondsSinceEpoch) {
      currentOverride = false;
    } else {
      currentOverride = isCurrent;
    }
  }

  final api.CalendarEntry entry;
  final int position;

  @override
  Widget build(BuildContext context) {
  double fontScale = storage.DataCache.getFontScale();

  return Semantics(
    button: true,
    label: _semanticsLabel,
    child: GestureDetector(
    onLongPress: (isExam || isTask) ? null : () {
      AppHaptics.lightImpact();
      showModalBottomSheet(
        context: context,
        backgroundColor: AppColors.getTheme().rootBackground,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.visibility_off_rounded, color: AppColors.getTheme().textColor),
                title: Text(_tt('"$title" órák elrejtése', 'Hide "$title" classes'),
                    style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
                subtitle: Text(_tt('Visszaállítás: Beállítások → Elrejtett órák', 'Undo in Settings → Hidden classes'),
                    style: TextStyle(color: AppColors.mutedText(0.5), fontSize: 12)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  HiddenClasses.hide([title]);
                },
              ),
              ListTile(
                leading: Icon(Icons.event_note_rounded, color: AppColors.getTheme().secondary),
                title: Text(_tt('ZH / vizsga hozzáadása', 'Add exam / ZH'),
                    style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ManualExamPage(
                        initialSubjectTitle: title,
                        initialClassInstanceId: entry.classInstanceId,
                        initialDate: DateTime.fromMillisecondsSinceEpoch(entry.startEpoch),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      );
    },
    onTap: () {
      if (isExam) {
        showExamInfoPopup(context, entry);
        return;
      }
      if (isTask && entry.taskId != null && entry.taskId!.isNotEmpty) {
        showDialog(
            context: context,
            builder: (context) {
              return AlertDialog(
                backgroundColor: AppColors.getTheme().rootBackground,
                title: Text(title, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.bold)),
                content: FutureBuilder<String?>(
                  future: storage.getString('task_type_${entry.taskId}'),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const SizedBox(height: 100, child: Center(child: CircularProgressIndicator()));
                    }

                    return FutureBuilder<String?>(
                        future: storage.getString('task_res_${entry.taskId}'),
                        builder: (context, resSnapshot) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_tt('Tárgy: ', 'Subject: ') + entry.location, style: TextStyle(color: AppColors.getTheme().textColor, fontSize: 16)),
                              const SizedBox(height: 10),
                              Text(_tt('Típus: ', 'Type: ') + (snapshot.data ?? _tt('Ismeretlen', 'Unknown')), style: TextStyle(color: AppColors.getTheme().textColor, fontSize: 16)),
                              const SizedBox(height: 10),
                              Text(_tt('Eredmény: ', 'Result: ') + (resSnapshot.data ?? _tt('Nincs még kiírva', 'Not published yet')), style: TextStyle(color: AppColors.getTheme().currentClassGreen, fontSize: 16, fontWeight: FontWeight.bold)),
                            ],
                          );
                        }
                    );
                  },
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(_tt("Bezárás", "Close"), style: TextStyle(color: AppColors.getTheme().textColor))
                  )
                ],
              );
            }
        );
        return;
      }
      // HA VAN CLASSINSTANCE ID (Modern API), Akkor a mi új ablakunk jön be!
      if (entry.classInstanceId != null && entry.classInstanceId!.isNotEmpty) {
        showDialog(
          context: context,
          builder: (context) {
            return AlertDialog(
              backgroundColor: AppColors.getTheme().rootBackground,
              title: Text(title, style: TextStyle(color: AppColors.getTheme().textColor, fontWeight: FontWeight.bold)),
              content: FutureBuilder<Map<String, String>>(
                future: api.CalendarRequest.getCourseDetails(entry.classInstanceId!),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      height: 100,
                      child: Center(child: CircularProgressIndicator())
                    );
                  }
                  if (snapshot.hasData) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_tt('Terem: ', 'Room: ') + _detail(snapshot.data!['room']), style: TextStyle(color: AppColors.getTheme().textColor, fontSize: 16)),
                        const SizedBox(height: 10),
                        Text(_tt('Tanár: ', 'Teacher: ') + _detail(snapshot.data!['teacher']), style: TextStyle(color: AppColors.getTheme().textColor, fontSize: 16)),
                      ],
                    );
                  }
                  return Text(_tt("Hiba a betöltésnél.", "Could not load the details."), style: TextStyle(color: AppColors.getTheme().textColor));
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(_tt("Bezárás", "Close"), style: TextStyle(color: AppColors.getTheme().textColor))
                )
              ],
            );
          }
        );
      } else {

        showSubjectInfoPopup(context, entry);
      }
    },
    child: Container(
      // Every entry is its own outlined card; exams, tasks and the class in progress
      // keep their colour on the outline.
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
      decoration: BoxDecoration(
        border: Border.all(
          color: isExam ? AppColors.getTheme().errorRed.withValues(alpha: .6) :
                 isTask ? Colors.amber.shade600.withValues(alpha: .6) :
                 currentOverride ? AppColors.getTheme().currentClassGreen.withValues(alpha: .8) :
                 AppColors.getTheme().textColor.withValues(alpha: .16),
          width: currentOverride ? 1.5 : 1.2
        ),
        borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large + 4)),
        color: isExam ? AppColors.getTheme().errorRed.withValues(alpha: .05) :
               isTask ? Colors.amber.shade600.withValues(alpha: .05) :
               currentOverride ? AppColors.getTheme().currentClassGreen.withValues(alpha: .06) :
               AppColors.getTheme().textColor.withValues(alpha: .03)
      ),
      child: SizedBox(
        width: MediaQuery.of(context).size.width,
        child: Row(
          mainAxisSize: MainAxisSize.max,
          children: [

            Container(
              margin: const EdgeInsets.fromLTRB(0, 0, 20, 0),
              child: (!isExam && !isTask) ? Text(
                "$position.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: currentOverride ? AppColors.getTheme().currentClassGreen : AppColors.getTheme().onPrimaryContainer,
                  fontWeight: FontWeight.w900,

                  fontSize: 26.0 * fontScale,
                ),
                maxLines: 1,
              ) : Icon(
                  Icons.warning_rounded,
                  color: isExam ? AppColors.getTheme().errorRed : Colors.amber.shade600,

                  size: 28.0 * fontScale,
              ),
            ),

            Expanded(
              flex: 3,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                mainAxisSize: MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  WholeWords(
                    title,
                    style: TextStyle(
                      color: AppColors.getTheme().textColor,
                      // Alap 15.0-ról 16.0-ra
                      fontSize: 16.0 * fontScale,
                      fontWeight: FontWeight.w700
                    )
                  ),
                  const SizedBox(height: 2),
                  // No room is shown as no line. It used to say "Loading room..."
                  // forever for classes Neptun simply has no room for.
                  Visibility(
                    visible: displayRoom(entry.location).isNotEmpty,
                    child: Text(
                      displayRoom(entry.location),
                      style: TextStyle(
                          color: isExam ? AppColors.getTheme().errorRed.withValues(alpha: .8) : AppColors.getTheme().textColor.withValues(alpha: 0.8),
                          fontSize: 13.0 * fontScale,
                          fontWeight: FontWeight.w600
                      ),
                    ),
                  ),
                  // Already fetched and cached for the detail popup; there is room for it here.
                  if(_hasRealTeacher)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        displayTeachers(entry.teacher),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: AppColors.getTheme().textColor.withValues(alpha: 0.45),
                            fontSize: 11.5 * fontScale,
                            fontWeight: FontWeight.w500
                        ),
                      ),
                    ),
                ],
              ),
            ),

            Expanded(
              flex: 2,
              child: currentOverride ? _LiveClassCountdown(
                startEpoch: entry.startEpoch,
                endEpoch: endDateNormalized.millisecondsSinceEpoch,
                title: title,
                fontScale: fontScale,
              ) : Column(
                mainAxisAlignment: MainAxisAlignment.end,
                mainAxisSize: MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    displayStartTime,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: isExam ? AppColors.getTheme().errorRed : AppColors.getTheme().onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                      fontSize: (!isExam ? 15.0 : 17.0) * fontScale,
                    ),
                  ),
                  !isExam ?
                  Text(
                    displayEndTime,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: AppColors.getTheme().onPrimary.withValues(alpha: .8),
                      fontWeight: FontWeight.w600,
                      fontSize: 13.0 * fontScale,
                    ),
                  ) : const SizedBox(),
                ],
              ),
            ),
          ],
        ),
      )
    ),
  ),
  );
}
}

class FreedayElementWidget extends StatelessWidget{
  const FreedayElementWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
        child: SizedBox(
        width: MediaQuery.of(context).size.width,
        child: Center(
            child: EmojiRichText(
              text: AppStrings.getLanguagePack().calendarPage_FreeDay,
              defaultStyle: TextStyle(
                color: AppColors.getTheme().onPrimaryContainer,
                fontWeight: FontWeight.w900,
                fontSize: 34.0,
              ),
              emojiStyle: TextStyle(
                  color: AppColors.getTheme().onPrimaryContainer,
                  fontSize: 34.0,
                  fontFamily: "Noto Color Emoji"
              ),
            ),
        ),
      )
    );
  }
}
class WeekoffseterElementWidget extends StatelessWidget{
  final HomePageState homePage;

  WeekoffseterElementWidget({super.key, required this.week, required this.from, required this.to, required this.onBackPressed, required this.onForwardPressed, required this.onHomePressed, required this.canDoPaging, required this.homePage, required this.isLoading, required this.weekStart, required this.weekEnd}){
    final startMonth = from != null ? api.Generic.monthToText(from!.month) : "_";
    final startDay = from != null ? from!.day : "";

    final endMonth = api.Generic.monthToText(to.month);
    final endDay = to.day;

    displayString = AppStrings.getStringWithParams(AppStrings.getLanguagePack().calendarPage_weekNav_StudyWeek, [week]);

    if(isLoading){
      displayString2 = AppStrings.getLanguagePack().calendarPage_weekNav_ClassesThisWeekLoading;
      return;
    }

    // Taken from the week window rather than the events, so a week with no classes still shows its dates.
    if(startMonth == "_"){
      final range = weekStart.month == weekEnd.month
          ? '${api.Generic.monthToText(weekStart.month)} ${weekStart.day}-${weekEnd.day}${_tt('.', '')}'
          : '${api.Generic.monthToText(weekStart.month)} ${weekStart.day}${_tt('.', '')} - ${api.Generic.monthToText(weekEnd.month)} ${weekEnd.day}${_tt('.', '')}';
      displayString2 = _tt('${AppStrings.getLanguagePack().calendarPage_weekNav_ClassesThisWeekEmpty}  \u00b7  ${weekStart.year}. $range',
          '${AppStrings.getLanguagePack().calendarPage_weekNav_ClassesThisWeekEmpty}  \u00b7  $range, ${weekStart.year}');
      return;
    }
    if("$startMonth $startDay" == "$endMonth $endDay"){
      displayString2 = AppStrings.getStringWithParams(AppStrings.getLanguagePack().calendarPage_weekNav_ClassesThisWeekOneDay, [endMonth, endDay, api.Generic.dayToText(to.weekday)]);
    }
    else{
      displayString2 = AppStrings.getStringWithParams(AppStrings.getLanguagePack().calendarPage_weekNav_ClassesThisWeekFull, [startMonth, startDay, endMonth, endDay]);
    }
  }

  final bool canDoPaging;
  final int week;
  final DateTime? from;
  final DateTime to;

  final Callback onBackPressed;
  final Callback onForwardPressed;
  final Callback onHomePressed;
  final DateTime weekStart;
  final DateTime weekEnd;

  /// Offset 1 is the current week, so anywhere else can jump back to it.
  bool get canReturnHome => canDoPaging && homePage.currentWeekOffset != 1;

  late final String displayString;
  late final String displayString2;

  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragStart: (_){
        homePage.calendarWeekCanNavigate = true;
        homePage.calendarWeekSwitchValue = 0.0;
      },
      onHorizontalDragEnd: (_){
        homePage.calendarWeekCanNavigate = false;
        homePage.calendarWeekSwitchValue = 0.0;
      },
      onHorizontalDragUpdate: (e){
        if(!homePage.calendarWeekCanNavigate || !canDoPaging){
          return;
        }
        if(homePage.calendarWeekSwitchValue < -20){
          if(!homePage.canStepCalendarForward){
            homePage.calendarWeekCanNavigate = false;
            homePage.calendarWeekSwitchValue = 0.0;
            return;
          }
          homePage.calendarWeekSwitchValue = -5.0;
          onForwardPressed();
          return;
        }
        else if(homePage.calendarWeekSwitchValue > 20){
          if(!homePage.canStepCalendarBack){
            homePage.calendarWeekCanNavigate = false;
            homePage.calendarWeekSwitchValue = 0.0;
            return;
          }
          homePage.calendarWeekSwitchValue = 5.0;
          onBackPressed();
          return;
        }
        homePage.calendarWeekSwitchValue += e.delta.dx;
      },
      child: Container(
        // Lines up with the class cards below it.
        margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 2),
        color: Colors.black.withValues(alpha: 0.01),
        child: SizedBox(
          width: MediaQuery.of(context).size.width,
          child: Column(
            // The two boxes are one panel. Without stretch the lower one shrinks to fit
            // its text and sits narrower than the row above it.
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
                margin: const EdgeInsets.only(top: 3),
                decoration: BoxDecoration(
                  color: AppColors.getTheme().textColor.withValues(alpha: 0.03),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(AppRadius.large),
                    topRight: Radius.circular(AppRadius.large),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.max,
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      tooltip: AppStrings.getCurrentLangCode() == 'hu' ? 'Előző hét' : 'Previous week',
                      onPressed: !homePage.canStepCalendarBack || !canDoPaging ? null : onBackPressed,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    Expanded(
                      child: InkWell(
                        onTap: !canReturnHome ? null : (){
                          AppHaptics.lightImpact();
                          onHomePressed();
                        },
                        borderRadius: BorderRadius.circular(AppRadius.medium),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if(canReturnHome) ...[
                                Icon(
                                  Icons.home_rounded,
                                  semanticLabel: AppStrings.getCurrentLangCode() == 'hu' ? 'Ugrás az aktuális hétre' : 'Go to current week',
                                  size: 15.0,
                                  color: AppColors.getTheme().textColor.withValues(alpha: .55),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Flexible(
                                child: Text(
                                  displayString,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.getTheme().textColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16.0,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                        tooltip: AppStrings.getCurrentLangCode() == 'hu' ? 'Következő hét' : 'Next week',
                        onPressed: !homePage.canStepCalendarForward || !canDoPaging ? null : onForwardPressed,
                        icon: const Icon(Icons.arrow_forward_rounded)
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
                margin: const EdgeInsets.only(bottom: 3),
                decoration: BoxDecoration(
                  color: AppColors.getTheme().textColor.withValues(alpha: 0.03),
                  borderRadius: const BorderRadius.only(
                    bottomLeft: Radius.circular(AppRadius.large),
                    bottomRight: Radius.circular(AppRadius.large),
                  ),
                ),
                child: Center(
                  child: EmojiRichText(
                    text: displayString2,
                    defaultStyle: TextStyle(
                      color: AppColors.getTheme().textColor.withValues(alpha: .6),
                      fontWeight: FontWeight.w300,
                      fontSize: 12.0,
                    ),
                    emojiStyle: TextStyle(
                        color: AppColors.getTheme().textColor,
                        fontSize: 12.0,
                        fontFamily: "Noto Color Emoji"
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveClassCountdown extends StatefulWidget {
  final int startEpoch;
  final int endEpoch;
  final String title;
  final double fontScale;

  const _LiveClassCountdown({
    required this.startEpoch,
    required this.endEpoch,
    required this.title,
    required this.fontScale,
  });

  @override
  State<_LiveClassCountdown> createState() => _LiveClassCountdownState();
}

class _LiveClassCountdownState extends State<_LiveClassCountdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final remainingMs = (widget.endEpoch - nowMs).clamp(0, 86400000);
    final totalMs = (widget.endEpoch - widget.startEpoch).clamp(1, 86400000);
    final progress = ((nowMs - widget.startEpoch) / totalMs).clamp(0.0, 1.0);
    final dur = Duration(milliseconds: remainingMs);
    final minsLeft = dur.inMinutes;
    final label =
        '${dur.inHours.toString().padLeft(2, '0')}:${(dur.inMinutes % 60).toString().padLeft(2, '0')}';
    final cheer = Cheer.lineFor(widget.title, minsLeft);
    final theme = AppColors.getTheme();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.timelapse_rounded,
              color: theme.currentClassGreen,
              size: 18 * widget.fontScale,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: theme.currentClassGreen,
                  fontWeight: FontWeight.w700,
                  fontSize: 15.0 * widget.fontScale,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        SizedBox(
          width: 72,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: theme.currentClassGreen.withValues(alpha: 0.18),
              valueColor: AlwaysStoppedAnimation<Color>(theme.currentClassGreen),
            ),
          ),
        ),
        if (cheer != null) ...[
          const SizedBox(height: 4),
          Text(
            cheer,
            textAlign: TextAlign.right,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: theme.currentClassGreen.withValues(alpha: 0.85),
              fontSize: 10.5 * widget.fontScale,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}