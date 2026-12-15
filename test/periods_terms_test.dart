import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart' as api;

void main() {
  test('modern period rows: duplicates and unparseable dates are dropped', () {
    final rows = [
      {'periodName': 'Vizsgaidőszak', 'fromDate': '2026-12-07T08:00:00', 'toDate': '2027-01-25T23:59:59'},
      {'periodName': 'Vizsgaidőszak', 'fromDate': '2026-12-07T08:00:00', 'toDate': '2027-01-25T23:59:59'},
      {'periodName': 'Tárgyjelentkezés', 'fromDate': '2026-06-15T08:00:00', 'toDate': '2026-06-26T23:59:00'},
      {'periodName': 'Broken', 'fromDate': null, 'toDate': '2026-06-26T23:59:00'},
      {'fromDate': '2027-02-01T08:00:00', 'toDate': '2027-02-10T08:00:00'},
    ];
    final periods = api.PeriodsRequest.periodsFromModernRows(rows);
    expect(periods.map((p) => p.name), ['Vizsgaidőszak', 'Tárgyjelentkezés', 'Ismeretlen időszak']);
  });
}
