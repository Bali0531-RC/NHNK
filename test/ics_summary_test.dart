import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;

void main() {
  api.CalendarEntry parse(String summary) => api.CalendarRequest.parseIcsEntries(
          'BEGIN:VEVENT\nDTSTART:20261216T090000Z\nDTEND:20261216T100000Z\nSUMMARY:$summary\nEND:VEVENT')
      .single;

  test('a hyphen in a name does not stop the summary from being read', () {
    final entry = parse('Programozás I. ( - V01) - Kovács-Nagy Anna - Vizsga');
    expect(entry.title, 'Programozás I.');
    expect(entry.teacher, 'Kovács-Nagy Anna');
    expect(entry.isExam, isTrue);
  });

  test('a plain summary reads as before', () {
    final entry = parse('Programozás I. ( - HNV_01) - Heckl István - Tanóra');
    expect(entry.title, 'Programozás I.');
    expect(entry.teacher, 'Heckl István');
    expect(entry.isExam, isFalse);
  });
}
