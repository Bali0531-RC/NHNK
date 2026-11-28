import '../language.dart';

class Cheer {
  static const List<String> _soonHu = [
    'Már csak egy kicsi van hátra!',
    'Kitartás, mindjárt csöngetnek!',
    'Fél órán belül vége az órának.',
    'Még egy kis figyelem, aztán szünet!',
  ];
  static const List<String> _lastHu = [
    'Utolsó 10 perc — már a célegyenesben!',
    'Mindjárt vége, bírd ki!',
    'Szinte már pakolhatsz is.',
    'Már csak pár perc, szép munka!',
  ];
  static const List<String> _soonEn = [
    'Not much longer now!',
    'Hang in there, almost break time!',
    'Wrapping up within half an hour.',
    'Keep going — break is getting close!',
  ];
  static const List<String> _lastEn = [
    'Final 10 minutes — home stretch!',
    'Almost done, hang in there!',
    'Just a few minutes left!',
    'Almost time to pack up — nice work!',
  ];

  static String? lineFor(String seed, int minutesLeft) {
    if (minutesLeft <= 0 || minutesLeft > 30) return null;
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final pool = minutesLeft <= 10 ? (hu ? _lastHu : _lastEn) : (hu ? _soonHu : _soonEn);
    int hash = 0;
    for (final unit in seed.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return pool[hash % pool.length];
  }
}
