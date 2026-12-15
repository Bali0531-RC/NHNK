import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/Pages/developer_page.dart';

void main() {
  test('diagnostic key names lose hashes of the Neptun code and class ids', () {
    const hash = 'a3f1c2d4e5b60718293a4b5c6d7e8f90112233445566778899aabbccddeeff00';
    expect(redactKeyName('GradeAlertUser_notified_$hash'), 'GradeAlertUser_notified_<hash>');
    expect(redactKeyName('room_8c1e-4471'), 'room_<id>');
    expect(redactKeyName('SETTING_NeedHaptics'), 'SETTING_NeedHaptics');
  });
}
