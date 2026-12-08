import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;
import 'package:nhnk/colors.dart';
import 'package:nhnk/main.dart' show ThemeNotifier;
import 'package:nhnk/manual_exams.dart';
import 'package:nhnk/storage.dart' as storage;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('isTopLevelAuthFailure only treats HTTP 401 or top-level auth errors as logout', () {
    expect(api.InstitutesRequest.isTopLevelAuthFailure(401, ''), isTrue);
    expect(api.InstitutesRequest.isTopLevelAuthFailure(200, '{"statusCode": 401}'), isTrue);
    expect(api.InstitutesRequest.isTopLevelAuthFailure(200, '{"StatusCode": 410}'), isTrue);
    expect(
      api.InstitutesRequest.isTopLevelAuthFailure(
        200,
        '{"Message": "Authorization has been denied for this request."}',
      ),
      isTrue,
    );

    // A message body quoting an auth error must NOT trigger session expiry.
    expect(
      api.InstitutesRequest.isTopLevelAuthFailure(
        200,
        '{"data": {"posts": [{"body": "\\"statusCode\\": 401 Authorization has been denied"}]}}',
      ),
      isFalse,
    );
    expect(api.InstitutesRequest.isTopLevelAuthFailure(200, '{"data": []}'), isFalse);
  });

  test('a portal login page where JSON was expected counts as an expired session', () {
    // ELTE redirects an expired session to its login page; the client follows it and
    // the request ends as a 200 with HTML.
    expect(api.InstitutesRequest.isTopLevelAuthFailure(200, '<!DOCTYPE html>\n<html lang="hu"><head>'), isTrue);
    expect(api.InstitutesRequest.isTopLevelAuthFailure(200, '  <html><body>Login</body></html>'), isTrue);
    // JSON that merely carries HTML inside a field is a normal response.
    expect(api.InstitutesRequest.isTopLevelAuthFailure(200, '{"htmlText": "<html><p>hi</p></html>"}'), isFalse);
    expect(api.InstitutesRequest.isTopLevelAuthFailure(200, '[]'), isFalse);
  });

  test('DataCache.setHasICSFile(false) stores 0 instead of 1', () async {
    SharedPreferences.setMockInitialValues({});
    await storage.DataCache.setHasICSFile(false);
    expect(await storage.getInt('ICS_HasIcsUpload'), 0);

    await storage.DataCache.setHasICSFile(true);
    expect(await storage.getInt('ICS_HasIcsUpload'), 1);
  });

  test('pass/fail subjects parse to grade 0 and do not inflate SemesterResult GPA', () {
    expect(api.MarkbookRequest.parseTextToGrade('Megfelelt'), 0);
    expect(api.MarkbookRequest.parseTextToGrade('Jeles (5)'), 5);

    final term = api.SemesterResult('1', '2026/27/1', [
      api.Subject(true, 4, 'Testnevelés', 0, api.MarkbookRequest.parseTextToGrade('Megfelelt'), 0),
      api.Subject(true, 5, 'Analízis I.', 0, 3, 0),
    ]);

    expect(term.completedCredits, 9);
    expect(term.gradedCredits, 5);
    expect(term.average, 3.0);
    expect(term.gradeDistribution[5], 0);
  });

  test('AppPalette.fromJson reads onSecondary distinctly from secondary', () {
    final jsonPayload = jsonEncode({
      'paletteName': 'Custom Test',
      'primary': 0xFF112233,
      'onPrimary': 0xFFFFFFFF,
      'onPrimaryContainer': 0xFFCCDDEE,
      'secondary': 0xFF224466,
      'onSecondary': 0xFFEEEEEE,
      'onSecondaryContainer': 0xFF111111,
      'grade1': 0xFFFF0000,
      'grade2': 0xFFFF6600,
      'grade3': 0xFFFFFF00,
      'grade4': 0xFF99FF00,
      'grade5': 0xFF00FF00,
      'navbarNavibarColor': 0xFF000000,
      'navbarStatusBarColor': 0xFF000000,
      'rootBackground': 0xFF121212,
      'textColor': 0xFFFFFFFF,
      'buttonDisabled': 0xFF333333,
      'buttonEnabled': 0xFF444444,
      'errorRed': 0xFFFF4444,
      'currentClassGreen': 0xFF44FF44,
      'basedOnDark': true,
    });

    final palette = AppPalette.fromJson(jsonPayload, () {});
    expect(palette.secondary, const Color(0xFF224466));
    expect(palette.onSecondary, const Color(0xFFEEEEEE));
  });

  test('DataCache.fullCleanReset preserves custom saved exam dates by default', () async {
    SharedPreferences.setMockInitialValues({
      'HasLogin': 1,
      'Username': 'TEST01',
      'ClassEndOverrides_v1': '{"analizis|all":45}',
      'HiddenClasses_abc': ['Testnevelés'],
    });
    ManualExams.resetForTest();
    final exam = ManualExam(
      id: 'keep-me',
      title: 'Analízis ZH',
      dateMs: DateTime(2026, 12, 15, 10, 0).millisecondsSinceEpoch,
    );
    await ManualExams.save(exam, reschedule: false);

    await storage.DataCache.fullCleanReset();
    ManualExams.resetForTest();

    final restored = await ManualExams.load();
    expect(restored.map((e) => e.id), ['keep-me']);
    expect(await storage.getString('ClassEndOverrides_v1'), '{"analizis|all":45}');
    expect(await storage.getStringList('HiddenClasses_abc'), ['Testnevelés']);
    expect(storage.DataCache.getHasLogin(), isFalse);
  });

  test('TimePickerThemeData keeps selected hour/minute numbers visible in all built-in themes', () {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();

    for (final name in ['Light', 'Dark', 'OLED']) {
      AppColors.refreshThemeIndexingWithPrefered(name);
      final theme = ThemeNotifier.themeForCurrentPalette();
      final scheme = theme.colorScheme;
      expect(scheme.primaryContainer, isNot(equals(scheme.onPrimaryContainer)));

      final tp = theme.timePickerTheme;
      final selectedBg = WidgetStateProperty.resolveAs(
        tp.hourMinuteColor,
        {WidgetState.selected},
      );
      final selectedFg = WidgetStateProperty.resolveAs(
        tp.hourMinuteTextColor,
        {WidgetState.selected},
      );
      expect(selectedBg, isNotNull);
      expect(selectedFg, isNotNull);
      expect(selectedBg, isNot(equals(selectedFg)));
    }
  });

  test('Built-in themes include custom palette+font themes in getThemesOnline', () async {
    SharedPreferences.setMockInitialValues({});
    await storage.DataCache.loadThemeOnly();
    AppColors.initialize();

    const styleNames = ['Midnight Serif', 'Terminal Mono', 'Warm Paper', 'Rose Quartz'];
    final available = AppColors.getThemesOnline();
    for (final name in styleNames) {
      expect(available, contains(name));
      expect(AppColors.followsSystemBrightness(name), isFalse);
      AppColors.refreshThemeIndexingWithPrefered(name);
      final palette = AppColors.getTheme();
      final theme = ThemeNotifier.themeForCurrentPalette();
      expect(palette.fontFamily, isNotNull);
      expect(theme.scaffoldBackgroundColor, palette.rootBackground);
      expect(theme.textTheme.bodyMedium?.fontFamily, palette.fontFamily);
    }
  });
}
