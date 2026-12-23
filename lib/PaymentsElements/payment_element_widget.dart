import 'package:flutter/material.dart';
import '../study_week.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/language.dart';
import '../Misc/emojirich_text.dart';
import '../colors.dart';
import '../storage.dart';

class PaymentElementWidget extends StatelessWidget{
  final String ID;
  final int ammount;
  final int dueDateMs;
  final String name;
  final bool completed;
  final String status;
  final bool isCancelled;
  final bool isPayout;

  const PaymentElementWidget({
    super.key,
    required this.ammount,
    required this.dueDateMs,
    required this.name,
    required this.ID,
    required this.completed,
    this.status = '',
    this.isCancelled = false,
    this.isPayout = false,
  });

  bool get _effectivePayout => isPayout || ammount < 0;

  /// Read out as one item. Without this the card is announced as a pile of
  /// fragments starting with the emoji, so "money bag" arrives before the amount.
  String _spokenValue(bool isMissed, bool isNonTimed, DateTime dueDate){
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final formattedMoney = AppStrings.getStringWithParams(
      AppStrings.getLanguagePack().paymentPage_MoneyDisplay,
      [_effectivePayout ? ammount.abs() : ammount],
    );
    final bits = <String>[
      _effectivePayout ? '+$formattedMoney' : formattedMoney,
    ];

    if(_effectivePayout){
      bits.add(hu ? 'Kifizetés / Ösztöndíj' : 'Payout / Scholarship');
    }
    if(status.isNotEmpty){
      bits.add(status);
    }
    else if(isCancelled){
      bits.add(hu ? 'törölve' : 'cancelled');
    }
    else if(completed){
      bits.add(hu ? 'teljesítve' : 'paid');
    }

    if(!isNonTimed){
      bits.add(Generic.formatDay(dueDate, withYear: true));
      if(isMissed){
        bits.add(hu ? 'határidő lejárt' : 'overdue');
      }
    }
    return bits.where((part) => part.trim().isNotEmpty).join(', ');
  }

  @override
  Widget build(BuildContext context) {
    double fontScale = DataCache.getFontScale();
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final payout = _effectivePayout;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final dueDate = DateTime.fromMillisecondsSinceEpoch(dueDateMs);
    final isNonTimed = dueDateMs <= 0;
    // The deadline day itself still counts.
    final daysLate = StudyWeek.daysBetween(dueDate, DateTime.fromMillisecondsSinceEpoch(nowMs));
    final isMissed = !payout && daysLate > 0 && !isNonTimed && !completed;


    final cardColor = isCancelled ? AppColors.getTheme().textColor.withValues(alpha: 0.55) :
    (payout || completed) ? AppColors.getTheme().currentClassGreen :
    isMissed ? AppColors.getTheme().errorRed :
    Colors.amber.shade600;

    final badgeText = payout
        ? (status.isNotEmpty
            ? '${hu ? 'Kifizetés / Ösztöndíj' : 'Payout / Scholarship'} · $status'
            : (hu ? 'Kifizetés / Ösztöndíj' : 'Payout / Scholarship'))
        : status;

    final moneyText = payout
        ? '+${AppStrings.getStringWithParams(AppStrings.getLanguagePack().paymentPage_MoneyDisplay, [ammount.abs()])}'
        : AppStrings.getStringWithParams(AppStrings.getLanguagePack().paymentPage_MoneyDisplay, [ammount]);

    return Semantics(
      container: true,
      label: '${name.trim()}, ${_spokenValue(isMissed, isNonTimed, dueDate)}',
      child: ExcludeSemantics(
        child: Container(

          margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 25),
          decoration: BoxDecoration(
            color: cardColor.withValues(alpha: 0.05),
            borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large)),
            border: Border.all(
                color: cardColor.withValues(alpha: 0.5),
                width: 1
            ),
          ),
      child: Column(
        mainAxisSize: MainAxisSize.max,
        children: [
          Text(
            name,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.getTheme().textColor,
              fontWeight: FontWeight.w700,
              fontSize: 15.0 * fontScale,
            ),
          ),
          if(badgeText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: cardColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.large),
              ),
              child: Text(
                badgeText,
                style: TextStyle(
                  color: cardColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 11.0 * fontScale,
                  decoration: isCancelled ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            mainAxisSize: MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              EmojiRichText(
                text: isCancelled ? '❌' : payout ? '🎓' : completed ? '✅' : isMissed ? '🙉' : '💰',
                defaultStyle: TextStyle(
                  color: AppColors.getTheme().onPrimaryContainer,
                  fontWeight: FontWeight.w900,
                  fontSize: 20.0 * fontScale,
                ),
                emojiStyle: TextStyle(
                    color: AppColors.getTheme().onPrimaryContainer,
                    fontSize: (isMissed ? 26.0 : 20.0) * fontScale,
                    fontFamily: "Noto Color Emoji"
                ),
              ),
              Expanded(
                  flex: 2,
                  child: Text(
                    moneyText,
                    style: TextStyle(
                      color: cardColor,
                      fontWeight: FontWeight.w900,
                      fontSize: 18.0 * fontScale,
                    ),
                    textAlign: TextAlign.center,
                  )
              ),
              !isNonTimed ? const Expanded(flex: 1, child: SizedBox()) : const SizedBox(),
              !isNonTimed ? Expanded(
                flex: 2,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    Text(
                      dueDate.year.toString(),
                      style: TextStyle(
                        color: AppColors.getTheme().textColor.withValues(alpha: 0.7),
                        fontWeight: FontWeight.w400,
                        fontSize: 12.0 * fontScale,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    Text(
                      Generic.formatDay(dueDate),
                      style: TextStyle(
                        color: AppColors.getTheme().textColor,
                        fontWeight: FontWeight.w700,
                        fontSize: 14.0 * fontScale,
                      ),
                      textAlign: TextAlign.center,
                    )
                  ],
                ),
              ) : const SizedBox(),
            ],
          ),
          const SizedBox(height: 5),
          !payout && !isNonTimed && !completed ? Text(
            isMissed ? AppStrings.getStringWithParams(AppStrings.getLanguagePack().paymentPage_PaymentMissedTime, [daysLate]) : AppStrings.getStringWithParams(AppStrings.getLanguagePack().paymentPage_PaymentDeadlineTime, [-daysLate]),
            style: TextStyle(
              color: isMissed ? AppColors.getTheme().errorRed.withValues(alpha: 0.8) : AppColors.getTheme().textColor.withValues(alpha: 0.5),
              fontWeight: FontWeight.w600,
              fontSize: 12.0 * fontScale,
            ),
            textAlign: TextAlign.center,
          ) : const SizedBox(),
        ],
      ),
        ),
      ),
    );
  }
}