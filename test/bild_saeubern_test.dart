// Prüft, dass versteckte Daten verschwinden und kein Bildpunkt sich ändert.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';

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
