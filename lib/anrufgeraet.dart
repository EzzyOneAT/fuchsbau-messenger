import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'adpcm.dart';
import 'tongeraet.dart';

/// Klingeln, Mikrofon und Lautsprecher bei einem Anruf.
///
/// Der Gegenpart steht in Anruf.kt (Android) und anruf.cpp (Windows). Der Ton
/// kommt und geht dort in Rahmen von 40 Millisekunden, 16 Bit je Messwert.
class AnrufGeraet {
  static const _kanal = MethodChannel('fuchsbau/anruf');

  void Function(Int16List ton)? _aufgenommen;
  void Function()? _ablehnen;

  /// Hört immer zu, auch nach dem Auflegen. Sonst hebt Flutter verspätete
  /// Pakete auf, und die platzen dann in den nächsten Anruf.
  void _zuhoeren() => _kanal.setMethodCallHandler((aufruf) async {
        switch (aufruf.method) {
          case 'ton':
            final bytes = Uint8List.fromList(aufruf.arguments as Uint8List);
            _aufgenommen?.call(bytes.buffer.asInt16List());
          case 'ablehnen':
            _ablehnen?.call();
        }
      });

  /// Fragt beim ersten Mal, ob die App das Mikrofon benutzen darf. Wirft
  /// [TonFehler], wenn nicht.
  Future<void> erlauben() => tonRufen(_kanal, 'erlauben');

  /// Jemand ruft an. [melden] zeigt es auch außerhalb der App, ohne Namen.
  /// Von dort kann man gleich [ablehnen].
  Future<void> klingeln({
    required bool ton,
    required bool melden,
    required void Function() ablehnen,
  }) {
    _zuhoeren();
    _ablehnen = ablehnen;
    return tonRufen(_kanal, 'klingeln', {
      'ton': ton ? _wav(_klingelton) : null,
      'melden': melden,
    });
  }

  /// Das „Tuut“, während es beim anderen klingelt.
  Future<void> freizeichen() => tonRufen(_kanal, 'freizeichen', _wav(_tuut));

  /// Hört auf zu klingeln oder zu tuten.
  Future<void> ruhe() => tonRufen(_kanal, 'ruhe');

  /// Schaltet Mikrofon und Lautsprecher ein. [aufgenommen] bekommt ab jetzt
  /// alle 40 Millisekunden einen Rahmen, auch wenn niemand spricht.
  Future<void> starten(void Function(Int16List ton) aufgenommen) {
    _zuhoeren();
    _aufgenommen = aufgenommen;
    return tonRufen(_kanal, 'starten');
  }

  void spielen(Int16List ton) =>
      unawaited(_kanal.invokeMethod('spielen', Uint8List.sublistView(ton)));

  /// Laut (Freisprechen) oder leise am Ohr. Nur auf dem Handy.
  Future<void> lautsprecher(bool an) => tonRufen(_kanal, 'lautsprecher', an);

  /// Alles aus.
  Future<void> stopp() {
    _aufgenommen = null;
    _ablehnen = null;
    return tonRufen(_kanal, 'stopp');
  }

  // --- Töne ----------------------------------------------------------

  static double _tuut(double t) => t < 1 ? 0.12 * sin(2 * pi * 425 * t) : 0;

  /// Zweimal drei Töne aufwärts, dann Pause.
  static double _klingelton(double t) {
    if (t >= 2) return 0;
    final nr = t % 1 ~/ 0.2;
    if (nr > 2) return 0;
    final seit = t % 1 - nr * 0.2;
    final hoehe = const [659.3, 784.0, 987.8][nr];
    return 0.35 * sin(2 * pi * hoehe * t) * exp(-6 * seit) * min(1, seit * 200);
  }

  /// Vier Sekunden Ton zum Wiederholen, als WAV-Datei im Arbeitsspeicher.
  static Uint8List _wav(double Function(double sekunde) ton) {
    const anzahl = Adpcm.rate * 4;
    final aus = Uint8List(44 + anzahl * 2);
    final d = ByteData.sublistView(aus);
    aus
      ..setAll(0, 'RIFF'.codeUnits)
      ..setAll(8, 'WAVEfmt '.codeUnits)
      ..setAll(36, 'data'.codeUnits);
    d
      ..setUint32(4, aus.length - 8, Endian.little)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little) // unkomprimiert
      ..setUint16(22, 1, Endian.little) // ein Kanal
      ..setUint32(24, Adpcm.rate, Endian.little)
      ..setUint32(28, Adpcm.rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(40, anzahl * 2, Endian.little);
    for (var i = 0; i < anzahl; i++) {
      final wert = (ton(i / Adpcm.rate) * 32767).round();
      d.setInt16(44 + i * 2, wert, Endian.little);
    }
    return aus;
  }
}
