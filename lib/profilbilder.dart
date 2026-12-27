import 'dart:typed_data';

import 'package:image/image.dart' as jpeg;

import 'bild_saeubern.dart';
import 'verteiler.dart';

/// Die Profilbilder von mir und meinen Kontakten.
class Profilbilder extends Verteiler {
  Profilbilder(super.tresor, super.jetzt) : super(art: 'profilbild', feld: 'bild');

  static const kante = 160; // Breite und Höhe in Bildpunkten
  static const _hoechstens = 5700; // Bytes, passt in eine einzige Nachricht

  /// Macht aus Bildpunkten (RGBA) ein kleines JPG ohne versteckte Daten.
  static Uint8List packen(ByteBuffer punkte, int breite, int hoehe) {
    final bild = jpeg.Image.fromBytes(
      width: breite,
      height: hoehe,
      bytes: punkte,
      numChannels: 4,
    );
    for (var guete = 90;; guete -= 10) {
      final jpg = jpeg.encodeJpg(
        bild,
        quality: guete,
        chroma: jpeg.JpegChroma.yuv420,
      );
      if (jpg.length <= _hoechstens || guete == 10) return bildSaeubern(jpg).bytes;
    }
  }

  /// Was nicht wie von [packen] aussieht, fliegt raus.
  @override
  Uint8List pruefen(Uint8List roh) {
    final bild = bildSaeubern(roh);
    if (roh.length > _hoechstens || bild.breite > kante || bild.hoehe > kante) {
      throw const FormatException('profilbild');
    }
    return bild.bytes;
  }
}
