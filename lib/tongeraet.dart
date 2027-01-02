import 'package:flutter/services.dart';

import 'sprache.dart';
import 'ton.dart';

/// Mikrofon oder Lautsprecher gehen gerade nicht. Den Text kann man direkt
/// anzeigen.
class TonFehler implements Exception {
  final String _text;
  const TonFehler(this._text);
  String get text => tr(_text);
}

/// Mikrofon und Lautsprecher des Geräts.
///
/// Die Aufnahme liegt nur im Arbeitsspeicher, nie unverschlüsselt auf der
/// Festplatte. Der Gegenpart steht in Ton.kt (Android) und ton.cpp (Windows).
class Tongeraet {
  static const _kanal = MethodChannel('fuchsbau/ton');

  /// Schaltet das Mikrofon ein. Android fragt beim ersten Mal um Erlaubnis.
  static Future<void> aufnehmen() => _rufen<void>('aufnehmen');

  /// Bisherige Länge und aktuelle Lautstärke (0 bis 1) der Aufnahme.
  static Future<(Duration, double)> stand() async {
    final werte = await _rufen<List<Object?>>('stand');
    if (werte == null) return (Duration.zero, 0.0);
    return (Ton.dauer(werte[0]! as int), (werte[1]! as int) / 32768);
  }

  /// Schaltet das Mikrofon aus und gibt die Aufnahme zurück.
  static Future<Uint8List> stopp() async =>
      await _rufen<Uint8List>('stopp') ?? Uint8List(0);

  /// Schaltet das Mikrofon aus und wirft die Aufnahme weg.
  static Future<void> verwerfen() => _rufen<void>('verwerfen');

  /// Spielt ab einer bestimmten Stelle. Was vorher lief, hört auf.
  static Future<void> abspielen(Uint8List ton, Duration ab) {
    // Immer bei einem ganzen Messwert (2 Bytes) beginnen.
    final byte = ab.inMilliseconds * Ton.bytesProSekunde ~/ 1000 & ~1;
    return _rufen<void>(
      'abspielen',
      Uint8List.sublistView(ton, byte.clamp(0, ton.length)),
    );
  }

  /// Wie viel seit [abspielen] schon zu hören war. null = fertig.
  static Future<Duration?> stelle() async {
    final bytes = await _rufen<int>('stelle');
    return bytes == null ? null : Ton.dauer(bytes);
  }

  static Future<void> anhalten() => _rufen<void>('anhalten');

  static Future<T?> _rufen<T>(String was, [Object? wert]) =>
      tonRufen(_kanal, was, wert);
}

/// Ruft den Teil in Kotlin oder C++ auf. Wirft [TonFehler].
Future<T?> tonRufen<T>(MethodChannel kanal, String was, [Object? wert]) async {
  try {
    return await kanal.invokeMethod<T>(was, wert);
  } on PlatformException catch (fehler) {
    throw TonFehler(fehler.message ?? tr('Das Gerät meldet einen Fehler.'));
  } on MissingPluginException {
    throw const TonFehler('Das geht auf diesem Gerät noch nicht.');
  }
}
