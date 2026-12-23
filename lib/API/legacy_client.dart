// The old Neptun mobile API: POST /MobileService.svc/api/..., with the user's
// name and password in every request body and /Date(ms)/ timestamps in every
// answer. Almost every institute has moved to the REST API in api_coms.dart;
// this stays for the few that still answer only here. Nothing in this file is
// used when DataCache.getIsModernApi() is true.
import 'dart:convert' as conv;

import 'package:http/http.dart' as http;

import '../storage.dart' as storage;
import 'api_coms.dart' show InstitutesRequest, MarkbookRequest;
import 'models.dart';

typedef LegacyPost = Future<String> Function(Uri url, String body);
typedef LegacyPostRaw = Future<http.Response> Function(Uri url, String body);

class LegacyNeptunClient {
  static const String trainingsPath = '/api/GetTrainings';
  static const String calendarPath = '/api/GetCalendarData';
  static const String periodTermsPath = '/api/GetPeriodTerms';
  static const String periodsPath = '/api/GetPeriods';
  static const String cashinPath = '/api/GetCashinData';
  static const String markbookPath = '/api/GetMarkbookData';
  static const String messagesPath = '/api/GetMessages';
  static const String messageSetReadPath = '/api/SetReadedMessage';

  /// The transport, which api_coms.dart provides: it carries the failover and
  /// timeout handling every Neptun request shares.
  final LegacyPost post;
  final LegacyPostRaw postRaw;

  const LegacyNeptunClient({required this.post, required this.postRaw});

  static Map<String, Object?> credentials(String username, String password) =>
      {'UserLogin': username, 'Password': password};

  /// `/Date(1700000000000)/` → 1700000000000; null and anything else → 0.
  static int parseDate(Object? raw) {
    if (raw == null) return 0;
    return int.tryParse(raw.toString().replaceAll('/Date(', '').replaceAll(')/', '').replaceAll(r'\/', '')) ?? 0;
  }

  Future<String> _call(String path, Map<String, Object?> extra) async {
    final username = storage.DataCache.getUsername();
    final password = await storage.DataCache.getPassword();
    final url = Uri.parse(storage.DataCache.getInstituteUrl()! + path);
    return _send(url, conv.json.encode({...credentials(username!, password!), ...extra}));
  }

  static const _refused = '{"ErrorMessage":"Credentials refused"}';

  /// Once Neptun has refused the password, sending it again only counts toward
  /// the lockout, so nothing is sent until the user has typed the new one.
  Future<String> _send(Uri url, String body) async {
    if (storage.DataCache.getCredentialsRejected()) return _refused;
    final answer = await post(url, body);
    if (refusesPassword(answer)) {
      await storage.DataCache.setCredentialsRejected(true);
      InstitutesRequest.onCredentialsRejected?.call();
    }
    return answer;
  }

  /// Only an error that names the password counts: any other one must not lock
  /// the user out of the app.
  static bool refusesPassword(String answer) {
    if (!answer.contains('"ErrorMessage"')) return false;
    try {
      final message = conv.json.decode(answer)['ErrorMessage']?.toString().toLowerCase() ?? '';
      return (message.contains('jelsz') || message.contains('password')) &&
          !InstitutesRequest.looksLikeThrottle(message);
    } catch (_) {
      return false;
    }
  }

  /// Whether [baseUrl] answers the old API for these credentials. On success
  /// the institute is stored as a legacy one. [onRefused] gets the server's own
  /// message when it answered and said no, as opposed to not being reached.
  Future<bool> tryLogin(String baseUrl, String username, String password,
      {void Function(String message)? onRefused}) async {
    try {
      final serviceUrl = '$baseUrl/MobileService.svc';
      final body = await post(Uri.parse(serviceUrl + trainingsPath), conv.json.encode(credentials(username, password)));
      if (body.trim().startsWith('{')) {
        final decoded = conv.json.decode(body);
        if (decoded['ErrorMessage'] == null) {
          await storage.DataCache.setIsModernApi(false);
          await storage.DataCache.setInstituteUrl(serviceUrl);
          return true;
        }
        final message = decoded['ErrorMessage'].toString();
        // The transport reports its own failures in the same field.
        if (!message.startsWith('Hálózati hiba:') && !message.startsWith('Hibás URL vagy')) {
          onRefused?.call(message);
        }
      }
    } catch (_) {}
    return false;
  }

  /// Null when the request failed, empty when there are no terms.
  Future<List<Term>?> terms() async {
    final decoded = conv.json.decode(await _call(periodTermsPath, const {}));
    final list = decoded['PeriodTermsList'];
    if (list is! List) return null;
    return [for (final t in list) Term(t['Id'], t['TermName'])];
  }

  /// The calendar request body is built by the caller; it is posted as is.
  Future<String> calendar(String requestJson) async {
    final url = Uri.parse(storage.DataCache.getInstituteUrl()! + calendarPath);
    return _send(url, requestJson);
  }

  Future<List<Subject>?> markbook() async {
    final body = await _call(markbookPath, const {
      'CurrentPage': 1,
      'filter': {'TermID': 0},
      'TotalRowCount': -1,
    });
    // No subjects yet is an answer; null means it could not be loaded.
    if (body.isNotEmpty) {
      final list = conv.json.decode(body)['MarkBookList'];
      if (list is List && list.isEmpty) return const [];
    }
    return parseMarkbook(body);
  }

  static List<Subject>? parseMarkbook(String body) {
    if (body.isEmpty) return null;
    final list = conv.json.decode(body)['MarkBookList'];
    if (list is! List || list.isEmpty) return null;
    return [
      for (final m in list)
        Subject(m['Completed'], m['Credit'], m['SubjectName'], m['ID'],
            MarkbookRequest.parseTextToGrade(m['Values']), MarkbookRequest.parseTextToFailstate(m['Signer'])),
    ];
  }

  Future<List<CashinEntry>?> cashins() async {
    final body = await _call(cashinPath, const {'TotalRowCount': -1});
    if (conv.json.decode(body)['CashinDataRows'] is! List) return null;
    return parseCashins(body);
  }

  static List<CashinEntry> parseCashins(String body) {
    try {
      final List<dynamic> rows = conv.json.decode(body)['CashinDataRows'];
      return [
        for (final c in rows)
          CashinEntry(c['amount'], parseDate(c['deadline']), c['appellation'], c['ID'].toString(), c['status_name']),
      ];
    } catch (_) {
      return [];
    }
  }

  /// Every term's periods. The newest term is numbered highest, as the UI expects.
  Future<List<PeriodEntry>?> periods() async {
    final termList = await terms();
    // Nothing to list: a placeholder period would replace the cached ones and
    // cancel their reminders.
    if (termList == null) return null;
    if (termList.isEmpty) return const [];
    final out = <PeriodEntry>[];
    var index = termList.length;
    for (final term in termList) {
      final body = await _call(periodsPath, {'PeriodTermID': term.id, 'TotalRowCount': -1});
      try {
        out.addAll(parsePeriods(body, index));
      } catch (_) {
        // Part of the list would replace the cached one and drop its reminders.
        return null;
      }
      index--;
    }
    return out;
  }

  static List<PeriodEntry> parsePeriods(String body, int termIndex) {
    final list = conv.json.decode(body)['PeriodList'] as List<dynamic>;
    return [
      for (final p in list)
        PeriodEntry(p['PeriodTypeName'], parseDate(p['FromDate']), parseDate(p['ToDate']), termIndex),
    ];
  }

  Future<String> _messagesPage(int page) => _call(messagesPath, {
        'CurrentPage': page,
        'TotalRowCount': -1,
        'MessageID': 0,
        'MessageSortEnum': 0,
      });

  /// Null when the page could not be fetched: an empty page ends the paging.
  Future<List<MailEntry>?> messages(int page) async {
    final body = await _messagesPage(page);
    if (conv.json.decode(body)['MessagesList'] is! List) return null;
    return parseMessages(body);
  }

  static List<MailEntry> parseMessages(String body) {
    final list = conv.json.decode(body)['MessagesList'];
    if (list is! List) return [];
    return [
      for (final m in list)
        MailEntry(m['Subject'], removeInlineStyles(m['Detail']), m['Name'], parseDate(m['SendDate']), !m['IsNew'],
            m['PersonMessageId'].toString()),
    ];
  }

  /// The old API inlines CSS rules (`.cls{...}`) into message text.
  static String removeInlineStyles(String raw) =>
      raw.trim().replaceAll(RegExp(r'\.\w+\{[^}]*\}'), '').trim();

  /// [unread, total].
  Future<List<int>> unreadAndTotal() async {
    final decoded = conv.json.decode(await _messagesPage(0));
    return [decoded['NewMessagesNumber'], decoded['TotalRowCount']];
  }

  Future<bool> setMessageRead(String id) async {
    final username = storage.DataCache.getUsername();
    final password = await storage.DataCache.getPassword();
    final baseUrl = storage.DataCache.getInstituteUrl();
    final messageId = int.tryParse(id);
    if (username == null || password == null || baseUrl == null || messageId == null) return false;
    final response = await postRaw(Uri.parse(baseUrl + messageSetReadPath),
        conv.jsonEncode({...credentials(username, password), 'MessageID': messageId}));
    if (response.statusCode < 200 || response.statusCode >= 300) return false;
    final decoded = conv.jsonDecode(response.body);
    return decoded is Map && decoded['ErrorMessage'] == null;
  }
}
