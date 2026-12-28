import 'dart:typed_data';

/// Baut das Farbprofil eines Bildes neu auf und nimmt dabei nur mit, was der
/// Bildschirm zum Umrechnen braucht: die drei Grundfarben und die
/// Helligkeitskurven. In allem anderen ließe sich etwas verstecken.
///
/// null = ohne Profil. Die Farben gelten dann als sRGB, wie bei fast allen
/// Bildern. Das passiert bei seltenen Profilen, zum Beispiel für den Druck.
Uint8List? profilSaeubern(Uint8List roh) {
  try {
    return _neu(roh);
  } on RangeError {
    return null;
  }
}

const _kopf = 128;

// Diese Teile müssen da sein. „chad“ sagt nur, woher das Weiß kommt.
const _farbe = {'rXYZ', 'gXYZ', 'bXYZ', 'rTRC', 'gTRC', 'bTRC', 'wtpt'};
const _grau = {'kTRC', 'wtpt'};

String _text(Uint8List b, int ab) => String.fromCharCodes(b, ab, ab + 4);

Uint8List? _neu(Uint8List roh) {
  final d = ByteData.sublistView(roh);
  final farbraum = _text(roh, 16);
  final noetig = switch (farbraum) {
    'RGB ' => _farbe,
    'GRAY' => _grau,
    _ => null,
  };
  if (noetig == null || _text(roh, 20) != 'XYZ ' || _text(roh, 36) != 'acsp') {
    return null;
  }
  final teile = <String, Uint8List>{};
  final anzahl = d.getUint32(_kopf);
  for (var n = 0; n < anzahl && n < 100; n++) {
    final ab = _kopf + 4 + n * 12;
    final name = _text(roh, ab);
    if (!noetig.contains(name) && name != 'chad') continue;
    final teil = _teil(name, roh, d.getUint32(ab + 4), d.getUint32(ab + 8));
    if (teil == null) return null;
    teile[name] = teil;
  }
  if (!noetig.every(teile.containsKey)) return null;

  final tabelle = BytesBuilder();
  final inhalt = BytesBuilder();
  final anfang = _kopf + 4 + teile.length * 12;
  teile.forEach((name, teil) {
    tabelle
      ..add(name.codeUnits)
      ..add(_zahl(anfang + inhalt.length))
      ..add(_zahl(teil.length));
    inhalt.add(teil);
  });
  final kopf = Uint8List(_kopf)
    ..setAll(0, _zahl(anfang + inhalt.length))
    ..[8] = roh[8] == 4 ? 4 : 2 // Fassung
    ..setAll(12, 'mntr'.codeUnits)
    ..setAll(16, farbraum.codeUnits)
    ..setAll(20, 'XYZ '.codeUnits)
    ..setAll(36, 'acsp'.codeUnits)
    // Das Weiß, auf das sich alle Profile beziehen (D50)
    ..setAll(68, [..._zahl(0xF6D6), ..._zahl(0x10000), ..._zahl(0xD32D)]);
  return Uint8List.fromList([
    ...kopf,
    ..._zahl(teile.length),
    ...tabelle.takeBytes(),
    ...inhalt.takeBytes(),
  ]);
}

List<int> _zahl(int wert) =>
    [wert >> 24 & 0xFF, wert >> 16 & 0xFF, wert >> 8 & 0xFF, wert & 0xFF];

/// Kopiert nur genau so viele Bytes, wie dieser Teil haben darf.
Uint8List? _teil(String name, Uint8List roh, int ab, int laenge) {
  final d = ByteData.sublistView(roh, ab, ab + laenge);
  final art = _text(roh, ab);
  final genau = switch ((name, art)) {
    ('chad', 'sf32') => 44, // neun Zahlen
    ('rXYZ' || 'gXYZ' || 'bXYZ' || 'wtpt', 'XYZ ') => 20, // drei Zahlen
    // Eine Formel mit höchstens sieben Zahlen
    ('rTRC' || 'gTRC' || 'bTRC' || 'kTRC', 'para') =>
      12 + 4 * const [1, 3, 4, 5, 7][d.getUint16(8)],
    ('rTRC' || 'gTRC' || 'bTRC' || 'kTRC', 'curv') => _kurve(d),
    _ => null,
  };
  if (genau == null || genau > laenge) return null;
  final teil = Uint8List((genau + 3) & ~3)
    ..setRange(0, genau, Uint8List.sublistView(roh, ab));
  // Hinter dem Namen stehen immer vier leere Bytes.
  teil.fillRange(4, 8, 0);
  if (art == 'para') teil.fillRange(10, 12, 0);
  return teil;
}

/// Eine Kurve aus einzelnen Punkten. Sie darf nur steigen. Zufälliges oder
/// Text tut das nicht. null = keine echte Kurve.
int? _kurve(ByteData d) {
  final punkte = d.getUint32(8);
  if (punkte > 4096) return null;
  for (var i = 1; i < punkte; i++) {
    if (d.getUint16(12 + i * 2) < d.getUint16(10 + i * 2)) return null;
  }
  return 12 + punkte * 2;
}
