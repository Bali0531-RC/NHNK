import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/live_class.dart';

CalendarEntry _entry(
  DateTime start,
  DateTime end, {
  String title = 'Analízis I',
  String location = 'QBF13',
  int eventType = 0,
  String? classInstanceId,
}) {
  return CalendarEntry.fromModern(
    startEpoch: start.millisecondsSinceEpoch,
    endEpoch: end.millisecondsSinceEpoch,
    location: location,
    title: title,
    eventType: eventType,
    subjectCode: 'TEST101',
    teacher: 'Teszt Tanár',
    classInstanceId: classInstanceId,
  );
}

List<LiveClassSlot> _slots(List<CalendarEntry> entries, DateTime now,
        {String? Function(CalendarEntry)? roomFor}) =>
    LiveClass.computeSlots(
      entries,
      now: now,
      isHidden: (e) => e.title == 'Rejtett',
      effectiveEndMs: (e) => e.endEpoch,
      roomFor: roomFor,
    );

void main() {
  final day = DateTime(2026, 12, 14); // a Monday
  DateTime at(int h, [int m = 0]) => day.add(Duration(hours: h, minutes: m));

  final week = [
    _entry(at(8), at(9, 30), title: 'Programozás', location: 'A.101'),
    _entry(at(10), at(11, 30), title: 'Fizika', location: 'NULL'),
    _entry(at(10), at(11, 30), title: 'Fizika', location: 'NULL'), // duplicate
    _entry(at(12), at(13, 30), title: 'Analízis', location: 'A.105'),
    _entry(at(12), at(13), title: 'Rejtett'), // hidden
    _entry(at(14), at(14), title: 'Beadandó', eventType: 2), // task
    _entry(at(16), at(18), title: 'Vizsga', location: 'Aula', eventType: 1),
    _entry(day.add(const Duration(days: 1, hours: 8)),
        day.add(const Duration(days: 1, hours: 10)),
        title: 'Holnapi óra'),
    _entry(day.add(const Duration(days: 10, hours: 8)),
        day.add(const Duration(days: 10, hours: 10)),
        title: 'Túl messze'),
  ];

  test('computeSlots drops past, hidden, tasks, duplicates and far-off classes', () {
    final slots = _slots(week, at(9));
    expect(slots.map((s) => s.title), [
      'Programozás',
      'Fizika',
      'Analízis',
      'Vizsga',
      'Holnapi óra',
    ]);
    expect(slots.first.start, at(8).millisecondsSinceEpoch);
    expect(slots.first.end, at(9, 30).millisecondsSinceEpoch);
    // "NULL" rooms are blanked so the native side never prints them.
    expect(slots[1].room, '');
  });

  test('computeSlots prefers the cached room and honours custom end times', () {
    final entries = [
      _entry(at(10), at(11, 30), title: 'Fizika', classInstanceId: 'c1'),
      _entry(at(12), at(13, 30), title: 'Analízis', location: 'A.105', classInstanceId: 'c2'),
    ];
    final slots = LiveClass.computeSlots(
      entries,
      now: at(9),
      isHidden: (_) => false,
      effectiveEndMs: (e) => e.title == 'Fizika' ? at(11).millisecondsSinceEpoch : e.endEpoch,
      roomFor: (e) => e.classInstanceId == 'c1' ? 'F.III.01' : 'Nincs terem',
    );
    expect(slots[0].room, 'F.III.01');
    expect(slots[0].end, at(11).millisecondsSinceEpoch);
    expect(slots[1].room, 'A.105');
  });

  test('current shows a class from 10 minutes before its start until its end', () {
    final slots = _slots(week, at(7));
    expect(LiveClass.current(slots, at(7, 49)), isNull);
    expect(LiveClass.current(slots, at(7, 50))?.title, 'Programozás');
    expect(LiveClass.current(slots, at(9, 29))?.title, 'Programozás');
    expect(LiveClass.current(slots, at(9, 30)), isNull);
    expect(LiveClass.current(slots, at(9, 50))?.title, 'Fizika');
    // After the last class of the day there is nothing until tomorrow's lead time.
    expect(LiveClass.current(slots, at(18)), isNull);
    expect(LiveClass.current(slots, at(23, 59)), isNull);
  });

  test('upcoming is the running class, else the next one, across days', () {
    final slots = _slots(week, at(7));
    expect(LiveClass.upcoming(slots, at(8, 30))?.title, 'Programozás');
    expect(LiveClass.upcoming(slots, at(9, 45))?.title, 'Fizika');
    expect(LiveClass.upcoming(slots, at(19))?.title, 'Holnapi óra');
    expect(LiveClass.upcoming(slots, day.add(const Duration(days: 2))), isNull);
  });

  test('nextSameDay gives the following class and stops at the day boundary', () {
    final slots = _slots(week, at(7));
    final prog = slots.firstWhere((s) => s.title == 'Programozás');
    final vizsga = slots.firstWhere((s) => s.title == 'Vizsga');
    expect(LiveClass.nextSameDay(slots, prog)?.title, 'Fizika');
    expect(LiveClass.nextSameDay(slots, vizsga), isNull);
  });

  test('nextSameDay skips a class nested inside the shown one', () {
    final slots = _slots([
      _entry(at(8), at(12), title: 'Labor'),
      _entry(at(9), at(10), title: 'Bent'),
      _entry(at(13), at(14), title: 'Utána', location: 'B.2'),
    ], at(7));
    expect(LiveClass.nextSameDay(slots, slots.first)?.title, 'Utána');
  });

  test('payload carries the flags, account and classes in the native shape', () {
    final slots = _slots(week, at(9));
    final payload = LiveClass.buildPayload(
      slots: slots,
      notification: true,
      tile: false,
      language: 'hu',
      account: 'ABC123',
      institution: 'https://neptun.example.hu',
      writtenAt: at(9),
    );
    final decoded = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
    expect(decoded['v'], 1);
    expect(decoded['notification'], true);
    expect(decoded['tile'], false);
    expect(decoded['language'], 'hu');
    expect(decoded['account'], 'ABC123');
    expect(decoded['institution'], 'https://neptun.example.hu');
    expect(decoded['leadMinutes'], 10);
    expect(decoded['writtenAt'], at(9).millisecondsSinceEpoch);
    final classes = decoded['classes'] as List;
    expect(classes.length, 5);
    expect(classes.first, {
      'start': at(8).millisecondsSinceEpoch,
      'end': at(9, 30).millisecondsSinceEpoch,
      'title': 'Programozás',
      'room': 'A.101',
    });
  });

  test('payload has no classes when both features are off', () {
    final payload = LiveClass.buildPayload(
      slots: _slots(week, at(9)),
      notification: false,
      tile: false,
      language: 'en',
      account: 'ABC123',
      institution: 'x',
      writtenAt: at(9),
    );
    expect(payload['classes'], isEmpty);
    expect(payload['notification'], false);
    expect(payload['tile'], false);
  });
}
