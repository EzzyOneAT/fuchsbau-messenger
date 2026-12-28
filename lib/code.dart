/// Diese Zeichen kommen in Codes vor. 0/O und 1/I/L fehlen absichtlich,
/// weil man sie beim Abtippen leicht verwechselt.
const codeZeichen = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';

/// Zu einem Konto gehören höchstens zwei Geräte. Das erste heißt wie das Konto,
/// das zweite „FUX-7K2M-9QXD-4TRW-H6PA/2“.
String zweitesVon(String code) => '$code/2';

/// Zu welchem Konto ein Gerät gehört.
String kontoVon(String geraet) => geraet.split('/').first;

/// Bringt eine Eingabe in die Form „FUX-7K2M-9QXD-4TRW-H6PA“.
/// Kleinbuchstaben, Leerzeichen und fehlende Striche sind egal.
/// Gibt null zurück, wenn es kein gültiger Code sein kann.
String? codeLesen(String eingabe) => _lesen(eingabe, 'FUX');

/// Dasselbe für den Code des Servers („SRV-…“).
String? serverCodeLesen(String eingabe) => _lesen(eingabe, 'SRV');

/// Und für eine Einladung („EIN-…“).
String? einladungLesen(String eingabe) => _lesen(eingabe, 'EIN');

String? _lesen(String eingabe, String anfang) {
  var text = eingabe.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  if (text.length == 19 && text.startsWith(anfang)) text = text.substring(3);
  if (text.length != 16) return null;
  if (text.split('').any((zeichen) => !codeZeichen.contains(zeichen))) return null;

  final bloecke = [
    for (var i = 0; i < 16; i += 4) text.substring(i, i + 4),
  ];
  return '$anfang-${bloecke.join('-')}';
}
