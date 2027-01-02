import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:libsignal/libsignal.dart';

import 'code.dart';
import 'krypto/tresor.dart';
import 'modelle.dart';
import 'sprache.dart';

/// Den Text kann man direkt anzeigen.
class SicherungsFehler implements Exception {
  final String _text;
  const SicherungsFehler(this._text);
  String get text => tr(_text);
  @override
  String toString() => 'SicherungsFehler: $text';
}

/// Alles, was man braucht, um mit seinem Konto auf ein anderes Gerät zu ziehen.
///
/// Nicht dabei sind die Chats und die laufenden Sitzungen. Mit einer alten
/// Sitzung würde derselbe Nachrichten-Schlüssel zweimal benutzt, und das darf
/// nie passieren. Das neue Gerät beginnt darum lauter neue.
class Sicherung {
  final Konto konto; // ohne „geheim“
  final String umzug; // beweist dem Server, dass das die neueste Sicherung ist
  final Map<String, Uint8List> _daten;
  const Sicherung._(this.konto, this.umzug, this._daten);

  static Sicherung erstellen(Konto konto, Tresor tresor) => Sicherung._(
        konto,
        base64UrlEncode(Tresor.zufall(32)),
        {
          for (final name in tresor.namen(''))
            if (_dabei(name)) name: tresor.lesen(name)!,
        },
      );

  static const _teile = {
    ...{'ich', 'kontakt', 'name', 'verglichen', 'blockiert', 'gruppe'},
    ...{'frist', 'einstellung', 'profilbild', 'profilbild_an'},
    ...{'status', 'status_an'},
  };
  static bool _dabei(String name) => _teile.contains(name.split('/').first);

  // ---------------------------------------------------------------
  // Passwort
  // ---------------------------------------------------------------

  static const _laenge = 24;

  /// Die App denkt sich das Passwort aus. Wer die Datei hat, kann nämlich in
  /// Ruhe Milliarden Passwörter durchprobieren. Bei 24 zufälligen Zeichen
  /// (rund 118 Bit) ist das aussichtslos, bei selbst erfundenen oft nicht.
  static String neuesPasswort() {
    final zufall = Random.secure();
    return _bloecke([
      for (var i = 0; i < _laenge; i++)
        codeZeichen[zufall.nextInt(codeZeichen.length)],
    ].join());
  }

  /// Kleinbuchstaben, Leerzeichen und Striche sind egal. null = passt nicht.
  static String? passwortLesen(String eingabe) {
    final text = eingabe.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    final gut = text.length == _laenge && text.split('').every(codeZeichen.contains);
    return gut ? _bloecke(text) : null;
  }

  static String _bloecke(String text) => [
        for (var i = 0; i < text.length; i += 4) text.substring(i, i + 4),
      ].join('-');

  // ---------------------------------------------------------------
  // Datei: Kopf, Salz (16), Nonce (12), Geheimtext
  // ---------------------------------------------------------------

  static final _kopf = utf8.encode('FUCHSBAU-SICHERUNG-1\n');

  // Ein einziger Durchgang reicht, weil das Passwort schon reiner Zufall ist.
  static Aes256GcmSiv _schloss(String passwort, Uint8List salz) => Aes256GcmSiv(
        key: Uint8List.fromList(
          Hmac(sha256, salz).convert(utf8.encode(passwort)).bytes,
        ),
      );

  Uint8List verschliessen(String passwort) {
    final salz = Tresor.zufall(16);
    final nonce = Tresor.zufall(12);
    final klar = utf8.encode(jsonEncode({
      'konto': konto.zuJson()..remove('geheim'),
      'umzug': umzug,
      'daten': _daten.map((name, wert) => MapEntry(name, base64Encode(wert))),
    }));
    return Uint8List.fromList([
      ..._kopf,
      ...salz,
      ...nonce,
      ..._schloss(passwort, salz)
          .encrypt(nonce: nonce, plaintext: klar, associatedData: _kopf),
    ]);
  }

  static Sicherung oeffnen(Uint8List datei, String eingabe) {
    final passwort = passwortLesen(eingabe);
    if (passwort == null) {
      throw const SicherungsFehler(
        'Das Passwort hat 24 Zeichen in 6 Blöcken, ohne 0, O, 1, I und L.',
      );
    }
    final k = _kopf.length;
    if (datei.length < k + 44 ||
        base64Encode(Uint8List.sublistView(datei, 0, k)) != base64Encode(_kopf)) {
      throw const SicherungsFehler('Das ist keine Sicherung vom Fuchsbau.');
    }
    try {
      final klar = _schloss(passwort, Uint8List.sublistView(datei, k, k + 16)).decrypt(
        nonce: Uint8List.sublistView(datei, k + 16, k + 28),
        ciphertext: Uint8List.sublistView(datei, k + 28),
        associatedData: _kopf,
      );
      final d = jsonDecode(utf8.decode(klar)) as Map<String, dynamic>;
      return Sicherung._(
        Konto.ausJson({...d['konto'] as Map<String, dynamic>, 'geheim': ''}),
        d['umzug'] as String,
        {
          for (final MapEntry(key: name, value: wert)
              in (d['daten'] as Map<String, dynamic>).entries)
            if (_dabei(name)) name: base64Decode(wert as String),
        },
      );
    } catch (_) {
      throw const SicherungsFehler(
        'Das Passwort ist falsch, oder die Datei ist beschädigt.',
      );
    }
  }

  static const umgezogen = 'umzug/neu';

  /// Der Anfang für den Tresor auf dem neuen Gerät.
  Map<String, Uint8List> get fuerNeuesGeraet => {
        ..._daten,
        // Vielleicht habe ich Bild oder Status inzwischen geändert. Mit „?“
        // bekommen sie alle noch einmal.
        for (final name in _daten.keys)
          if (name.startsWith('profilbild_an/'))
            for (final eintrag in [name, name.replaceFirst('profilbild', 'status')])
              eintrag: utf8.encode('["?","",0]'),
        umgezogen: Uint8List.fromList([1]),
      };
}
