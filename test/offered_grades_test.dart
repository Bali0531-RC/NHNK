import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/offered_grades.dart';

void main() {
  test('empty and null payloads give an empty list', () {
    expect(OfferedGrades.parse(null), isEmpty);
    expect(OfferedGrades.parse([]), isEmpty);
    expect(OfferedGrades.parse({'items': []}), isEmpty);
  });

  test('plausible shape with id, name, code, grade, ISO deadline', () {
    final r = OfferedGrades.parse([
      {
        'id': 77,
        'subjectName': 'Diszkrét matematika',
        'subjectCode': 'IB101',
        'offeredGrade': 4,
        'deadline': '2027-01-10T23:59:00',
      }
    ]);
    expect(r, hasLength(1));
    expect(r.first.id, '77');
    expect(r.first.subjectName, 'Diszkrét matematika');
    expect(r.first.subjectCode, 'IB101');
    expect(r.first.grade, '4');
    expect(r.first.deadline!.month, 1);
    expect(r.first.deadline!.day, 10);
  });

  test('alternative keys, wrapped list, epoch deadline, synthesized id', () {
    final r = OfferedGrades.parse({
      'gridData': [
        {'title': 'Analízis', 'code': 'AN1', 'gradeValue': '5', 'validTo': 1799000000000}
      ]
    });
    expect(r.single.subjectName, 'Analízis');
    expect(r.single.id, 'AN1|5');
    expect(r.single.deadline, isNotNull);
  });

  test('unknown shapes do not crash and fall back to raw text', () {
    final r = OfferedGrades.parse([
      {'foo': 'bar'},
      'plain text',
      42,
      {},
      null,
    ]);
    expect(r, hasLength(3));
    expect(r[0].subjectName, contains('foo'));
    expect(r[1].subjectName, 'plain text');
    expect(OfferedGrades.parse('garbage'), isEmpty);
  });

  test('message is localized', () {
    final g = OfferedGrades.parse([
      {
        'subjectName': 'Diszkrét matematika',
        'grade': 4,
        'deadline': '2027-01-10T12:00:00',
      }
    ]).single;
    expect(OfferedGrades.formatMessage(g, hu: true),
        'Megajánlott jegy: 4 – Diszkrét matematika (elfogadás: jan. 10-ig)');
    expect(OfferedGrades.formatMessage(g, hu: false),
        'Offered grade: 4 – Diszkrét matematika (accept by Jan 10)');
  });

  test('first run seeds silently, later runs report only new grades, not new ids', () {
    final a = OfferedGrades.parse([{'id': 1, 'subjectCode': 'A', 'grade': 4}]);
    // The next sign-in: the same offer under another id, and one more.
    final b = OfferedGrades.parse([
      {'id': 7, 'subjectCode': 'A', 'grade': 4},
      {'id': 8, 'subjectCode': 'B', 'grade': 5},
    ]);
    expect(OfferedGrades.findNew(null, b), isEmpty);
    expect(OfferedGrades.findNew(a.map(OfferedGrades.seenKey).toSet(), b).single.subjectCode, 'B');
  });

  test('json round trip for the cache', () {
    final g = OfferedGrades.demo().single;
    final back = OfferedGrade.fromJson(g.toJson());
    expect(back.id, g.id);
    expect(back.grade, '4');
    expect(back.deadline!.millisecondsSinceEpoch, g.deadline!.millisecondsSinceEpoch);
  });

  test('reads the offered-grade field names seen in a Neptun web bundle', () {
    final parsed = OfferedGrades.parse([
      {
        'indexLineEntryId': 'a1b2c3',
        'subjectName': 'Diszkrét matematika',
        'subjectCode': 'VEMIMAB244DI',
        'result': 'Jó (4)',
        'tutor': 'Dr. Példa Péter',
        'resultDate': '2026-12-10T10:00:00',
        'term': '2026/27/1',
      }
    ]);
    expect(parsed, hasLength(1));
    expect(parsed.single.id, 'a1b2c3');
    expect(parsed.single.grade, 'Jó (4)');
    expect(parsed.single.subjectCode, 'VEMIMAB244DI');
    // The offer date is not an acceptance deadline.
    expect(parsed.single.deadline, isNull);
    expect(OfferedGrades.formatMessage(parsed.single, hu: true),
        'Megajánlott jegy: Jó (4) – Diszkrét matematika');
  });
}
