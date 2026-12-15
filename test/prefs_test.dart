import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/prefs.dart';
import 'package:nhnk/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Pref', () {
    test('missing or mistyped values read as the default', () async {
      SharedPreferences.setMockInitialValues({'flag': 'not an int', 'n': true});
      final prefs = await SharedPreferences.getInstance();
      final flag = FlagPref('flag', true)..load(prefs);
      final n = IntPref('n', 7)..load(prefs);
      final s = StringPref('missing', 'x')..load(prefs);
      expect(flag.value, isTrue);
      expect(n.value, 7);
      expect(s.value, 'x');
    });

    test('flags are stored as 0/1, and a null int means the default', () async {
      SharedPreferences.setMockInitialValues({});
      final flag = FlagPref('f', true);
      await flag.setInt(0);
      expect((await SharedPreferences.getInstance()).getInt('f'), 0);
      await flag.setInt(null);
      expect(flag.value, isTrue);
      expect((await SharedPreferences.getInstance()).getInt('f'), 1);
    });

    test('after a clear, kept values are written back and the rest forgotten', () async {
      SharedPreferences.setMockInitialValues({});
      final kept = IntPref('kept', 0, keepOnLogout: true);
      final gone = IntPref('gone', 0);
      await kept.set(5);
      await gone.set(9);
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      await kept.afterClear();
      await gone.afterClear();
      expect(kept.value, 5);
      expect(prefs.getInt('kept'), 5);
      expect(gone.value, 0);
      expect(prefs.containsKey('gone'), isFalse);
    });

    test('lists handed out can be added to', () async {
      SharedPreferences.setMockInitialValues({'l': ['a']});
      final list = StringListPref('l')..load(await SharedPreferences.getInstance());
      list.value.add('b');
      expect(list.value, ['a', 'b']);
      expect(StringListPref('other').value..add('x'), ['x']);
    });
  });

  group('DataCache', () {
    const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(() {
      messenger.setMockMethodCallHandler(secure, (call) async => call.method == 'readAll' ? <String, String>{} : null);
      messenger.setMockMethodCallHandler(connectivity, (call) async => <String>['wifi']);
    });
    tearDown(() {
      messenger.setMockMethodCallHandler(secure, null);
      messenger.setMockMethodCallHandler(connectivity, null);
    });

    test('loads the keys the app has always written', () async {
      SharedPreferences.setMockInitialValues({
        'HasLogin': 1,
        'IsModernApi': 1,
        'SETTING_IsNeedMailNotifications': 0,
        'SETTING_ClassReminderMinutes': '30,5',
        'CALENDAR_DisplayExams': false,
        'THEME_AppTheme': 'Light',
        'CONFIG_FirstUsedEpoch': 123,
      });
      await DataCache.loadData();
      expect(DataCache.getHasLogin(), isTrue);
      expect(DataCache.getIsModernApi(), isTrue);
      expect(DataCache.getNeedMailNotifications(), isFalse);
      expect(DataCache.getNeedExamNotifications(), isTrue); // default
      expect(DataCache.getClassReminderMinutes(), [30, 5]);
      expect(DataCache.getDisplayExams(), isFalse);
      expect(DataCache.getPreferredAppTheme(), 'Light');
      expect(DataCache.getFirstUsedEpoch(), 123);
    });

    test('a first launch records when the app was first used', () async {
      SharedPreferences.setMockInitialValues({});
      await DataCache.loadData();
      expect(DataCache.getFirstUsedEpoch(), greaterThan(0));
      expect((await SharedPreferences.getInstance()).getInt('CONFIG_FirstUsedEpoch'), DataCache.getFirstUsedEpoch());
    });

    test('logout forgets the account and keeps the device settings, also after a restart', () async {
      SharedPreferences.setMockInitialValues({});
      await DataCache.loadData();
      await DataCache.setHasLogin(1);
      await DataCache.setIsModernApi(true);
      await DataCache.setHasAcceptedTerms(1);
      await DataCache.setFinancialStatus('Állami ösztöndíjas');
      await DataCache.setNeedGradeNotifications(0);
      await DataCache.setNeedMailNotifications(0);
      await DataCache.setDisplayClasses(false);
      await DataCache.setBackgroundGradeCheckMinutes(30);
      await DataCache.setPreferredAppTheme('Light');
      await DataCache.setFontScale(1.3);
      await DataCache.setDegreeCreditTarget(210);
      final generation = DataCache.accountGeneration;

      await DataCache.fullCleanReset();
      expect(DataCache.accountGeneration, generation + 1);
      await DataCache.loadData(); // what the next launch sees

      expect(DataCache.getHasLogin(), isFalse);
      expect(DataCache.getIsModernApi(), isFalse);
      expect(DataCache.getHasAcceptedTerms(), isFalse);
      expect(DataCache.isStateFunded(), isFalse);
      expect(DataCache.getNeedGradeNotifications(), isFalse);
      expect(DataCache.getNeedMailNotifications(), isFalse);
      expect(DataCache.getDisplayClasses(), isFalse);
      expect(DataCache.getBackgroundGradeCheckMinutes(), 30);
      expect(DataCache.getPreferredAppTheme(), 'Light');
      expect(DataCache.getFontScale(), 1.3);
      expect(DataCache.getDegreeCreditTarget(), 0); // the student's, not the phone's
    });
  });
}
