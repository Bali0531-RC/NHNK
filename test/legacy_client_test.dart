import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nhnk/API/legacy_client.dart';
import 'package:nhnk/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Hand-written answers in the shape of the old MobileService.svc API.
void main() {
  test('dates in /Date(ms)/ form', () {
    expect(LegacyNeptunClient.parseDate('/Date(1700000000000)/'), 1700000000000);
    expect(LegacyNeptunClient.parseDate(null), 0);
    expect(LegacyNeptunClient.parseDate('garbage'), 0);
  });

  test('markbook', () {
    final subjects = LegacyNeptunClient.parseMarkbook(jsonEncode({
      'MarkBookList': [
        {'Completed': true, 'Credit': 5, 'SubjectName': 'Analízis', 'ID': 7, 'Values': 'Jeles (5)', 'Signer': 'Aláírva'},
      ],
    }))!;
    expect(subjects.single.name, 'Analízis');
    expect(subjects.single.grade, 5);
    expect(LegacyNeptunClient.parseMarkbook(jsonEncode({'MarkBookList': []})), isNull);
    expect(LegacyNeptunClient.parseMarkbook(''), isNull);
  });

  test('payments, and a malformed answer is empty rather than an error', () {
    final rows = LegacyNeptunClient.parseCashins(jsonEncode({
      'CashinDataRows': [
        {'amount': 1000, 'deadline': '/Date(1700000000000)/', 'appellation': 'Díj', 'ID': 3, 'status_name': 'Aktív'},
      ],
    }));
    expect(rows.single.dueDateMs, 1700000000000);
    expect(LegacyNeptunClient.parseCashins('{}'), isEmpty);
  });

  test('periods carry their term index', () {
    final periods = LegacyNeptunClient.parsePeriods(jsonEncode({
      'PeriodList': [
        {'PeriodTypeName': 'Szorgalmi időszak', 'FromDate': '/Date(1000)/', 'ToDate': '/Date(2000)/'},
      ],
    }), 2);
    expect(periods.single.name, 'Szorgalmi időszak');
    expect(periods.single.partofSemester, 2);
  });

  test('messages lose the inlined CSS', () {
    final mails = LegacyNeptunClient.parseMessages(jsonEncode({
      'MessagesList': [
        {'Subject': 'Hi', 'Detail': '.x{color:red} Hello', 'Name': 'Iroda', 'SendDate': '/Date(5)/', 'IsNew': true, 'PersonMessageId': 42},
      ],
    }));
    expect(mails.single.detail, 'Hello');
    expect(mails.single.ID, '42');
    expect(mails.single.isRead, isFalse);
    expect(LegacyNeptunClient.parseMessages('{}'), isEmpty);
  });

  test('every request carries the credentials and goes to the stored service URL', () async {
    SharedPreferences.setMockInitialValues({});
    final sent = <Uri, Map<String, dynamic>>{};
    final client = LegacyNeptunClient(
      post: (url, body) async {
        sent[url] = jsonDecode(body) as Map<String, dynamic>;
        return jsonEncode({'ErrorMessage': null, 'PeriodTermsList': [{'Id': 1, 'TermName': '2026/27/1'}]});
      },
      postRaw: (url, body) async => http.Response('{}', 200),
    );
    expect(await client.tryLogin('https://neptun.example', 'ABC123', 'pw'), isTrue);
    expect(DataCache.getIsModernApi(), isFalse);
    expect(DataCache.getInstituteUrl(), 'https://neptun.example/MobileService.svc');
    final login = sent[Uri.parse('https://neptun.example/MobileService.svc/api/GetTrainings')]!;
    expect(login['UserLogin'], 'ABC123');
    expect(login['Password'], 'pw');
  });

  test('a refused login stores nothing', () async {
    SharedPreferences.setMockInitialValues({});
    final client = LegacyNeptunClient(
      post: (url, body) async => jsonEncode({'ErrorMessage': 'Hibás jelszó'}),
      postRaw: (url, body) async => http.Response('{}', 200),
    );
    String? said;
    expect(await client.tryLogin('https://refused.example', 'ABC123', 'bad', onRefused: (m) => said = m), isFalse);
    expect(said, isNotNull);
    expect(DataCache.getInstituteUrl(), isNot(contains('refused.example')));
  });
}
