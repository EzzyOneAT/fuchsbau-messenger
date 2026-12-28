import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto/tresor.dart';
import 'leitung.dart';
import 'modelle.dart';
import 'sicherung.dart';

/// Was das alte Gerät dem neuen gibt: das Konto und den geheimen Schlüssel der
/// Identität. Alles andere kommt danach wie eine normale Nachricht.
///
/// Das neue Gerät denkt sich ein Passwort aus (24 Zeichen, rund 118 Bit) und
/// zeigt es an. Man scannt es mit dem alten oder tippt es ab. Der Server sieht
/// es nie. Darum kann er das Paket weder lesen noch ein eigenes unterschieben.
class Koppelung {
  final Konto konto;
  final Map<String, Uint8List> eintraege; // für den neuen Tresor
  const Koppelung(this.konto, this.eintraege);

  static const _anfang = 'fuchsbau-geraet:';

  static String qrText(String passwort) => '$_anfang$passwort';

  /// Liest den QR-Code oder das abgetippte Passwort. null = passt nicht.
  static String? passwortLesen(String text) => Sicherung.passwortLesen(
        text.startsWith(_anfang) ? text.substring(_anfang.length) : text,
      );

  /// Liest nur den QR-Code, damit die Kamera nichts anderes annimmt.
  static String? qrLesen(String text) =>
      text.startsWith(_anfang) ? passwortLesen(text) : null;

  static List<int> _ableiten(String passwort, String wofuer) =>
      Hmac(sha256, utf8.encode('Fuchsbau-Koppeln-1 $wofuer'))
          .convert(utf8.encode(passwort))
          .bytes;

  /// Darunter treffen sich die zwei Geräte am Server.
  static String kennung(String passwort) => [
        for (final b in _ableiten(passwort, 'Kennung'))
          b.toRadixString(16).padLeft(2, '0'),
      ].join();

  static Aes256GcmSiv _schloss(String passwort) =>
      Aes256GcmSiv(key: Uint8List.fromList(_ableiten(passwort, 'Schloss')));

  static final _zusatz = utf8.encode('Fuchsbau-Koppeln-1');

  String verschliessen(String passwort) {
    final nonce = Tresor.zufall(12);
    return base64Encode([
      ...nonce,
      ..._schloss(passwort).encrypt(
        nonce: nonce,
        plaintext: utf8.encode(jsonEncode({
          'konto': konto.zuJson(),
          'eintraege': eintraege.map((name, w) => MapEntry(name, base64Encode(w))),
        })),
        associatedData: _zusatz,
      ),
    ]);
  }

  /// Wirft eine Exception, wenn es verändert wurde oder nicht zum Passwort passt.
  static Koppelung oeffnen(String text, String passwort) {
    final bytes = base64Decode(text);
    final klar = _schloss(passwort).decrypt(
      nonce: Uint8List.sublistView(bytes, 0, 12),
      ciphertext: Uint8List.sublistView(bytes, 12),
      associatedData: _zusatz,
    );
    final d = jsonDecode(utf8.decode(klar)) as Map<String, dynamic>;
    return Koppelung(
      Konto.ausJson(d['konto'] as Map<String, dynamic>),
      (d['eintraege'] as Map<String, dynamic>)
          .map((name, w) => MapEntry(name, base64Decode(w as String))),
    );
  }
}

/// Das neue Gerät wartet am Server, bis das alte sein Konto geschickt hat.
class Koppler {
  Koppler._(this.passwort, this._socket, this._adresse, this._serverCode,
      this._fingerabdruck);

  final String passwort;
  final WebSocket _socket;
  final Uri _adresse;
  final String _serverCode;
  final String _fingerabdruck;

  /// Wirft einen [VerbindungsFehler], wenn das nicht unser Server ist.
  static Future<Koppler> beginnen(Uri adresse, String serverCode) async {
    final fingerabdruck = await Leitung.pruefen(adresse, serverCode);
    final socket = await Leitung.oeffnen(adresse, fingerabdruck);
    final passwort = Sicherung.neuesPasswort();
    socket.add(
      jsonEncode({'typ': 'koppeln', 'id': Koppelung.kennung(passwort)}),
    );
    return Koppler._(passwort, socket, adresse, serverCode, fingerabdruck);
  }

  /// Dauert, bis das Passwort am alten Gerät eingegeben ist.
  Future<Koppelung> warten() async {
    final Object? roh;
    try {
      roh = await _socket.first;
    } on StateError {
      throw const VerbindungsFehler(
        'Die Zeit ist um, oder die Verbindung ging verloren. '
        'Fang bitte noch einmal an.',
      );
    }
    abbrechen();
    try {
      final paket = jsonDecode(roh as String) as Map<String, dynamic>;
      final da = Koppelung.oeffnen(paket['inhalt'] as String, passwort);
      return Koppelung(
        // Dieses Gerät erreicht den Server vielleicht unter einer anderen Adresse.
        da.konto.mitServer(_adresse, _serverCode, _fingerabdruck),
        da.eintraege,
      );
    } catch (_) {
      throw const VerbindungsFehler(
        'Das Konto kam verändert an und wurde verworfen.',
      );
    }
  }

  void abbrechen() => unawaited(_socket.close());
}
