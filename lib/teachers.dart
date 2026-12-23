import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'API/api_coms.dart' as api;
import 'Misc/text_search.dart';
import 'storage.dart';

class TeacherContact {
  final String id;
  final String name;
  final String? email;
  final String? phone;
  final String? office;
  final String notes;
  final List<String> subjects;
  final bool isCustom;

  const TeacherContact({
    required this.id,
    required this.name,
    this.email,
    this.phone,
    this.office,
    this.notes = '',
    this.subjects = const [],
    this.isCustom = false,
  });

  TeacherContact copyWith({
    String? id,
    String? name,
    String? email,
    String? phone,
    String? office,
    String? notes,
    List<String>? subjects,
    bool? isCustom,
  }) {
    return TeacherContact(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      office: office ?? this.office,
      notes: notes ?? this.notes,
      subjects: subjects ?? this.subjects,
      isCustom: isCustom ?? this.isCustom,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'phone': phone,
        'office': office,
        'notes': notes,
        'subjects': subjects,
        'isCustom': isCustom,
      };

  factory TeacherContact.fromJson(Map<String, dynamic> json) => TeacherContact(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        email: _nonEmpty(json['email']?.toString()),
        phone: _nonEmpty(json['phone']?.toString()),
        office: _nonEmpty(json['office']?.toString()),
        notes: (json['notes'] ?? '').toString(),
        subjects: (json['subjects'] as List<dynamic>? ?? [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        isCustom: json['isCustom'] as bool? ?? false,
      );

  static String? _nonEmpty(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

class TeachersDirectory {
  static const String prefsKey = 'TeachersDirectory_v1';
  static List<TeacherContact> _saved = [];

  static final RegExp _leadingTitles =
      RegExp(r'^(?:(?:dr|prof|habil|phd)\.?\s+)+', caseSensitive: false);
  static final RegExp _trailingTitles =
      RegExp(r',?\s+(?:phd|dsc|csc|habil)\.?$', caseSensitive: false);

  /// "Dr. Szabó Béla PhD" -> "Szabó Béla", for initials and sorting.
  static String withoutTitles(String name) {
    var out = name.trim().replaceFirst(_leadingTitles, '');
    while (_trailingTitles.hasMatch(out)) {
      out = out.replaceFirst(_trailingTitles, '');
    }
    return out.trim().isEmpty ? name.trim() : out.trim();
  }

  /// Lower case without Hungarian accents, so "szabo" finds "Szabó".
  static String fold(String text) => TextSearch.fold(text);

  /// The number to dial: an extension after "/", "(" or "mellék" is not part of it
  /// ("+36 1 372-2500 / 8405" dials +3613722500, not +36137225008405).
  static String dialable(String phone) {
    final main = phone.split(RegExp(r'[/(,;]|mell[ée]k|bels[őo]', caseSensitive: false)).first;
    return main.replaceAll(RegExp(r'[^0-9+]'), '');
  }

  static String normalizeKey(String name) {
    return name
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[^a-z0-9áéíóöőúüű]'), '');
  }

  static bool isValidTeacherName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return lower != '-' &&
        lower != 'null' &&
        lower != 'nincs megadva' &&
        lower != 'ismeretlen' &&
        lower != 'nem támogatott' &&
        lower != 'nincs tanár' &&
        lower != 'offline mód' &&
        lower != 'hiba a betöltésnél';
  }

  static String _cleanSubjectTitle(String raw) {
    var out = raw.trim();
    final paren = out.indexOf('(');
    if (paren > 0) {
      out = out.substring(0, paren).trim();
    }
    return out;
  }

  static Future<List<TeacherContact>> loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) {
      _saved = [];
      return List.unmodifiable(_saved);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _saved = decoded
            .whereType<Map>()
            .map((e) => TeacherContact.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.id.isNotEmpty && e.name.trim().isNotEmpty)
            .toList();
      }
    } catch (_) {
      _saved = [];
    }
    return List.unmodifiable(_saved);
  }

  static Future<void> _persist() async {
    final encoded = jsonEncode(_saved.map((e) => e.toJson()).toList());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, encoded);
  }

  /// [adding] is the "new teacher" form: a name already listed gains what was
  /// filled in, and keeps the rest.
  static Future<void> save(TeacherContact contact, {bool adding = false}) =>
      _serialized(() => _save(contact, adding));

  static Future<void> _save(TeacherContact contact, bool adding) async {
    await loadSaved();
    final key = normalizeKey(contact.name);
    bool sameName(TeacherContact e) => key.isNotEmpty && normalizeKey(e.name) == key;
    // The entry being edited first: renaming it to a listed name must not
    // overwrite that other one.
    var idx = _saved.indexWhere((e) => e.id == contact.id);
    if (idx < 0) idx = _saved.indexWhere(sameName);
    if (idx >= 0 && !adding) {
      // The two are now one: keep what only the other one had.
      final twin = _saved.where((e) => e.id != _saved[idx].id && sameName(e)).firstOrNull;
      if (twin != null) {
        String? or(String? a, String? b) => (a == null || a.isEmpty) ? b : a;
        contact = contact.copyWith(
          email: or(contact.email, twin.email),
          phone: or(contact.phone, twin.phone),
          office: or(contact.office, twin.office),
          notes: or(contact.notes, twin.notes),
        );
        final keptId = _saved[idx].id;
        _saved.removeWhere((e) => e.id == twin.id);
        idx = _saved.indexWhere((e) => e.id == keptId);
      }
    }
    if (idx >= 0) {
      final old = _saved[idx];
      _saved[idx] = adding
          ? old.copyWith(
              email: contact.email,
              phone: contact.phone,
              office: contact.office,
              notes: contact.notes.isEmpty ? null : contact.notes,
            )
          : contact;
    } else {
      _saved.add(contact);
    }
    await _persist();
  }

  static Future<void> delete(String id) => _serialized(() => _delete(id));

  static Future<void> _delete(String id) async {
    await loadSaved();
    _saved.removeWhere((e) => e.id == id);
    await _persist();
  }

  /// Saves and syncs share [_saved] and each reloads it before writing, so they run one
  /// at a time: a timetable sync landing while the user saves an email would otherwise
  /// write back the list it loaded before the edit.
  static Future<void> _queue = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final run = _queue.then((_) => action());
    _queue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// Merges teachers discovered from Neptun calendar entries into persisted storage
  /// right after login/refresh so cards are ready in the Teachers tab immediately,
  /// without overwriting any email, phone, office, or notes already saved by the student.
  ///
  /// Never throws: it runs inside timetable loading, which must not fail because of it.
  static Future<void> syncFromEntries(List<api.CalendarEntry> entries) async {
    try {
      await _serialized(() => _syncFromEntries(List.of(entries)));
    } catch (_) {}
  }

  static Future<void> _syncFromEntries(List<api.CalendarEntry> entries) async {
    if (DataCache.getIsDemoAccount() ?? false) return;
    final discovered = extractFromEntries(entries);
    if (discovered.isEmpty) return;

    await loadSaved();
    var changed = false;
    for (final incoming in discovered) {
      final key = normalizeKey(incoming.name);
      if (key.isEmpty) continue;
      final idx = _saved.indexWhere((e) => normalizeKey(e.name) == key);
      if (idx < 0) {
        _saved.add(incoming);
        changed = true;
      } else {
        final existing = _saved[idx];
        final combinedSubjects = <String>{...existing.subjects, ...incoming.subjects}.toList()..sort();
        if (combinedSubjects.length != existing.subjects.length) {
          _saved[idx] = existing.copyWith(subjects: combinedSubjects);
          changed = true;
        }
      }
    }
    if (changed) {
      await _persist();
    }
  }

  /// Extracts unique teachers and their subjects from timetable entries.
  static List<TeacherContact> extractFromEntries(List<api.CalendarEntry> entries) {
    final byKey = <String, TeacherContact>{};
    final subjectSets = <String, Set<String>>{};

    for (final entry in entries) {
      // Some courses list multiple teachers separated by commas or semicolons.
      final parts = entry.teacher.split(RegExp(r'[,;]'));
      final subject = _cleanSubjectTitle(entry.title);
      for (final rawName in parts) {
        final name = rawName.trim();
        if (!isValidTeacherName(name)) continue;
        final key = normalizeKey(name);
        if (key.isEmpty) continue;
        subjectSets.putIfAbsent(key, () => <String>{});
        if (subject.isNotEmpty) {
          subjectSets[key]!.add(subject);
        }
        byKey.putIfAbsent(
          key,
          () => TeacherContact(
            id: 'teacher_$key',
            name: name,
          ),
        );
      }
    }

    return byKey.entries
        .map((e) => e.value.copyWith(
              subjects: (subjectSets[e.key]?.toList() ?? const <String>[])..sort(),
            ))
        .toList()
      ..sort((a, b) => fold(withoutTitles(a.name)).compareTo(fold(withoutTitles(b.name))));
  }

  /// Realistic demo teacher contacts matching the demo timetable.
  static List<TeacherContact> demoTeachers() {
    return const [
      TeacherContact(
        id: 'demo_szabo_bela',
        name: 'Dr. Szabó Béla',
        email: 'szabo.bela@inf.nhnk.hu',
        phone: '+36 1 372-2500 / 8102',
        office: 'É-2.412',
        notes: 'Fogadóóra: Kedd 13:00–14:30',
        subjects: ['Diszkrét matematika'],
      ),
      TeacherContact(
        id: 'demo_varga_zsolt',
        name: 'Dr. Varga Zsolt',
        email: 'varga.zsolt@inf.nhnk.hu',
        phone: '+36 1 372-2500 / 8214',
        office: 'D-0.822',
        notes: 'Fogadóóra: Szerda 14:00–15:30',
        subjects: ['Számítógép-architektúrák'],
      ),
      TeacherContact(
        id: 'demo_kovacs_eszter',
        name: 'Dr. Kovács Eszter',
        email: 'kovacs.eszter@inf.nhnk.hu',
        phone: '+36 1 372-2500 / 8340',
        office: 'É-2.618',
        notes: 'Fogadóóra: Csütörtök 10:00–11:30',
        subjects: ['Adatbázisok', 'Szoftvertechnológia'],
      ),
      TeacherContact(
        id: 'demo_horvath_gabor',
        name: 'Dr. Horváth Gábor',
        email: 'horvath.gabor@inf.nhnk.hu',
        phone: '+36 1 372-2500 / 8405',
        office: 'D-2.104',
        notes: 'Fogadóóra: Hétfő 15:00–16:00',
        subjects: ['Analízis I.', 'Algoritmusok és adatszerkezetek'],
      ),
    ];
  }

  /// Loads merged teachers from demo data (in demo mode) or cached/live timetable
  /// entries, combined with any student-saved contact info (email, phone, office, notes).
  static Future<List<TeacherContact>> loadAll({bool force = false}) async {
    final saved = await loadSaved();
    final discovered = <TeacherContact>[];

    if (DataCache.getIsDemoAccount() ?? false) {
      discovered.addAll(demoTeachers());
    } else {
      final entries = <api.CalendarEntry>[];
      try {
        final len = await getInt('CachedCalendarLength') ?? 0;
        for (int i = 0; i < len; i++) {
          final rawEntry = await getString('CachedCalendar_$i');
          if (rawEntry != null && rawEntry.isNotEmpty) {
            entries.add(api.CalendarEntry('0', '0', 'NULL', 'NULL', false).fillWithExisting(rawEntry));
          }
        }
      } catch (_) {}
      try {
        entries.addAll(await api.CalendarRequest.fetchUpcoming(force: force));
      } catch (_) {}
      discovered.addAll(extractFromEntries(entries));
    }

    final merged = <String, TeacherContact>{};
    for (final teacher in discovered) {
      final key = normalizeKey(teacher.name);
      if (key.isEmpty) continue;
      merged[key] = teacher;
    }

    for (final override in saved) {
      final key = normalizeKey(override.name);
      if (key.isEmpty) continue;
      final existing = merged[key];
      if (existing == null) {
        merged[key] = override;
      } else {
        final combinedSubjects = <String>{...existing.subjects, ...override.subjects}.toList()..sort();
        merged[key] = existing.copyWith(
          id: override.id,
          name: override.name,
          email: override.email ?? existing.email,
          phone: override.phone ?? existing.phone,
          office: override.office ?? existing.office,
          notes: override.notes.isNotEmpty ? override.notes : existing.notes,
          subjects: combinedSubjects,
          isCustom: override.isCustom,
        );
      }
    }

    final list = merged.values.toList()
      ..sort((a, b) => fold(withoutTitles(a.name)).compareTo(fold(withoutTitles(b.name))));
    return list;
  }

  static void resetForTest() {
    _saved = [];
  }
}
