/// Room and lecturer text as shown to the user. Neptun and the caches fill these
/// fields with placeholders and in shapes that read badly as they are.
library;

const _roomPlaceholders = {'', 'null', 'nincs megadva', 'nincs terem', '-'};
const _teacherPlaceholders = {
  '', '-', 'null', 'nincs megadva', 'nincs tanár', 'offline mód',
  'hiba a betöltésnél', 'nem támogatott',
};

/// '' when there is no room. Neptun often sends the code twice ("Pol.fsz.AUDI
/// (Pol.fsz.AUDI)"); that is shown once.
String displayRoom(String raw) {
  final room = raw.trim();
  if (_roomPlaceholders.contains(room.toLowerCase())) return '';
  final doubled = RegExp(r'^(.+?)\s*\((.+)\)$').firstMatch(room);
  if (doubled != null && doubled[1]!.trim() == doubled[2]!.trim()) return doubled[1]!.trim();
  return room;
}

/// '' when there is no lecturer; several are separated by "; " (Neptun sends ";").
String displayTeachers(String raw) {
  final t = raw.trim();
  if (_teacherPlaceholders.contains(t.toLowerCase())) return '';
  return t.split(';').map((s) => s.trim()).where((s) => s.isNotEmpty).join('; ');
}
