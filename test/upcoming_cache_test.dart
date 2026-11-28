import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';

CalendarEntry _restore(String line) =>
    CalendarEntry('0', '0', 'NULL', 'NULL', false).fillWithExisting(line);

void main() {
  // The Upcoming cache is persisted with the same newline format the weekly calendar
  // cache already uses, so the round trip has to hold for the entries it stores.
  test('an exam survives the cache round trip', () {
    final entry = CalendarEntry.fromModern(
      startEpoch: 1735689600000,
      endEpoch: 1735693200000,
      location: 'B-201',
      title: 'Analizis 1',
      eventType: 1,
      subjectCode: 'IPM-ANAL1',
      teacher: 'Dr Teszt Elek',
      classInstanceId: 'abc-123',
      taskId: null,
    );

    final restored = _restore(entry.toString());

    expect(restored.startEpoch, entry.startEpoch);
    expect(restored.endEpoch, entry.endEpoch);
    expect(restored.location, entry.location);
    expect(restored.title, entry.title);
    expect(restored.eventType, entry.eventType);
    expect(restored.subjectCode, entry.subjectCode);
    expect(restored.teacher, entry.teacher);
    expect(restored.classInstanceId, 'abc-123');
    expect(restored.taskId, isNull);
    expect(restored.isExam, isTrue);
  });

  test('a task keeps its task id and stays a task', () {
    final entry = CalendarEntry.fromModern(
      startEpoch: 1735689600000,
      endEpoch: 1735689600000,
      location: '',
      title: 'Beadando',
      eventType: 2,
      subjectCode: 'IPM-PROG',
      teacher: '-',
      classInstanceId: null,
      taskId: 'task-9',
    );

    final restored = _restore(entry.toString());

    expect(restored.taskId, 'task-9');
    expect(restored.classInstanceId, isNull);
    expect(restored.isTask, isTrue);
    expect(restored.isExam, isFalse);
  });

  test('a truncated cache line is left alone instead of throwing', () {
    final restored = _restore('123\n456');
    expect(restored.title, 'NULL');
  });

  test('newlines in calendar, subject, cashin, or period fields do not corrupt cache serialization', () {
    final cal = CalendarEntry.fromModern(
      startEpoch: 1735689600000,
      endEpoch: 1735693200000,
      location: 'B-201\n2. emelet',
      title: 'Analízis I.\r\nElőadás',
      eventType: 1,
      subjectCode: 'IPM-ANAL1',
      teacher: 'Dr. Teszt\nElek',
      classInstanceId: 'abc-123',
      taskId: 'task-1',
    );
    final restoredCal = _restore(cal.toString());
    expect(restoredCal.location, 'B-201 2. emelet');
    expect(restoredCal.title, 'Analízis I. Előadás');
    expect(restoredCal.teacher, 'Dr. Teszt Elek');
    expect(restoredCal.classInstanceId, 'abc-123');
    expect(restoredCal.taskId, 'task-1');

    final cashin = CashinEntry(5000, 1735689600000, 'Első sor\nMásodik sor', 'id-1', 'aktív');
    final restoredCashin = CashinEntry(0, 0, '', '', '').fillWithExisting(cashin.toString());
    expect(restoredCashin.ammount, 5000);
    expect(restoredCashin.comment, 'Első sor Második sor');
    expect(restoredCashin.ID, 'id-1');
    expect(restoredCashin.status, 'aktív');
  });
}
