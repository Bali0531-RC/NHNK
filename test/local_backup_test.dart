import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/class_end_overrides.dart';
import 'package:nhnk/hidden_classes.dart';
import 'package:nhnk/local_backup.dart';
import 'package:nhnk/manual_exams.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
}
