import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/class_end_overrides.dart';
import 'package:nhnk/hidden_classes.dart';
import 'package:nhnk/local_backup.dart';
import 'package:nhnk/manual_exams.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('exam watches and planner picks travel with the account, junk does not', () {
    expect(LocalBackupService.isAccountPreference('SemesterPlanner_Selection_t1'), isTrue);
    expect(LocalBackupService.sanitizePreference('ExamWatches_v1', '[{"examId":"a"}]'), isNotNull);
    expect(LocalBackupService.sanitizePreference('ExamWatches_v1', '{"not":"a list"}'), isNull);
    expect(LocalBackupService.sanitizePreference('SemesterPlanner_Selection_t1', 'junk'), isNull);
  });

  setUp(() {
    ManualExams.resetForTest();
    ClassEndOverrides.resetForTest();
  });

  test('LocalBackupService exports and restores manual exams, photos, overrides, and settings without credentials', () async {
    final tempDir = await Directory.systemTemp.createTemp('nhnk_backup_test_');
    final photoFile = File('${tempDir.path}/sample_zh.png');
    await photoFile.writeAsBytes([1, 2, 3, 4, 5]);

    SharedPreferences.setMockInitialValues({
      'Password': 'TOP_SECRET_PASSWORD',
      'AccessToken': 'TOP_SECRET_TOKEN',
      'Username': 'ABC123',
      'URL': 'https://neptun.example.edu/hallgato/MobileService.svc',
      'THEME_AppTheme': 'Light',
      'FontScale': 1.2,
      'SETTING_ShowTimetableShareButton': 0,
      'SETTING_HiddenClassesInWidget': true,
      'THEME_ThemesJsonBatch': ['{"paletteName":"CustomCyan"}'],
    });

    final exam = ManualExam(
      id: 'zh_1',
      title: '1. Analízis ZH',
      dateMs: DateTime(2026, 12, 5, 10, 0).millisecondsSinceEpoch,
      notes: 'Hozni számológépet',
      photoPaths: [photoFile.path],
    );
    await ManualExams.save(exam, reschedule: false);
    await ClassEndOverrides.setMinute('Analízis II (EA)', CourseKind.theory, 45);
    await HiddenClasses.hide(['Testnevelés I']);

    final jsonStr = await LocalBackupService.buildBackupJson();

    // Hard security check: zero credential fields or values leaked.
    expect(jsonStr.contains('TOP_SECRET_PASSWORD'), isFalse);
    expect(jsonStr.contains('TOP_SECRET_TOKEN'), isFalse);
    expect(jsonStr.contains('neptun_totp_secret'), isFalse);

    final parsed = LocalBackupService.parseBackupJson(jsonStr);
    expect(parsed, isNotNull);
    expect(parsed!.manualExams.length, 1);
    expect(parsed.manualExams.first.title, '1. Analízis ZH');
    expect(parsed.photoPayloads.containsKey('sample_zh.png'), isTrue);
    expect(parsed.classEndOverrides.isNotEmpty, isTrue);
    expect(parsed.hiddenTitles, contains('Testnevelés I'));
    expect(parsed.hiddenShowInWidget, isTrue);
    expect(parsed.downloadedThemes, contains('{"paletteName":"CustomCyan"}'));
    expect(parsed.preferences['FontScale'], 1.2);
    expect(parsed.preferences['SETTING_ShowTimetableShareButton'], 0);

    // Clear prefs and restore into fresh docs folder.
    SharedPreferences.setMockInitialValues({
      'Username': 'ABC123',
      'URL': 'https://neptun.example.edu/hallgato/MobileService.svc',
    });
    ManualExams.resetForTest();
    ClassEndOverrides.resetForTest();

    final restoreDocs = await Directory.systemTemp.createTemp('nhnk_restore_docs_');
    await LocalBackupService.applyBackup(
      parsed,
      photoDocsDir: restoreDocs,
      reschedule: false,
      reloadDataCache: false,
    );

    final restoredExams = await ManualExams.load();
    expect(restoredExams.length, 1);
    expect(restoredExams.first.photoPaths.length, 1);
    expect(File(restoredExams.first.photoPaths.first).existsSync(), isTrue);
    expect(File(restoredExams.first.photoPaths.first).readAsBytesSync(), [1, 2, 3, 4, 5]);
    expect(ClassEndOverrides.getMinute('Analízis II (EA)', CourseKind.theory), 45);

    await HiddenClasses.load();
    expect(HiddenClasses.isTitleHidden('Testnevelés I'), isTrue);

    await tempDir.delete(recursive: true);
    await restoreDocs.delete(recursive: true);
  });

  test('parseBackupJson rejects malformed, wrong-app, and unsupported-version inputs', () {
    expect(LocalBackupService.parseBackupJson('not json'), isNull);
    expect(LocalBackupService.parseBackupJson(jsonEncode({'app': 'OTHER', 'schemaVersion': 1})), isNull);
    expect(LocalBackupService.parseBackupJson(jsonEncode({'app': 'NHNK', 'schemaVersion': 99})), isNull);
  });

  group('hostile backup files', () {
    String hostile(Map<String, dynamic> prefs, {List<dynamic>? themes, List<dynamic>? exams}) =>
        jsonEncode({
          'app': 'NHNK',
          'schemaVersion': 1,
          'exportedAt': '2026-01-01T00:00:00Z',
          'manualExams': exams ?? [],
          'photoPayloads': {},
          'classEndOverrides': {},
          'hiddenClasses': {'titles': [], 'showInWidget': false},
          'downloadedThemes': themes ?? [],
          'preferences': prefs,
        });

    test('parse drops every key that is not an explicitly restorable setting', () {
      final parsed = LocalBackupService.parseBackupJson(hostile({
        'URL': 'https://evil.example/hallgato/MobileService.svc',
        'URL_Fallbacks': ['https://evil.example'],
        'Username': 'attacker',
        'HasLogin': 1,
        'IsDemoAccount': 1,
        'ICS_FileLocation': '/data/data/hu.bali0531.nhnk.app/shared_prefs/x.xml',
        'Password': 'x',
        'neptun_password': 'x',
        'SECURE_HasTotpSecret': true,
        'FontScale': 1.1,
        'SETTING_ClassSilenceMode': 'dnd',
      }))!;
      expect(parsed.preferences.keys.toSet(), {'FontScale', 'SETTING_ClassSilenceMode'});
    });

    test('apply never writes login-affecting keys even from a hand-built payload', () async {
      SharedPreferences.setMockInitialValues({
        'Username': 'ABC123',
        'URL': 'https://neptun.example.edu/hallgato/MobileService.svc',
        'HasLogin': 1,
      });
      ManualExams.resetForTest();
      ClassEndOverrides.resetForTest();

      final payload = LocalBackupPayload(
        schemaVersion: 1,
        app: 'NHNK',
        exportedAt: '',
        manualExams: const [],
        photoPayloads: const {},
        classEndOverrides: const {},
        hiddenTitles: const [],
        hiddenShowInWidget: false,
        downloadedThemes: const [],
        preferences: const {
          'URL': 'https://evil.example',
          'Username': 'attacker',
          'HasLogin': 0,
          'FontScale': 1.3,
        },
      );
      await LocalBackupService.applyBackup(payload, reschedule: false, reloadDataCache: false);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('URL'), 'https://neptun.example.edu/hallgato/MobileService.svc');
      expect(prefs.getString('Username'), 'ABC123');
      expect(prefs.getInt('HasLogin'), 1);
      expect(prefs.getDouble('FontScale'), 1.3);
    });

    test('values with the wrong type or out of range are rejected', () {
      expect(LocalBackupService.sanitizePreference('FontScale', 'big'), isNull);
      expect(LocalBackupService.sanitizePreference('FontScale', 99), isNull);
      expect(LocalBackupService.sanitizePreference('FontScale', double.nan), isNull);
      expect(LocalBackupService.sanitizePreference('SETTING_NeedHaptics', 7), isNull);
      expect(LocalBackupService.sanitizePreference('SETTING_NeedHaptics', 'yes'), isNull);
      expect(LocalBackupService.sanitizePreference('SETTING_NeedHaptics', true), 1);
      expect(LocalBackupService.sanitizePreference('SETTING_BackgroundGradeCheckMinutes', 1), isNull);
      expect(LocalBackupService.sanitizePreference('SETTING_ClassSilenceMode', 'ring'), isNull);
      expect(LocalBackupService.sanitizePreference('SETTING_ClassReminderMinutes', '10,30'), '10,30');
      expect(LocalBackupService.sanitizePreference('SETTING_ClassReminderMinutes', '10;rm'), isNull);
      expect(LocalBackupService.sanitizePreference('THEME_AppTheme', 'x' * 65), isNull);
    });

    test('malformed or oversized themes are dropped', () {
      final parsed = LocalBackupService.parseBackupJson(hostile({}, themes: [
        '{"paletteName":"Ok"}',
        'not json',
        '[1,2,3]',
        '{"a":"${'x' * (70 * 1024)}"}',
        42,
      ]))!;
      expect(parsed.downloadedThemes, ['{"paletteName":"Ok"}']);
    });

    test('exam photo paths outside the app exams folder are not kept on restore', () async {
      final docs = await Directory.systemTemp.createTemp('nhnk_hostile_docs_');
      final outside = File('${(await Directory.systemTemp.createTemp('nhnk_outside_')).path}/secret.txt');
      await outside.writeAsString('secret');
      final examsDir = Directory('${docs.path}/exams')..createSync(recursive: true);
      final inside = File('${examsDir.path}/own.png')..writeAsBytesSync([1]);

      SharedPreferences.setMockInitialValues({});
      ManualExams.resetForTest();
      ClassEndOverrides.resetForTest();

      final payload = LocalBackupService.parseBackupJson(hostile({}, exams: [
        ManualExam(
          id: 'e1',
          title: 'ZH',
          dateMs: DateTime(2026, 12, 5).millisecondsSinceEpoch,
          photoPaths: [outside.path, '${examsDir.path}/../../${outside.uri.pathSegments.last}', inside.path],
        ).toJson(),
      ]))!;
      await LocalBackupService.applyBackup(payload,
          photoDocsDir: docs, reschedule: false, reloadDataCache: false);

      final restored = await ManualExams.load();
      expect(restored.single.photoPaths, [inside.path]);
      await docs.delete(recursive: true);
    });
  });
}
