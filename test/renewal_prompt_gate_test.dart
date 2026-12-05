import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/renewal_prompt_gate.dart';

void main() {
  test('idle gate allows relogin and opens exactly one prompt', () {
    final g = RenewalPromptGate();
    expect(g.blocksRelogin, isFalse);
    expect(g.tryOpen(), isTrue);
    expect(g.tryOpen(), isFalse, reason: 'a second 401 must not open a second prompt');
  });

  test('while the prompt is open, relogin is blocked', () {
    final g = RenewalPromptGate();
    g.tryOpen();
    expect(g.blocksRelogin, isTrue);
  });

  test('success clears everything', () {
    final g = RenewalPromptGate();
    g.tryOpen();
    g.closed(succeeded: true);
    expect(g.blocksRelogin, isFalse);
    expect(g.tryOpen(), isTrue);
  });

  test('dismissal snoozes relogin and prompts, then expires', () {
    var t = DateTime(2026, 12, 6, 8);
    final g = RenewalPromptGate(now: () => t);
    g.tryOpen();
    g.closed(succeeded: false);
    expect(g.blocksRelogin, isTrue);
    t = t.add(const Duration(minutes: 1));
    expect(g.blocksRelogin, isTrue);
    t = t.add(const Duration(minutes: 2));
    expect(g.blocksRelogin, isFalse);
    expect(g.tryOpen(), isTrue);
  });

  test('custom snooze length is honoured', () {
    var t = DateTime(2026, 12, 6, 8);
    final g = RenewalPromptGate(now: () => t);
    g.tryOpen();
    g.closed(succeeded: false, snooze: const Duration(seconds: 20));
    t = t.add(const Duration(seconds: 21));
    expect(g.blocksRelogin, isFalse);
  });
}
