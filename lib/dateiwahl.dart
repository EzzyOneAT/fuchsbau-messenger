import 'dart:io';

import 'package:flutter/services.dart';

import 'sprache.dart';

/// Die Datei lässt sich nicht öffnen oder speichern. Den Text kann man direkt
/// anzeigen.
class DateiwahlFehler implements Exception {
  final String _text;
  const DateiwahlFehler(this._text);
  String get text => tr(_text);
}

/// Welche Dateien Windows in seinem Fenster zeigt.
enum Dateisorte {
  sicherung('Fuchsbau-Sicherung', ['fuchsbau']),
  dokument('PDF, Word oder Excel', ['pdf', 'docx', 'xlsx']);

  const Dateisorte(this.text, this.endungen);
  final String text;
  final List<String> endungen;
}

/// Speichert und öffnet eine Datei dort, wo der Nutzer es möchte. Die App
/// bekommt dabei nur diese eine Datei zu sehen.
///
/// Der Gegenpart steht in Dateiwahl.kt und flutter_window.cpp.
class Dateiwahl {
  static const _kanal = MethodChannel('fuchsbau/datei');
  static const _zuGross = 20 * 1024 * 1024;

  /// false, wenn der Nutzer abgebrochen hat. [fremd]: Die Datei kommt von
  /// jemand anderem. Windows und Word öffnen sie dann vorsichtiger.
  static Future<bool> speichern(
    String name,
    Uint8List inhalt, {
    bool fremd = false,
  }) =>
      _versuchen(
        tr('Die Datei konnte nicht gespeichert werden.'),
        () async {
          final endung = name.split('.').last;
          // Android schreibt selbst, Windows liefert nur den Dateinamen.
          final ziel = await _kanal.invokeMethod<Object?>('speichern', {
            'name': name,
            'endung': endung,
            'sorte': _filter(endung.toUpperCase(), [endung]),
            'inhalt': inhalt,
          });
          if (ziel is String) {
            await File(ziel).writeAsBytes(inhalt, flush: true);
            if (fremd) await ausDemInternet(ziel);
          }
          return ziel is String || ziel == true;
        },
      );

  /// null, wenn nichts ausgewählt wurde.
  static Future<({String name, Uint8List inhalt})?> oeffnen(Dateisorte sorte) =>
      _versuchen(
        tr('Die Datei konnte nicht geöffnet werden. Mehr als 20 MB gehen nicht.'),
        () async {
          final datei = await _kanal.invokeMethod<Object?>('oeffnen', {
            'sorte': _filter(sorte.text, sorte.endungen),
          });
          if (datei is Map) {
            return (
              name: datei['name'] as String,
              inhalt: datei['inhalt'] as Uint8List,
            );
          }
          if (datei is! String) return null;
          if (await File(datei).length() > _zuGross) {
            throw const DateiwahlFehler('Die Datei ist größer als 20 MB.');
          }
          return (
            name: File(datei).uri.pathSegments.last,
            inhalt: await File(datei).readAsBytes(),
          );
        },
      );

  /// So will es Windows: der Text und das Muster, zum Beispiel „*.pdf;*.docx“.
  static List<String> _filter(String text, List<String> endungen) =>
      [text, endungen.map((e) => '*.$e').join(';')];

  /// Dieselbe Markierung, die auch Browser setzen: Word öffnet die Datei in der
  /// geschützten Ansicht. Auf einem USB-Stick (FAT) geht das nicht.
  static Future<void> ausDemInternet(String datei) async {
    try {
      await File('$datei:Zone.Identifier')
          .writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n');
    } on FileSystemException {
      // Dann eben ohne. Geprüft ist die Datei trotzdem.
    }
  }

  static Future<T> _versuchen<T>(String fehler, Future<T> Function() aufgabe) async {
    try {
      return await aufgabe();
    } on PlatformException {
      throw DateiwahlFehler(fehler);
    } on FileSystemException {
      throw DateiwahlFehler(fehler);
    }
  }
}
