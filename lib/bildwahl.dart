import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'bild_saeubern.dart';
import 'sprache.dart';

/// Holt ein Bild von der Bildauswahl des Geräts oder von der Kamera.
///
/// Für die Auswahl braucht die App KEINE Erlaubnis für deine Fotos: Sie sieht
/// nur das eine Bild, das du antippst.
///
/// Der Gegenpart steht in Bildwahl.kt, FotoFenster.kt und flutter_window.cpp.
class Bildwahl {
  static const _kanal = MethodChannel('fuchsbau/bilder');
  static const _zuGross = 100 * 1024 * 1024;

  /// Fotografieren geht nur am Handy.
  static bool get kamera => defaultTargetPlatform == TargetPlatform.android;

  /// null, wenn nichts ausgewählt wurde.
  static Future<SauberesBild?> waehlen() => _holen('waehlen');

  /// Öffnet das Kamerafenster der App. Das Foto geht nur durch den
  /// Arbeitsspeicher und landet nicht in der Galerie. null, wenn keines
  /// gemacht wurde.
  static Future<SauberesBild?> aufnehmen() => _holen('aufnehmen');

  static Future<SauberesBild?> _holen(String wie) async {
    final Object? ergebnis;
    try {
      ergebnis = await _kanal.invokeMethod<Object?>(wie);
    } on PlatformException catch (fehler) {
      throw BildFehler(fehler.message ?? tr(
        'Das Bild konnte nicht geöffnet werden.',
      ));
    } on MissingPluginException {
      throw const BildFehler('Das geht auf diesem Gerät noch nicht.');
    }
    // Android liefert den Inhalt, Windows den Dateinamen.
    final Uint8List roh;
    switch (ergebnis) {
      case final Uint8List bytes:
        roh = bytes;
      case final String pfad:
        try {
          final datei = File(pfad);
          if (await datei.length() > _zuGross) {
            throw const BildFehler('Das Bild ist größer als 50 MB.');
          }
          roh = await datei.readAsBytes();
        } on FileSystemException {
          throw const BildFehler('Das Bild konnte nicht geöffnet werden.');
        }
      default:
        return null;
    }
    return bildSaeubern(roh);
  }
}
