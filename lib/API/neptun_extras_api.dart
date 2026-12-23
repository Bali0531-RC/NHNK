import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../language.dart';
import '../storage.dart' as storage;
import 'api_coms.dart';
import 'training_switcher.dart';

class DetailRow {
  final String key;
  final String label;
  final String value;

  const DetailRow({
    required this.key,
    required this.label,
    required this.value,
  });

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'value': value,
      };

  factory DetailRow.fromJson(Map<String, dynamic> json) => DetailRow(
        key: (json['key'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        value: (json['value'] ?? '').toString(),
      );
}

class StudentProfile {
  final String name;
  final String code;
  final String? avatarBase64;
  final List<DetailRow> rows;
  final List<List<DetailRow>> documents;
  final String bankAccount;

  const StudentProfile({
    required this.name,
    required this.code,
    required this.avatarBase64,
    required this.rows,
    required this.documents,
    required this.bankAccount,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'code': code,
        'avatarBase64': avatarBase64,
        'rows': rows.map((r) => r.toJson()).toList(),
        'documents': documents.map((d) => d.map((r) => r.toJson()).toList()).toList(),
        'bankAccount': bankAccount,
      };

  factory StudentProfile.fromJson(Map<String, dynamic> json) => StudentProfile(
        name: (json['name'] ?? '').toString(),
        code: (json['code'] ?? '').toString(),
        avatarBase64: json['avatarBase64'] as String?,
        rows: (json['rows'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => DetailRow.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        documents: (json['documents'] as List<dynamic>? ?? [])
            .whereType<List>()
            .map((doc) => doc
                .whereType<Map>()
                .map((e) => DetailRow.fromJson(Map<String, dynamic>.from(e)))
                .toList())
            .toList(),
        bankAccount: (json['bankAccount'] ?? '').toString(),
      );
}

class CollectiveAccount {
  final double balance;
  final String currency;
  final String bankAccount;

  const CollectiveAccount({
    required this.balance,
    required this.currency,
    required this.bankAccount,
  });

  Map<String, dynamic> toJson() => {
        'balance': balance,
        'currency': currency,
        'bankAccount': bankAccount,
      };

  factory CollectiveAccount.fromJson(Map<String, dynamic> json) => CollectiveAccount(
        balance: (json['balance'] as num?)?.toDouble() ?? 0.0,
        currency: (json['currency'] ?? 'HUF').toString(),
        bankAccount: (json['bankAccount'] ?? '').toString(),
      );
}

class NeptunListItem {
  final String id;
  final String title;
  final String subtitle;
  final int dateMs;
  final String status;
  final List<DetailRow> rows;

  const NeptunListItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.dateMs,
    required this.status,
    required this.rows,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'dateMs': dateMs,
        'status': status,
        'rows': rows.map((r) => r.toJson()).toList(),
      };

  factory NeptunListItem.fromJson(Map<String, dynamic> json) => NeptunListItem(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        subtitle: (json['subtitle'] ?? '').toString(),
        dateMs: (json['dateMs'] as num?)?.toInt() ?? 0,
        status: (json['status'] ?? '').toString(),
        rows: (json['rows'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => DetailRow.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

enum DocumentKind { official, uploaded, tr }

class NeptunExtrasApi {
  static const String _profileCacheKey = 'ExtrasCache_profile';
  static const String _collectiveCacheKey = 'ExtrasCache_collective';
  static const String _pageParams = 'sortAndPage.firstRow=0&sortAndPage.lastRow=100';

  static bool get _isHu => AppStrings.getCurrentLangCode() == 'hu';

  static String formatFileSize(dynamic v) {
    final n = v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');
    if (n == null || !n.isFinite || n <= 0) return '';
    if (n < 1024) return '${n.round()} B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(0)} KB';
    return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  static String formatMoney(double amount, String currency) {
    final rounded = amount.round();
    final absStr = rounded.abs().toString();
    final buf = StringBuffer();
    for (int i = 0; i < absStr.length; i++) {
      if (i > 0 && (absStr.length - i) % 3 == 0) {
        buf.write(' ');
      }
      buf.write(absStr[i]);
    }
    final sign = rounded < 0 ? '-' : '';
    final cur = currency.isEmpty ? 'HUF' : currency;
    return '$sign$buf $cur';
  }

  static const Map<String, (String, String)> _fieldLabels = {
    'printname': ('Név', 'Name'),
    'name': ('Név', 'Name'),
    'fullname': ('Teljes név', 'Full name'),
    'firstname': ('Utónév', 'First name'),
    'lastname': ('Vezetéknév', 'Last name'),
    'bornname': ('Születési név', 'Birth name'),
    'birthname': ('Születési név', 'Birth name'),
    'borndate': ('Születési dátum', 'Date of birth'),
    'birthdate': ('Születési dátum', 'Date of birth'),
    'dateofbirth': ('Születési dátum', 'Date of birth'),
    'bornplace': ('Születési hely', 'Place of birth'),
    'birthplace': ('Születési hely', 'Place of birth'),
    'borncountry': ('Születési ország', 'Country of birth'),
    'birthcountry': ('Születési ország', 'Country of birth'),
    'mothersname': ('Anyja neve', "Mother's name"),
    'mothername': ('Anyja neve', "Mother's name"),
    'gender': ('Nem', 'Gender'),
    'nationality': ('Állampolgárság', 'Nationality'),
    'citizenship': ('Állampolgárság', 'Citizenship'),
    'neptuncode': ('Neptun-kód', 'Neptun code'),
    'loginname': ('Felhasználónév', 'Username'),
    'username': ('Felhasználónév', 'Username'),
    'email': ('E-mail', 'Email'),
    'emailaddress': ('E-mail-cím', 'Email address'),
    'phone': ('Telefon', 'Phone'),
    'phonenumber': ('Telefonszám', 'Phone number'),
    'mobile': ('Mobil', 'Mobile'),
    'mobilenumber': ('Mobilszám', 'Mobile number'),
    'address': ('Cím', 'Address'),
    'permanentaddress': ('Állandó lakcím', 'Permanent address'),
    'temporaryaddress': ('Tartózkodási cím', 'Temporary address'),
    'mailingaddress': ('Levelezési cím', 'Mailing address'),
    'city': ('Település', 'City'),
    'country': ('Ország', 'Country'),
    'taxidentifier': ('Adóazonosító jel', 'Tax ID'),
    'taxnumber': ('Adóazonosító jel', 'Tax ID'),
    'taxidentificationnumber': ('Adóazonosító jel', 'Tax ID'),
    'socialsecuritynumber': ('TAJ-szám', 'Social security number'),
    'tajnumber': ('TAJ-szám', 'Social security number'),
    'educationalid': ('Oktatási azonosító', 'Education ID'),
    'educationalidentifier': ('Oktatási azonosító', 'Education ID'),
    'studentcardnumber': ('Diákigazolvány száma', 'Student card number'),
    'idcardnumber': ('Személyi igazolvány száma', 'ID card number'),
    'passportnumber': ('Útlevélszám', 'Passport number'),
    'bankaccount': ('Bankszámlaszám', 'Bank account'),
    'bankaccountnumber': ('Bankszámlaszám', 'Bank account number'),
    'bankname': ('Bank neve', 'Bank name'),
    'iban': ('IBAN', 'IBAN'),
    'trainingname': ('Képzés', 'Program'),
    'trainingcode': ('Képzéskód', 'Program code'),
    'facultyname': ('Kar', 'Faculty'),
    'institutename': ('Intézmény', 'Institution'),
    'financing': ('Finanszírozás', 'Financing'),
    'financingform': ('Finanszírozási forma', 'Financing'),
    'workschedule': ('Munkarend', 'Study schedule'),
    'legalrelationshipstatus': ('Jogviszony állapota', 'Student status'),
    'officialname': ('Hivatalos név', 'Official name'),
    'documentdate': ('Dátum', 'Date'),
    'issuedate': ('Kiállítva', 'Issued'),
    'expirationdate': ('Lejárat', 'Expires'),
    'validfrom': ('Érvényes ettől', 'Valid from'),
    'validto': ('Érvényes eddig', 'Valid until'),
    'validuntil': ('Érvényes eddig', 'Valid until'),
    'status': ('Állapot', 'Status'),
    'statusname': ('Állapot', 'Status'),
    'statustext': ('Állapot', 'Status'),
    'requestformstatusname': ('Állapot', 'Status'),
    'type': ('Típus', 'Type'),
    'typename': ('Típus', 'Type'),
    'typestring': ('Típus', 'Type'),
    'requesttype': ('Kérvény típusa', 'Request type'),
    'templatename': ('Kérvény', 'Request'),
    'requestformname': ('Kérvény', 'Request'),
    'requestformidentifier': ('Kérvényazonosító', 'Request ID'),
    'requestnumber': ('Kérvényszám', 'Request number'),
    'submissiondate': ('Beadás dátuma', 'Submitted'),
    'submitdate': ('Beadás dátuma', 'Submitted'),
    'submitteddate': ('Beadás dátuma', 'Submitted'),
    'decision': ('Döntés', 'Decision'),
    'decisiondate': ('Döntés dátuma', 'Decision date'),
    'decisiontext': ('Döntés', 'Decision'),
    'administrator': ('Ügyintéző', 'Administrator'),
    'administratorname': ('Ügyintéző', 'Administrator'),
    'sentbackforcorrection': ('Javításra visszaküldve', 'Returned for correction'),
    'legalremedy': ('Jogorvoslat', 'Appeal'),
    'description': ('Leírás', 'Description'),
    'comment': ('Megjegyzés', 'Comment'),
    'note': ('Megjegyzés', 'Note'),
    'filename': ('Fájlnév', 'File name'),
    'size': ('Méret', 'Size'),
    'filesize': ('Fájlméret', 'File size'),
    'documentname': ('Dokumentum neve', 'Document name'),
    'documenttype': ('Dokumentum típusa', 'Document type'),
    'documenttypename': ('Dokumentum típusa', 'Document type'),
    'documentnumber': ('Dokumentum száma', 'Document number'),
    'documentationname': ('Dokumentum neve', 'Document name'),
    'documentationtype': ('Dokumentum típusa', 'Document type'),
    'documentationuploaddate': ('Feltöltve', 'Uploaded'),
    'uploaddate': ('Feltöltve', 'Uploaded'),
    'createddate': ('Létrehozva', 'Created'),
    'createdate': ('Létrehozva', 'Created'),
    'date': ('Dátum', 'Date'),
    'registrationnumber': ('Iktatószám', 'Registration number'),
    'downloadcounter': ('Letöltések', 'Downloads'),
    'connectiontype': ('Kapcsolat típusa', 'Connection type'),
    'certificationstatus': ('Hitelesítés', 'Certification'),
    'subjectname': ('Tárgy neve', 'Subject name'),
    'subjectcode': ('Tárgykód', 'Subject code'),
    'coursecode': ('Kurzuskód', 'Course code'),
    'coursetypename': ('Kurzus típusa', 'Course type'),
    'termname': ('Félév', 'Term'),
    'semestername': ('Félév', 'Semester'),
    'questionnairename': ('Kérdőív', 'Questionnaire'),
    'fillstartdate': ('Kitöltés kezdete', 'Opens'),
    'fillenddate': ('Kitöltési határidő', 'Closes'),
    'fromdate': ('Kezdete', 'From'),
    'todate': ('Vége', 'Until'),
    'enddate': ('Vége', 'End'),
    'deadline': ('Határidő', 'Deadline'),
    'questioncount': ('Kérdések száma', 'Questions'),
    'isfilled': ('Kitöltve', 'Filled in'),
    'isfinished': ('Lezárva', 'Finished'),
    'isoptional': ('Választható', 'Optional'),
    'isrequired': ('Kötelező', 'Required'),
    'ismandatory': ('Kötelező', 'Mandatory'),
    'isanonymous': ('Névtelen', 'Anonymous'),
  };

  static String? labelForField(String key) {
    final flat = key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final hit = _fieldLabels[flat] ?? _fieldLabels[flat.replaceFirst(RegExp(r'^(is|has)'), '')];
    if (hit == null) return null;
    return _isHu ? hit.$1 : hit.$2;
  }

  static String _str(dynamic v) => v == null ? '' : v.toString().trim();

  static double _num(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.replaceAll(',', '.')) ?? 0.0;
    return 0.0;
  }

  static int _parseIso(dynamic v) {
    final raw = _str(v);
    if (raw.isEmpty) return 0;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.millisecondsSinceEpoch;
    final msMatch = RegExp(r'/Date\((-?\d+)').firstMatch(raw);
    if (msMatch != null) return int.tryParse(msMatch.group(1)!) ?? 0;
    return 0;
  }

  static String _formatValue(String key, dynamic raw) {
    if (raw == null) return '';
    if (raw is bool) {
      return raw ? (_isHu ? 'Igen' : 'Yes') : (_isHu ? 'Nem' : 'No');
    }
    final flat = key.toLowerCase();
    if (flat == 'size' || flat == 'filesize') {
      final sz = formatFileSize(raw);
      if (sz.isNotEmpty) return sz;
    }
    final s = _str(raw);
    if (s.isEmpty || s == 'null') return '';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}T').hasMatch(s)) {
      final dt = DateTime.tryParse(s);
      if (dt != null) {
        final local = dt.toLocal();
        return '${local.year}.${local.month.toString().padLeft(2, '0')}.${local.day.toString().padLeft(2, '0')}.';
      }
    }
    return s;
  }

  static List<DetailRow> _extractRows(dynamic obj) {
    if (obj is! Map) return const [];
    final rows = <DetailRow>[];
    for (final entry in obj.entries) {
      final key = entry.key.toString();
      final lower = key.toLowerCase();
      if (lower == 'id' ||
          (lower.endsWith('id') && labelForField(key) == null) ||
          lower.contains('guid') ||
          lower == 'image' ||
          lower == 'avatar') {
        continue;
      }
      if (entry.value is Map || entry.value is List) continue;
      final label = labelForField(key);
      if (label == null) continue;
      final val = _formatValue(key, entry.value);
      if (val.isEmpty) continue;
      rows.add(DetailRow(key: key, label: label, value: val));
    }
    return rows;
  }

  static List<Map<String, dynamic>> _listOfMaps(dynamic data) {
    if (data is List) {
      return data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  static List<NeptunListItem> _toItems(
    dynamic data, {
    required List<String> titleKeys,
    List<String> subtitleKeys = const ['subjectName', 'termName', 'typeName', 'documentTypeName', 'categoryName'],
    required List<String> dateKeys,
    required List<String> statusKeys,
    List<String> dropKeys = const [],
  }) {
    final items = _listOfMaps(data);
    final out = <NeptunListItem>[];
    for (int i = 0; i < items.length; i++) {
      final x = items[i];
      String pick(List<String> keys) {
        for (final k in keys) {
          final v = _str(x[k]);
          if (v.isNotEmpty) return v;
        }
        return '';
      }

      int dateMs = 0;
      for (final k in dateKeys) {
        final ms = _parseIso(x[k]);
        if (ms > 0) {
          dateMs = ms;
          break;
        }
      }

      final title = pick(titleKeys);
      final displayTitle = title.isEmpty ? '-' : title;
      final subtitle = pick(subtitleKeys);
      final status = pick(statusKeys);
      final rawId = pick(const [
        'id',
        'requestFormId',
        'requestFormTemplateId',
        'documentId',
        'documentationId',
        'questionnaireId',
      ]);
      final rows = _extractRows(x)
          .where((r) => r.value != displayTitle && !dropKeys.contains(r.key))
          .toList();
      out.add(NeptunListItem(
        id: '${rawId.isEmpty ? 'item' : rawId}-$i',
        title: displayTitle,
        subtitle: subtitle,
        dateMs: dateMs,
        status: status,
        rows: rows,
      ));
    }
    return out;
  }

  static Future<void> setServerLanguage(String langCode) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) return;
    if (!storage.DataCache.getIsModernApi()) return;
    if (!storage.DataCache.getHasNetwork()) return;
    final lcid = switch (langCode.toLowerCase()) {
      'hu' => 1038,
      'de' => 1031,
      _ => 1033,
    };
    await NeptunModernClient.postJson('SetLanguage', {'lcid': lcid});
  }

  static Future<StudentProfile?> getProfile({bool force = false}) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return _demoProfile(isSecondTraining: await TrainingSwitcher.isDemoSecondTraining());
    }
    // Earlier versions cached the profile here: move it, so it is still there offline.
    final prefs = await SharedPreferences.getInstance();
    final plain = prefs.getString(_profileCacheKey);
    if (plain != null) {
      if ((await storage.DataCache.readSecure(_profileCacheKey) ?? '').isEmpty) {
        await storage.DataCache.writeSecure(_profileCacheKey, plain);
      }
      await prefs.remove(_profileCacheKey);
    }
    if (!force && !storage.DataCache.getHasNetwork()) {
      final cached = await storage.DataCache.readSecure(_profileCacheKey);
      if (cached != null && cached.isNotEmpty) {
        try {
          return StudentProfile.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
        } catch (_) {}
      }
    }

    if (!storage.DataCache.getIsModernApi() || !storage.DataCache.getHasNetwork()) {
      final cached = await storage.DataCache.readSecure(_profileCacheKey);
      if (cached != null && cached.isNotEmpty) {
        try {
          return StudentProfile.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
        } catch (_) {}
      }
      return null;
    }

    final results = await Future.wait<dynamic>([
      NeptunModernClient.getData('PersonalData/GetGeneralUserData').catchError((_) => null),
      NeptunModernClient.getData('General/GetUserAvatar?imageSizeType=Normal').catchError((_) => null),
      NeptunModernClient.getData('PersonalData/GetStudentPersonalDocuments').catchError((_) => null),
      NeptunModernClient.getData('BankAccount/GetDefaultBankAccountNumber').catchError((_) => null),
    ]);

    final g = results[0];
    final avatarData = results[1];
    final docsData = results[2];
    final bankData = results[3];

    if (g == null && avatarData == null && docsData == null && bankData == null) {
      final cached = await storage.DataCache.readSecure(_profileCacheKey);
      if (cached != null && cached.isNotEmpty) {
        try {
          return StudentProfile.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
        } catch (_) {}
      }
      return null;
    }

    final username = storage.DataCache.getUsername() ?? '';
    // A request that failed keeps its part of the saved profile.
    StudentProfile? old;
    try {
      final cached = await storage.DataCache.readSecure(_profileCacheKey);
      if (cached != null && cached.isNotEmpty) {
        final parsed = StudentProfile.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
        if (parsed.code == username) old = parsed;
      }
    } catch (_) {}
    final gMap = g is Map ? Map<String, dynamic>.from(g) : const <String, dynamic>{};
    final combined = [_str(gMap['lastName']), _str(gMap['firstName'])].where((e) => e.isNotEmpty).join(' ');
    final name = _str(gMap['name']).isNotEmpty
        ? _str(gMap['name'])
        : (combined.isNotEmpty
            ? combined
            : (_str(gMap['birthName']).isNotEmpty ? _str(gMap['birthName']) : username));

    String? avatarBase64;
    if (avatarData is Map && _str(avatarData['image']).isNotEmpty) {
      avatarBase64 = _str(avatarData['image']);
    }

    final docs = <List<DetailRow>>[];
    if (docsData is Map) {
      for (final d in _listOfMaps(docsData['studentPersonalDocuments'])) {
        final rows = _extractRows(d);
        if (rows.isNotEmpty) docs.add(rows);
      }
    }

    String bankAccount = '';
    if (bankData is String) {
      bankAccount = bankData.trim();
    } else if (bankData is Map) {
      bankAccount = _str(bankData['bankAccountNumber']).isNotEmpty
          ? _str(bankData['bankAccountNumber'])
          : _str(bankData['accountNumber']);
    }

    final profile = StudentProfile(
      name: g == null ? old?.name ?? name : name,
      code: username,
      avatarBase64: avatarData == null ? old?.avatarBase64 : avatarBase64,
      rows: g == null ? old?.rows ?? const [] : _extractRows(gMap),
      documents: docsData == null ? old?.documents ?? const [] : docs,
      bankAccount: bankData == null ? old?.bankAccount ?? '' : bankAccount,
    );

    // ID, tax and bank numbers: kept with the credentials, not in plain preferences.
    await storage.DataCache.writeSecure(_profileCacheKey, jsonEncode(profile.toJson()));
    return profile;
  }

  static Future<CollectiveAccount?> getCollectiveAccount({bool force = false}) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return _demoCollectiveAccount(isSecondTraining: await TrainingSwitcher.isDemoSecondTraining());
    }
    final prefs = await SharedPreferences.getInstance();
    if ((!force && !storage.DataCache.getHasNetwork()) || !storage.DataCache.getIsModernApi()) {
      final cached = prefs.getString(_collectiveCacheKey);
      if (cached != null && cached.isNotEmpty) {
        try {
          return CollectiveAccount.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
        } catch (_) {}
      }
      if (!storage.DataCache.getIsModernApi()) return null;
    }

    final data = await NeptunModernClient.getData('FinancialDataDashboard/GetCollectiveInvoices');
    final items = _listOfMaps(data);
    if (items.isEmpty) {
      final cached = prefs.getString(_collectiveCacheKey);
      if (cached != null && cached.isNotEmpty) {
        try {
          return CollectiveAccount.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
        } catch (_) {}
      }
      return null;
    }
    final first = items.first;
    final account = CollectiveAccount(
      balance: _num(first['collectiveInvoiceBalance']),
      currency: _str(first['collectiveInvoiceCurrency']).isEmpty ? 'HUF' : _str(first['collectiveInvoiceCurrency']),
      bankAccount: _str(first['collectiveInvoiceBankAccount']),
    );
    await prefs.setString(_collectiveCacheKey, jsonEncode(account.toJson()));
    return account;
  }

  /// Returned, and told apart by identity, when the list could not be loaded and
  /// nothing was saved: that is not the same as having none.
  static final List<NeptunListItem> loadFailed = List.unmodifiable(const <NeptunListItem>[]);

  static Future<List<NeptunListItem>> _cachedListFetch({
    required String cacheKey,
    required String path,
    required bool force,
    required List<NeptunListItem> Function(dynamic data) parser,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    List<NeptunListItem> readCached() {
      final raw = prefs.getString(cacheKey);
      if (raw == null || raw.isEmpty) return loadFailed;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded
              .whereType<Map>()
              .map((e) => NeptunListItem.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      } catch (_) {}
      return const [];
    }

    if (!storage.DataCache.getIsModernApi()) return readCached();
    if (!force && !storage.DataCache.getHasNetwork()) return readCached();

    final data = await NeptunModernClient.getData(path);
    if (data == null) return readCached();
    final items = parser(data);
    await prefs.setString(cacheKey, jsonEncode(items.map((e) => e.toJson()).toList()));
    return items;
  }

  static Future<List<NeptunListItem>> getRequestTemplates({bool force = false}) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return _demoRequestTemplates(isSecondTraining: await TrainingSwitcher.isDemoSecondTraining());
    }
    return _cachedListFetch(
      cacheKey: 'ExtrasCache_req_templates',
      path: 'RequestForm/GetStudentRequestFormTemplates?$_pageParams&sortAndPage.templateName=asc',
      force: force,
      parser: (d) => _toItems(
        d,
        titleKeys: const ['templateName', 'name', 'requestFormName'],
        dateKeys: const ['validTo', 'availableTo', 'endDate'],
        statusKeys: const ['statusName', 'status'],
      ),
    );
  }

  static Future<List<NeptunListItem>> getSubmittedRequests({bool force = false}) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return _demoSubmittedRequests(isSecondTraining: await TrainingSwitcher.isDemoSecondTraining());
    }
    return _cachedListFetch(
      cacheKey: 'ExtrasCache_req_submitted',
      path: 'RequestForm/GetSubmittedRequestForms?$_pageParams&sortAndPage.submissionDate=desc',
      force: force,
      parser: (d) => _toItems(
        d,
        titleKeys: const ['templateName', 'requestFormName', 'name'],
        dateKeys: const ['submissionDate', 'createdDate', 'date'],
        statusKeys: const ['statusName', 'requestFormStatusName', 'status', 'state'],
      ),
    );
  }

  static Future<List<NeptunListItem>> getDocuments(DocumentKind kind, {bool force = false}) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return _demoDocuments(kind, isSecondTraining: await TrainingSwitcher.isDemoSecondTraining());
    }
    final path = switch (kind) {
      DocumentKind.official => 'DocumentContainer/GetDocumentsUploadedForStudent?$_pageParams',
      DocumentKind.uploaded => 'DocumentContainer/GetDocumentsUploadedByStudent?$_pageParams',
      DocumentKind.tr =>
        'DocumentContainer/GetTrDocuments?request.isOnlyCertificated=false&request.mustBeCertified=false&request.isOnlyLegalRemediableFilter=false&$_pageParams',
    };
    return _cachedListFetch(
      cacheKey: 'ExtrasCache_docs_${kind.name}',
      path: path,
      force: force,
      parser: (d) => _toItems(
        d,
        titleKeys: const ['documentationName', 'documentName', 'name', 'fileName', 'title'],
        subtitleKeys: const ['documentationType', 'documentTypeName', 'connectionType'],
        dateKeys: const ['documentationUploadDate', 'uploadDate', 'createdDate', 'date'],
        statusKeys: const ['statusName', 'uiDisplayStateText'],
        dropKeys: const ['uiDisplayStateText', 'documentationUploadDate', 'uploadDate'],
      ),
    );
  }

  static Future<List<NeptunListItem>> getQuestionnaires({required bool finished, bool force = false}) async {
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      return _demoQuestionnaires(finished, isSecondTraining: await TrainingSwitcher.isDemoSecondTraining());
    }
    final endpoint = finished ? 'Questionnaires/GetFinishedQuestionnaires' : 'Questionnaires/GetQuestionnaires';
    return _cachedListFetch(
      cacheKey: 'ExtrasCache_q_${finished ? "done" : "open"}',
      path: '$endpoint?firstRow=0&lastRow=100',
      force: force,
      parser: (d) {
        final raw = d is List ? d : (d is Map ? (d['questionnaires'] ?? d['gridData']) : null);
        return _toItems(
          raw,
          titleKeys: const ['title', 'questionnaireName', 'name', 'subjectName'],
          subtitleKeys: const ['courseCode', 'courseTypeName', 'subjectName', 'termName'],
          dateKeys: const ['toDate', 'endDate', 'fillEndDate', 'deadline'],
          statusKeys: const ['statusName', 'status'],
        );
      },
    );
  }

  // ---- Demo fixtures -------------------------------------------------------------------

  static StudentProfile _demoProfile({bool isSecondTraining = false}) => StudentProfile(
        name: _isHu ? 'Minta Hallgató' : 'Demo Student',
        code: 'DEMO01',
        avatarBase64: null,
        bankAccount: '11773000-12345678-00000000',
        rows: [
          DetailRow(key: 'name', label: _isHu ? 'Név' : 'Name', value: _isHu ? 'Minta Hallgató' : 'Demo Student'),
          DetailRow(key: 'neptunCode', label: _isHu ? 'Neptun-kód' : 'Neptun code', value: 'DEMO01'),
          DetailRow(key: 'email', label: _isHu ? 'E-mail' : 'Email', value: 'demo.hallgato@nhnk.hu'),
          DetailRow(
            key: 'trainingName',
            label: _isHu ? 'Képzés' : 'Program',
            value: isSecondTraining
                ? (_isHu ? 'Mérnökinformatikus MSc (Levelező)' : 'Computer Engineering MSc (Part-time)')
                : (_isHu ? 'Programtervező informatikus BSc (Nappali)' : 'Computer Science BSc (Full-time)'),
          ),
          DetailRow(
            key: 'financing',
            label: _isHu ? 'Finanszírozás' : 'Financing',
            value: isSecondTraining
                ? (_isHu ? 'Önköltséges' : 'Self-funded')
                : (_isHu ? 'Állami ösztöndíjas' : 'State scholarship'),
          ),
        ],
        documents: [
          [
            DetailRow(
              key: 'documentType',
              label: _isHu ? 'Dokumentum típusa' : 'Document type',
              value: _isHu ? 'Diákigazolvány' : 'Student ID',
            ),
            DetailRow(
              key: 'documentNumber',
              label: _isHu ? 'Dokumentum száma' : 'Document number',
              value: 'NEPTUN-DEMO-2026',
            ),
            DetailRow(
              key: 'validTo',
              label: _isHu ? 'Érvényes eddig' : 'Valid until',
              value: '2027.10.31.',
            ),
          ],
        ],
      );

  static CollectiveAccount _demoCollectiveAccount({bool isSecondTraining = false}) => CollectiveAccount(
        balance: isSecondTraining ? 48000 : 12500,
        currency: 'HUF',
        bankAccount: '10032000-01426768-00000000',
      );

  static List<NeptunListItem> _demoRequestTemplates({bool isSecondTraining = false}) {
    final futureMs = DateTime.now().add(const Duration(days: 20)).millisecondsSinceEpoch;
    return [
      NeptunListItem(
        id: isSecondTraining ? 'demo-msc-tpl-1' : 'demo-tpl-1',
        title: isSecondTraining
            ? (_isHu ? 'Szakdolgozati témabejelentő kérelem' : 'Thesis topic registration request')
            : (_isHu ? 'Hallgatói jogviszony-igazolás igénylése' : 'Enrollment certificate request'),
        subtitle: _isHu ? 'Tanulmányi osztály' : 'Registrar',
        dateMs: futureMs,
        status: _isHu ? 'Elérhető' : 'Available',
        rows: [
          DetailRow(
            key: 'description',
            label: _isHu ? 'Leírás' : 'Description',
            value: isSecondTraining
                ? (_isHu ? 'MSc záróvizsga-téma és konzulens jóváhagyása.' : 'MSc thesis topic and supervisor approval.')
                : (_isHu ? 'Hivatalos aktív jogviszony-igazolás kiállítása.' : 'Official active student status certificate.'),
          ),
        ],
      ),
      NeptunListItem(
        id: 'demo-tpl-2',
        title: _isHu ? 'Méltányossági kérelem' : 'Equity request',
        subtitle: _isHu ? 'Dékáni hivatal' : "Dean's office",
        dateMs: futureMs,
        status: _isHu ? 'Elérhető' : 'Available',
        rows: const [],
      ),
    ];
  }

  static List<NeptunListItem> _demoSubmittedRequests({bool isSecondTraining = false}) {
    final pastMs = DateTime.now().subtract(const Duration(days: 12)).millisecondsSinceEpoch;
    return [
      NeptunListItem(
        id: isSecondTraining ? 'demo-msc-sub-1' : 'demo-sub-1',
        title: isSecondTraining
            ? (_isHu ? 'Részletfizetési kérelem (MSc)' : 'Tuition installment request (MSc)')
            : (_isHu ? 'Kreditátviteli kérelem' : 'Credit transfer request'),
        subtitle: isSecondTraining ? '2026/27/1' : '2025/26/2',
        dateMs: pastMs,
        status: _isHu ? 'Elfogadva' : 'Approved',
        rows: [
          DetailRow(
            key: 'decision',
            label: _isHu ? 'Döntés' : 'Decision',
            value: _isHu ? 'Elfogadva' : 'Approved',
          ),
        ],
      ),
    ];
  }

  static List<NeptunListItem> _demoDocuments(DocumentKind kind, {bool isSecondTraining = false}) {
    final ms = DateTime.now().subtract(const Duration(days: 7)).millisecondsSinceEpoch;
    return switch (kind) {
      DocumentKind.official => [
          NeptunListItem(
            id: isSecondTraining ? 'demo-msc-doc-off-1' : 'demo-doc-off-1',
            title: isSecondTraining
                ? (_isHu ? 'MSc_Hetvegi_laborbelepo_2026.pdf' : 'MSc_Weekend_Lab_Pass_2026.pdf')
                : (_isHu ? 'Jogviszony_igazolas_2026.pdf' : 'Student_Status_2026.pdf'),
            subtitle: _isHu ? 'Hivatalos igazolás' : 'Official certificate',
            dateMs: ms,
            status: _isHu ? 'Hitelesített' : 'Certified',
            rows: [
              DetailRow(key: 'size', label: _isHu ? 'Méret' : 'Size', value: '142 KB'),
            ],
          ),
        ],
      DocumentKind.uploaded => [
          NeptunListItem(
            id: 'demo-doc-up-1',
            title: _isHu ? 'Diakmunka_igazolas.pdf' : 'Internship_Verification.pdf',
            subtitle: _isHu ? 'Feltöltött melléklet' : 'Uploaded attachment',
            dateMs: ms,
            status: _isHu ? 'Befogadva' : 'Accepted',
            rows: [
              DetailRow(key: 'size', label: _isHu ? 'Méret' : 'Size', value: '310 KB'),
            ],
          ),
        ],
      DocumentKind.tr => [
          NeptunListItem(
            id: 'demo-doc-tr-1',
            title: _isHu ? 'Tanulmányi határozat #2026-41' : 'Academic Resolution #2026-41',
            subtitle: _isHu ? 'TR dokumentum' : 'TR document',
            dateMs: ms,
            status: _isHu ? 'Kézbesítve' : 'Delivered',
            rows: [
              DetailRow(key: 'registrationNumber', label: _isHu ? 'Iktatószám' : 'Registration number', value: 'TR-2026-41'),
            ],
          ),
        ],
    };
  }

  static List<NeptunListItem> _demoQuestionnaires(bool finished, {bool isSecondTraining = false}) {
    final ms = DateTime.now().add(Duration(days: finished ? -10 : 14)).millisecondsSinceEpoch;
    if (finished) {
      return [
        NeptunListItem(
          id: 'demo-q-done-1',
          title: _isHu ? 'Oktatói munka hallgatói véleményezése' : 'Course & lecturer evaluation',
          subtitle: '2025/26/2',
          dateMs: ms,
          status: _isHu ? 'Kitöltve' : 'Completed',
          rows: const [],
        ),
      ];
    }
    return [
      NeptunListItem(
        id: isSecondTraining ? 'demo-msc-q-open-1' : 'demo-q-open-1',
        title: isSecondTraining
            ? (_isHu ? 'Levelező képzési elégedettségi felmérés' : 'Part-time MSc program survey')
            : (_isHu ? 'Hallgatói elégedettségi felmérés' : 'Student satisfaction survey'),
        subtitle: '2026/27/1',
        dateMs: ms,
        status: _isHu ? 'Kitöltendő' : 'To fill',
        rows: [
          DetailRow(
            key: 'isAnonymous',
            label: _isHu ? 'Névtelen' : 'Anonymous',
            value: _isHu ? 'Igen' : 'Yes',
          ),
        ],
      ),
    ];
  }
}
