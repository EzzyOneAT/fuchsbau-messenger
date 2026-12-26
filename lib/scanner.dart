import 'package:flutter/services.dart';

/// Liest QR-Codes mit der Kamera. Das passiert ganz auf dem Handy, ohne
/// Google-Dienste und ohne Netz.
///
/// Der Gegenpart steht in ScannerFenster.kt.
class Scanner {
  static const _kanal = MethodChannel('fuchsbau/scanner');

  /// Öffnet die Kamera, bis [pruefen] mit einem gelesenen Text etwas anfangen
  /// kann. Fremde QR-Codes (z. B. Webseiten) gibt es mit null zurück. Das
  /// Ergebnis ist null, wenn der Nutzer das Fenster vorher schließt.
  static Future<String?> scannen(
    String titel,
    String? Function(String text) pruefen,
  ) async {
    String? ergebnis;
    _kanal.setMethodCallHandler((ruf) async {
      ergebnis ??= pruefen(ruf.arguments as String);
      return ergebnis != null;
    });
    try {
      await _kanal.invokeMethod<void>('scannen', titel); // bis es zu ist
    } finally {
      _kanal.setMethodCallHandler(null);
    }
    return ergebnis;
  }
}
