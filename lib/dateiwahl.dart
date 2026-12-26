import 'dart:io';

import 'package:flutter/services.dart';

import 'sicherung.dart';

/// Speichert und öffnet eine Sicherung dort, wo der Nutzer es möchte. Die App
/// bekommt dabei nur diese eine Datei zu sehen.
///
/// Der Gegenpart steht in Dateiwahl.kt und flutter_window.cpp.
class Dateiwahl {
  static const _kanal = MethodChannel('fuchsbau/datei');
  static const _zuGross = 20 * 1024 * 1024;

  /// false, wenn der Nutzer abgebrochen hat.
  static Future<bool> speichern(String name, Uint8List inhalt) => _versuchen(
        'Die Datei konnte nicht gespeichert werden.',
        () async {
          // Android schreibt selbst, Windows liefert nur den Dateinamen.
          final ziel = await _kanal
              .invokeMethod<Object?>('speichern', {'name': name, 'inhalt': inhalt});
          if (ziel is String) await File(ziel).writeAsBytes(inhalt, flush: true);
          return ziel is String || ziel == true;
        },
      );

  /// null, wenn nichts ausgewählt wurde.
  static Future<Uint8List?> oeffnen() => _versuchen(
        'Die Datei konnte nicht geöffnet werden.',
        () async {
          final datei = await _kanal.invokeMethod<Object?>('oeffnen');
          if (datei is! String) return datei as Uint8List?;
          if (await File(datei).length() > _zuGross) {
            throw const SicherungsFehler('Das ist keine Sicherung vom Fuchsbau.');
          }
          return File(datei).readAsBytes();
        },
      );

  static Future<T> _versuchen<T>(String fehler, Future<T> Function() aufgabe) async {
    try {
      return await aufgabe();
    } on PlatformException {
      throw SicherungsFehler(fehler);
    } on FileSystemException {
      throw SicherungsFehler(fehler);
    }
  }
}
