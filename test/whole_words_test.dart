import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Misc/whole_words.dart';

void main() {
  testWidgets('a word wider than the line is shrunk, not cut in two', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(
        child: SizedBox(
          width: 80,
          child: WholeWords('to Programming', style: TextStyle(fontSize: 30)),
        ),
      ),
    ));

    final short = tester.getSize(find.text('to'));
    final long = tester.getSize(find.text('Programming'));
    expect(long.height, short.height, reason: 'still on one line');
    final shown = tester.getRect(find.text('Programming'));
    expect(shown.width, lessThanOrEqualTo(80.01));
    expect(tester.takeException(), isNull);
  });
}
