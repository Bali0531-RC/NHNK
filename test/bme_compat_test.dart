import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/api_coms.dart';
import 'package:nhnk/language.dart';

void main() {
  setUp(() {
    AppStrings.initialize();
  });

  test('NeptunTermOrder.sortKey parses year and semester across formats', () {
    expect(NeptunTermOrder.sortKey('2025/26/2'), 20252);
    expect(NeptunTermOrder.sortKey('2025/2026/1'), 20251);
    expect(NeptunTermOrder.sortKey('2026-27-1'), 20261);
    expect(NeptunTermOrder.sortKey('2024 / 25 / 2 (ősz)'), 20242);
    expect(NeptunTermOrder.sortKey('Current'), isNull);
    expect(NeptunTermOrder.sortKey(null), isNull);
  });

  test('NeptunTermOrder.sortOldestFirst normalizes descending BME-style term lists', () {
    final descending = [
      {'value': 'id4', 'text': '2026/27/1'},
      {'value': 'id3', 'text': '2025/26/2'},
      {'value': 'id2', 'text': '2025/26/1'},
      {'value': 'id1', 'text': '2024/25/1'},
    ];
    final sorted = NeptunTermOrder.sortOldestFirst(descending);
    expect(
      [for (final t in sorted) t['text']],
      ['2024/25/1', '2025/26/1', '2025/26/2', '2026/27/1'],
    );
    expect(sorted.last['value'], 'id4');

    final ascending = List<dynamic>.from(sorted);
    expect(
      [for (final t in NeptunTermOrder.sortOldestFirst(ascending)) t['text']],
      ['2024/25/1', '2025/26/1', '2025/26/2', '2026/27/1'],
    );

    final unparseable = [
      {'value': 'a', 'text': 'First'},
      {'value': 'b', 'text': 'Second'},
    ];
    expect(
      [for (final t in NeptunTermOrder.sortOldestFirst(unparseable)) t['value']],
      ['a', 'b'],
    );
  });

  test('CashinEntry treats invalid/storno/cancelled statuses as cancelled and completed', () {
    for (final status in ['Érvénytelen', 'érvénytelen', 'Invalid', 'Sztornó', 'Törölt', 'Visszavont']) {
      final entry = CashinEntry(15000, 1735689600000, 'Tandíj', 'tx-1', status);
      expect(entry.completed, isTrue, reason: '$status should be completed');
      expect(entry.isCancelled, isTrue, reason: '$status should be cancelled');
      expect(entry.statusLabel, isNotEmpty);
    }

    final active = CashinEntry(15000, 1735689600000, 'Aktív tétel', 'tx-2', 'Aktív');
    expect(active.completed, isFalse);
    expect(active.isCancelled, isFalse);

    for (final paid in ['Teljesített', 'Paid', 'Kiutalva']) {
      final entry = CashinEntry(15000, 1735689600000, 'Befizetés', 'tx-3', paid);
      expect(entry.completed, isTrue, reason: '$paid should be completed');
      expect(entry.isCancelled, isFalse, reason: '$paid should not be cancelled');
    }

    // Legacy cached entries that were saved as completed=false before this fix self-heal.
    final healed = CashinEntry(0, 0, '', '', '')
        .fillWithExisting('5000\n1735689600000\nTest\nfalse\nid-1\nÉrvénytelen');
    expect(healed.completed, isTrue);
    expect(healed.isCancelled, isTrue);
  });
}
