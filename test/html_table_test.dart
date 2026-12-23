import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/totp.dart';
import 'package:nhnk/Misc/html_message_view.dart';
import 'package:nhnk/teachers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('an address with a full stop after it is still checked against its link', () {
    final target = Uri.parse('https://evil.example');
    for (final label in ['neptun.elte.hu.', 'neptun.elte.hu:', 'neptun.elte.hu,']) {
      expect(HtmlMessageView.labelMismatch(label, target), isTrue, reason: label);
    }
  });

  test('half an emoji from a numeric entity is replaced, a whole one kept', () {
    expect(HtmlMessageView.decodeEntities('a&#55296;b'), 'a\uFFFDb');
    expect(HtmlMessageView.decodeEntities('&#55357;&#56832;'), '\u{1F600}');
  });

  test('a 2FA link with a broken escape is refused, not thrown', () {
    expect(Totp.extractSecret('otpauth://totp/x?secret=JBSWY3DPEHPK3PXP%C3%zz'), isNull);
  });

  test('renaming a teacher to a listed name keeps both entries\' details', () async {
    SharedPreferences.setMockInitialValues({});
    await TeachersDirectory.save(const TeacherContact(id: 'a', name: 'Kiss Anna', email: 'anna@uni.hu'), adding: true);
    await TeachersDirectory.save(const TeacherContact(id: 'b', name: 'Kis Anna', phone: '123'), adding: true);
    await TeachersDirectory.save(const TeacherContact(id: 'b', name: 'Kiss Anna', phone: '123'));
    final saved = await TeachersDirectory.loadSaved();
    expect(saved, hasLength(1));
    expect(saved.single.email, 'anna@uni.hu');
    expect(saved.single.phone, '123');
  });
}
