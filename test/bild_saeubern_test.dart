// Prüft, dass versteckte Daten verschwinden und kein Bildpunkt sich ändert.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';
import 'package:fuchsbau_messenger/farbprofil.dart';

import 'krypto_hilfe.dart';

Future<(int, int, Uint8List)> bildpunkte(Uint8List datei) async {
  final codec = await ui.instantiateImageCodec(datei);
  final bild = (await codec.getNextFrame()).image;
  final roh = await bild.toByteData(format: ui.ImageByteFormat.rawRgba);
  return (bild.width, bild.height, roh!.buffer.asUint8List());
}

/// Hat den Aufbau eines PNG, aber Zufall als Inhalt. Zum Verschicken reicht es.
SauberesBild grossesBild(Uint8List inhalt) {
  List<int> teil(String name, List<int> daten) => [
        ...(ByteData(4)..setUint32(0, daten.length)).buffer.asUint8List(),
        ...ascii.encode(name),
        ...daten,
        0, 0, 0, 0, // Prüfsumme (hier egal)
      ];
  final kopf = ByteData(13)
    ..setUint32(0, 4000)
    ..setUint32(4, 3000);
  return bildSaeubern(Uint8List.fromList([
    ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    ...teil('IHDR', kopf.buffer.asUint8List()),
    ...teil('IDAT', inhalt),
    ...teil('IEND', []),
  ]));
}

void main() {
  late Bericht bericht;
  setUpAll(() => bericht = Bericht('bilder'));

  for (final (name, breite, hoehe) in [
    ('hochkant.jpg', 40, 60), // um 90 Grad gedreht aufgenommen
    ('progressiv.jpg', 40, 60),
    ('bild.png', 60, 40),
    ('bild.webp', 40, 60), // ebenfalls gedreht
    ('einfach.webp', 60, 40),
    ('p3.jpg', 80, 60), // mit Farbprofilen, in denen etwas versteckt ist
    ('p3.png', 80, 60),
    ('p3.webp', 80, 60),
  ]) {
    test('$name: Ort weg, Bild unverändert', () async {
      final roh = File('test/daten/$name').readAsBytesSync();
      final sauber = bildSaeubern(roh);
      expect(enthaelt(sauber.bytes, utf8.encode('GEHEIM')), isFalse);
      expect((sauber.breite, sauber.hoehe), (breite, hoehe));

      final (b1, h1, vorher) = await bildpunkte(roh);
      final (b2, h2, nachher) = await bildpunkte(sauber.bytes);
      expect((b2, h2), (b1, h1));
      expect(nachher, vorher);
      if (name != 'bild.png') expect((b2, h2), (breite, hoehe));
      // Ein sauberes Bild bleibt beim zweiten Mal gleich.
      expect(bildSaeubern(sauber.bytes).bytes, sauber.bytes);
      bericht.zeile('OK  $name: versteckte Daten weg, jeder Bildpunkt gleich');
    });
  }

  test('Farbprofil: neu gebaut, ohne Versteck, Unsinn fliegt raus', () {
    for (final name in ['p3.jpg', 'p3.png', 'p3.webp']) {
      final roh = File('test/daten/$name').readAsBytesSync();
      final sauber = bildSaeubern(roh).bytes;
      expect(enthaelt(sauber, utf8.encode('BOESE')), isFalse, reason: name);
      if (name != 'p3.png') {
        expect(enthaelt(sauber, utf8.encode('acsp')), isTrue, reason: name);
      }
    }
    final jpg = bildSaeubern(File('test/daten/p3.jpg').readAsBytesSync()).bytes;
    final ab = latin1.decode(jpg).indexOf('ICC_PROFILE') + 14;
    final laenge = ByteData.sublistView(jpg).getUint32(ab);
    final gut = Uint8List.sublistView(jpg, ab, ab + laenge);
    expect(profilSaeubern(gut), gut); // beim zweiten Mal gleich
    Uint8List mit(int stelle, int wert) => Uint8List.fromList(gut)..[stelle] = wert;
    final kurve = latin1.decode(gut).indexOf('curv');
    for (final (was, falsch) in [
      ('leer', Uint8List(0)),
      ('Text', utf8.encode('GEHEIM' * 100)),
      ('Druckfarben', mit(16, 0x43)),
      ('ohne Kennung', mit(36, 0)),
      ('Kurve springt', mit(kurve + 100, 255)),
      ('Kurve zu lang', mit(kurve + 9, 1)),
      ('abgeschnitten', Uint8List.sublistView(gut, 0, 300)),
    ]) {
      expect(profilSaeubern(falsch), isNull, reason: was);
    }
    bericht.zeile('OK  Farbprofil: Versteck weg, Farben gleich');
  });

  test('Riesige, kaputte und fremde Dateien werden abgelehnt', () {
    final png = File('test/daten/bild.png').readAsBytesSync();
    final riesig = Uint8List.fromList(png)
      ..buffer.asByteData().setUint32(16, 29000)
      ..buffer.asByteData().setUint32(20, 29000);
    for (final falsch in [
      riesig,
      utf8.encode('GIF89a...'),
      utf8.encode('<svg></svg>'),
      Uint8List(0),
      Uint8List.fromList([0xFF, 0xD8, 0xFF]),
    ]) {
      expect(() => bildSaeubern(falsch), throwsA(isA<BildFehler>()));
    }
  });

  test('Abgeschnitten oder verändert: Fehler, aber nie ein Absturz', () {
    var abgelehnt = 0;
    for (final name in ['hochkant.jpg', 'progressiv.jpg', 'bild.png', 'bild.webp']) {
      final roh = File('test/daten/$name').readAsBytesSync();
      for (var i = 0; i < roh.length; i += 3) {
        for (final versuch in [
          Uint8List.sublistView(roh, 0, i),
          veraendert(roh, i, i % 8),
        ]) {
          try {
            bildSaeubern(versuch);
          } on BildFehler {
            abgelehnt++;
          }
        }
      }
    }
    expect(abgelehnt, greaterThan(100));
    bericht.zeile('OK  $abgelehnt kaputte Bilder sauber abgelehnt, kein Absturz');
  });
}
