import 'dart:io' show zlib;
import 'dart:typed_data';

import 'farbprofil.dart';
import 'packen.dart';
import 'sprache.dart';

/// Das Bild kann nicht verschickt oder angezeigt werden. Den Text kann man
/// direkt anzeigen.
class BildFehler implements Exception {
  final String _text;
  const BildFehler(this._text);
  String get text => tr(_text);
  @override
  String toString() => 'BildFehler: $text';
}

/// Ein geprüftes Bild ohne versteckte Zusatzdaten.
class SauberesBild {
  final Uint8List bytes;
  final int breite; // so, wie es angezeigt wird
  final int hoehe;
  const SauberesBild(this.bytes, this.breite, this.hoehe);
}

/// Entfernt versteckte Daten aus einem Bild: GPS-Ort, Uhrzeit, Handymodell,
/// eingebettete Videos. Das Bild selbst wird dabei NICHT neu komprimiert.
/// Jeder Bildpunkt bleibt genau so, wie er war.
///
/// Es bleibt nur stehen, was auf der Liste der erlaubten Teile steht.
/// Unbekanntes fliegt also raus. Das Farbprofil wird neu aufgebaut, siehe
/// farbprofil.dart.
SauberesBild bildSaeubern(Uint8List roh) {
  try {
    if (_beginntMit(roh, [0xFF, 0xD8, 0xFF])) return _jpeg(roh);
    if (_beginntMit(roh, _pngAnfang)) return _png(roh);
    if (_text(roh, 0, 4) == 'RIFF' && _text(roh, 8, 4) == 'WEBP') {
      return _webp(roh);
    }
  } on RangeError {
    throw const BildFehler('Das Bild ist beschädigt.');
  }
  throw const BildFehler(
    'Dieses Format geht noch nicht. Erlaubt sind JPG, PNG und WebP.',
  );
}

const _pngAnfang = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

bool _beginntMit(Uint8List b, List<int> anfang, [int ab = 0]) {
  if (b.length < ab + anfang.length) return false;
  for (var i = 0; i < anfang.length; i++) {
    if (b[ab + i] != anfang[i]) return false;
  }
  return true;
}

String _text(Uint8List b, int ab, int laenge) => b.length < ab + laenge
    ? ''
    : String.fromCharCodes(Uint8List.sublistView(b, ab, ab + laenge));

/// Ein winziges Bild kann sich als riesig ausgeben und beim Anzeigen den
/// ganzen Speicher füllen. Darum gibt es eine Grenze.
SauberesBild _fertig(BytesBuilder neu, int breite, int hoehe, int grenze) {
  if (breite < 1 || hoehe < 1) {
    throw const BildFehler('Das Bild ist beschädigt.');
  }
  if (breite > 30000 || hoehe > 30000 || breite * hoehe > grenze) {
    throw const BildFehler('Das Bild hat zu viele Bildpunkte.');
  }
  return SauberesBild(neu.takeBytes(), breite, hoehe);
}

// ---------------------------------------------------------------
// JPEG: lauter Abschnitte, jeder beginnt mit FF und einer Kennzahl.
// ---------------------------------------------------------------

SauberesBild _jpeg(Uint8List b) {
  final daten = ByteData.sublistView(b);
  final teile = <Uint8List>[];
  final profil = <int, Uint8List>{}; // Es kommt in nummerierten Stücken.
  var breite = 0, hoehe = 0, drehung = 1;
  var i = 2;
  while (true) {
    if (b[i] != 0xFF) throw const BildFehler('Das Bild ist beschädigt.');
    while (b[i] == 0xFF) {
      i++;
    }
    final art = b[i++];
    // Ende des Bildes. Was danach kommt (z. B. ein Video), bleibt weg.
    if (art == 0xD9) break;
    final laenge = daten.getUint16(i);
    if (laenge < 2) throw const BildFehler('Das Bild ist beschädigt.');
    final ende = i + laenge;
    final inhalt = Uint8List.sublistView(b, i + 2, ende);

    // SOF: hier stehen Breite und Höhe.
    if (art >= 0xC0 && art <= 0xCF && ![0xC4, 0xC8, 0xCC].contains(art)) {
      hoehe = daten.getUint16(i + 3);
      breite = daten.getUint16(i + 5);
    }
    if (art == 0xE1 && _text(inhalt, 0, 6) == 'Exif\x00\x00') {
      drehung = _exifDrehung(Uint8List.sublistView(inhalt, 6));
    }
    if (art == 0xE2 && _text(inhalt, 0, 12) == 'ICC_PROFILE\x00') {
      profil[inhalt[12]] = Uint8List.sublistView(inhalt, 14);
    }

    var bis = ende;
    if (art == 0xDA) {
      // Jetzt kommen die Bilddaten bis zum nächsten echten Abschnitt.
      // FF 00 und FF D0 bis FF D7 gehören noch dazu.
      while (!(b[bis] == 0xFF &&
          b[bis + 1] != 0x00 &&
          b[bis + 1] != 0xFF &&
          !(b[bis + 1] >= 0xD0 && b[bis + 1] <= 0xD7))) {
        bis++;
      }
    }
    if (_jpegErlaubt(art, inhalt)) {
      teile
        ..add(Uint8List.fromList([0xFF, art]))
        ..add(Uint8List.sublistView(b, i, bis));
    }
    i = bis;
  }

  final neu = BytesBuilder(copy: false)..add([0xFF, 0xD8]);
  if (drehung != 1) neu.add(_nurDrehung(drehung));
  final sauber = profilSaeubern(Uint8List.fromList([
    for (var nr = 1; profil.containsKey(nr); nr++) ...profil[nr]!,
  ]));
  if (sauber != null) {
    final laenge = sauber.length + 16;
    neu
      ..add([0xFF, 0xE2, laenge >> 8, laenge & 0xFF])
      ..add([...'ICC_PROFILE\x00'.codeUnits, 1, 1]) // Stück 1 von 1
      ..add(sauber);
  }
  teile.forEach(neu.add);
  neu.add([0xFF, 0xD9]);
  final quer = drehung >= 5;
  return _fertig(
    neu,
    quer ? hoehe : breite,
    quer ? breite : hoehe,
    120 * 1000 * 1000,
  );
}

bool _jpegErlaubt(int art, Uint8List inhalt) => switch (art) {
      // Mit genau dieser Länge ist kein zweites Bildchen darin versteckt.
      0xE0 => _text(inhalt, 0, 5) == 'JFIF\x00' && inhalt.length == 14,
      // Art der Farbspeicherung
      0xEE => _text(inhalt, 0, 5) == 'Adobe' && inhalt.length == 12,
      0xDD => inhalt.length == 2,
      0xDA || 0xDB => true, // Bilddaten und Tabellen
      _ => art >= 0xC0 && art <= 0xCF,
    };

/// Liest aus den Exif-Daten nur, wie herum das Handy gehalten wurde.
int _exifDrehung(Uint8List tiff) {
  try {
    final d = ByteData.sublistView(tiff);
    final folge = switch (_text(tiff, 0, 2)) {
      'II' => Endian.little,
      'MM' => Endian.big,
      _ => throw RangeError('tiff'),
    };
    final start = d.getUint32(4, folge);
    final anzahl = d.getUint16(start, folge);
    for (var n = 0; n < anzahl; n++) {
      final ab = start + 2 + n * 12;
      if (d.getUint16(ab, folge) != 0x0112) continue;
      final wert = d.getUint16(ab + 8, folge);
      return wert >= 1 && wert <= 8 ? wert : 1;
    }
  } on RangeError {
    // Kaputte Zusatzdaten sind egal, sie werden sowieso entfernt.
  }
  return 1;
}

/// Neue, winzige Exif-Daten, in denen NUR die Drehung steht.
List<int> _nurDrehung(int drehung) => [
      0xFF, 0xE1, 0, 34, // Abschnitt, 34 Bytes lang
      0x45, 0x78, 0x69, 0x66, 0, 0, // „Exif“
      0x4D, 0x4D, 0, 42, 0, 0, 0, 8, // Kopf
      0, 1, // ein einziger Eintrag:
      0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, drehung, 0, 0, // Drehung
      0, 0, 0, 0, // kein weiterer
    ];

// ---------------------------------------------------------------
// PNG: Länge, Name, Inhalt, Prüfsumme. Immer hintereinander.
// ---------------------------------------------------------------

/// Was erlaubt ist, und wie lang es höchstens sein darf.
const _pngErlaubt = {
  'IHDR': 13, 'PLTE': 768, 'tRNS': 256, 'IDAT': 1 << 31, 'IEND': 0, // das Bild
  'gAMA': 4, 'cHRM': 32, 'sRGB': 1, 'sBIT': 4, 'cICP': 4, 'pHYs': 9, // Farben, Maße
  'acTL': 8, 'fcTL': 26, 'fdAT': 1 << 31, // bewegte PNG
};

/// Das Farbprofil im PNG: ein Name, zwei Nullen, dann gepackt der Inhalt.
Uint8List? _pngProfil(Uint8List roh) {
  try {
    final profil = profilSaeubern(entpacken(
      Uint8List.sublistView(roh, roh.indexOf(0) + 2),
      roh: false,
      hoechstens: 4 * 1000 * 1000,
    ));
    if (profil == null) return null;
    final teil = [...'iCCPicc'.codeUnits, 0, 0, ...zlib.encode(profil)];
    final zahlen = ByteData(8)
      ..setUint32(0, teil.length - 4)
      ..setUint32(4, crc32(teil));
    return Uint8List.fromList([
      ...zahlen.buffer.asUint8List(0, 4),
      ...teil,
      ...zahlen.buffer.asUint8List(4),
    ]);
  } on FormatException {
    return null;
  }
}

SauberesBild _png(Uint8List b) {
  final d = ByteData.sublistView(b);
  if (_text(b, 12, 4) != 'IHDR') {
    throw const BildFehler('Das Bild ist beschädigt.');
  }
  final neu = BytesBuilder(copy: false)..add(_pngAnfang);
  var i = 8;
  while (true) {
    final ende = i + 12 + d.getUint32(i);
    final name = _text(b, i + 4, 4);
    final teil = Uint8List.sublistView(b, i, ende);
    if (teil.length - 12 <= (_pngErlaubt[name] ?? -1)) neu.add(teil);
    if (name == 'iCCP') {
      final profil = _pngProfil(Uint8List.sublistView(b, i + 8, ende - 4));
      if (profil != null) neu.add(profil);
    }
    if (name == 'IEND') break;
    i = ende;
  }
  return _fertig(neu, d.getUint32(16), d.getUint32(20), 50 * 1000 * 1000);
}

// ---------------------------------------------------------------
// WebP: ähnlich, aber Zahlen andersherum und immer gerade Längen.
// ---------------------------------------------------------------

const _webpErlaubt = {'VP8 ', 'VP8L', 'ALPH', 'ANMF'};

SauberesBild _webp(Uint8List b) {
  final d = ByteData.sublistView(b);
  final neu = BytesBuilder();
  var breite = 0, hoehe = 0, drehung = 1;
  int? merkmale; // Stelle im neuen Bild, an der „hat Exif“ steht
  var mitProfil = false;
  int drei(int ab) => b[ab] | b[ab + 1] << 8 | b[ab + 2] << 16;
  var i = 12;
  while (i + 8 <= b.length) {
    final name = _text(b, i, 4);
    final laenge = d.getUint32(i + 4, Endian.little);
    final ende = i + 8 + laenge + (laenge & 1);
    final teil = Uint8List.fromList(Uint8List.sublistView(b, i, ende));
    if (breite == 0) {
      switch (name) {
        case 'VP8X':
          breite = drei(i + 12) + 1;
          hoehe = drei(i + 15) + 1;
          // „hat Exif, XMP, Farbprofil“ stimmt vielleicht nicht mehr.
          teil[8] &= ~0x2C;
          merkmale = neu.length + 8;
        case 'VP8 ':
          breite = d.getUint16(i + 14, Endian.little) & 0x3FFF;
          hoehe = d.getUint16(i + 16, Endian.little) & 0x3FFF;
        case 'VP8L':
          final z = d.getUint32(i + 9, Endian.little);
          breite = (z & 0x3FFF) + 1;
          hoehe = (z >> 14 & 0x3FFF) + 1;
      }
    }
    if (name == 'EXIF') {
      final ab = _text(teil, 8, 6) == 'Exif\x00\x00' ? 14 : 8;
      drehung = _exifDrehung(Uint8List.sublistView(teil, ab));
    }
    if (name == 'ICCP' && merkmale != null && !mitProfil) {
      final profil =
          profilSaeubern(Uint8List.sublistView(b, i + 8, i + 8 + laenge));
      if (profil != null) {
        mitProfil = true;
        // Die Länge ist immer durch vier teilbar, darum kein Füll-Byte.
        final kopf = ByteData(8)
          ..setUint32(0, 0x49434350) // „ICCP“
          ..setUint32(4, profil.length, Endian.little);
        neu
          ..add(kopf.buffer.asUint8List())
          ..add(profil);
      }
    }
    if (_webpErlaubt.contains(name) ||
        name == 'VP8X' && laenge == 10 ||
        name == 'ANIM' && laenge == 6) {
      neu.add(teil);
    }
    i = ende;
  }
  if (merkmale == null) drehung = 1; // Einfache WebP kennen keine Drehung.
  if (drehung != 1) {
    neu
      ..add([0x45, 0x58, 0x49, 0x46, 26, 0, 0, 0]) // „EXIF“, 26 Bytes
      ..add(_nurDrehung(drehung).sublist(10));
  }
  final inhalt = neu.takeBytes();
  if (drehung != 1) inhalt[merkmale!] |= 0x08;
  if (mitProfil) inhalt[merkmale!] |= 0x20;
  final quer = drehung >= 5;
  final kopf = ByteData(12)
    ..setUint32(0, 0x52494646) // „RIFF“
    ..setUint32(4, inhalt.length + 4, Endian.little)
    ..setUint32(8, 0x57454250); // „WEBP“
  return _fertig(
    BytesBuilder(copy: false)
      ..add(kopf.buffer.asUint8List())
      ..add(inhalt),
    quer ? hoehe : breite,
    quer ? breite : hoehe,
    50 * 1000 * 1000,
  );
}
