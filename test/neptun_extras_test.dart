import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/neptun_extras_api.dart';
import 'package:nhnk/Misc/copy_row.dart';
import 'package:nhnk/Pages/documents_page.dart';
import 'package:nhnk/Pages/profile_page.dart';
import 'package:nhnk/Pages/questionnaires_page.dart';
import 'package:nhnk/Pages/requests_page.dart';
import 'package:nhnk/Pages/top_up_page.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import 'package:nhnk/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppColors.initialize();
    await DataCache.setIsDemoAccount(1);
    await DataCache.setUsername('DEMO01');
    AppStrings.initialize();
  });

  test('formatFileSize formats bytes, KB, and MB cleanly', () {
    expect(NeptunExtrasApi.formatFileSize(512), '512 B');
    expect(NeptunExtrasApi.formatFileSize(2048), '2 KB');
    expect(NeptunExtrasApi.formatFileSize(2621440), '2.5 MB');
    expect(NeptunExtrasApi.formatFileSize(0), '');
  });

  test('StudentProfile, CollectiveAccount, and NeptunListItem survive JSON round trips', () {
    const profile = StudentProfile(
      name: 'Teszt Hallgató',
      code: 'ABC123',
      avatarBase64: 'AQID',
      rows: [DetailRow(key: 'email', label: 'E-mail', value: 'test@nhnk.hu')],
      documents: [
        [DetailRow(key: 'documentNumber', label: 'Szám', value: 'DOC-1')],
      ],
      bankAccount: '11773000-11112222-00000000',
    );
    final restoredProfile = StudentProfile.fromJson(profile.toJson());
    expect(restoredProfile.name, profile.name);
    expect(restoredProfile.code, profile.code);
    expect(restoredProfile.avatarBase64, 'AQID');
    expect(restoredProfile.rows.single.value, 'test@nhnk.hu');
    expect(restoredProfile.documents.single.single.value, 'DOC-1');
    expect(restoredProfile.bankAccount, profile.bankAccount);

    const collective = CollectiveAccount(
      balance: 12500,
      currency: 'HUF',
      bankAccount: '10032000-01426768-00000000',
    );
    final restoredCollective = CollectiveAccount.fromJson(collective.toJson());
    expect(restoredCollective.balance, 12500);
    expect(restoredCollective.currency, 'HUF');
    expect(restoredCollective.bankAccount, collective.bankAccount);

    const item = NeptunListItem(
      id: 'req-1',
      title: 'Jogviszony igazolás',
      subtitle: '2026/27/1',
      dateMs: 1735689600000,
      status: 'Elfogadva',
      rows: [DetailRow(key: 'decision', label: 'Döntés', value: 'Elfogadva')],
    );
    final restoredItem = NeptunListItem.fromJson(item.toJson());
    expect(restoredItem.id, 'req-1');
    expect(restoredItem.title, 'Jogviszony igazolás');
    expect(restoredItem.rows.single.value, 'Elfogadva');
  });

  test('demo mode returns fixtures for profile, collective, requests, docs, questionnaires', () async {
    final profile = await NeptunExtrasApi.getProfile();
    expect(profile, isNotNull);
    expect(profile!.rows, isNotEmpty);

    final collective = await NeptunExtrasApi.getCollectiveAccount();
    expect(collective, isNotNull);
    expect(collective!.bankAccount, isNotEmpty);

    expect(await NeptunExtrasApi.getRequestTemplates(), isNotEmpty);
    expect(await NeptunExtrasApi.getSubmittedRequests(), isNotEmpty);
    expect(await NeptunExtrasApi.getDocuments(DocumentKind.official), isNotEmpty);
    expect(await NeptunExtrasApi.getDocuments(DocumentKind.uploaded), isNotEmpty);
    expect(await NeptunExtrasApi.getDocuments(DocumentKind.tr), isNotEmpty);
    expect(await NeptunExtrasApi.getQuestionnaires(finished: false), isNotEmpty);
    expect(await NeptunExtrasApi.getQuestionnaires(finished: true), isNotEmpty);
  });

  testWidgets('CopyRow and new pages render cleanly in demo mode', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: CopyRow(label: 'Neptun', value: 'DEMO01'),
      ),
    ));
    expect(find.text('DEMO01'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: TopUpPage()));
    await tester.pumpAndSettle();
    expect(find.text('10032000-01426768-00000000'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: ProfilePage()));
    await tester.pumpAndSettle();
    expect(find.text('DEMO01'), findsWidgets);

    await tester.pumpWidget(const MaterialApp(home: RequestsPage()));
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: DocumentsPage()));
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: QuestionnairesPage()));
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsOneWidget);
  });
}
