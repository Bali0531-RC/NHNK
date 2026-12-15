import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/TimetableElements/class_text.dart';

void main() {
  test('rooms: placeholders vanish, doubled codes show once', () {
    expect(displayRoom('Pol.fsz.AUDI (Pol.fsz.AUDI)'), 'Pol.fsz.AUDI');
    expect(displayRoom('B.2.B202 (Informatika labor)'), 'B.2.B202 (Informatika labor)');
    expect(displayRoom('Nincs megadva'), '');
    expect(displayRoom('NULL'), '');
    expect(displayRoom('Nincs terem'), '');
  });
  test('lecturers: placeholders vanish, several get a space', () {
    expect(displayTeachers('Dr. Görbe Péter László;Dr. Göllei Attila Róbert'),
        'Dr. Görbe Péter László; Dr. Göllei Attila Róbert');
    expect(displayTeachers('Nincs tanár'), '');
    expect(displayTeachers('-'), '');
  });
}
