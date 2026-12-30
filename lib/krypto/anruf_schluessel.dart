import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:libsignal/libsignal.dart';

import '../adpcm.dart';

/// Die Schlüssel für genau einen Anruf. Sie liegen nur im Arbeitsspeicher.
///
/// Beide Geräte würfeln je ein Salz und schicken es sich über den
/// verschlüsselten Chat. Daraus rechnen beide dasselbe aus, der Server kann es
/// nicht. Nach dem Auflegen ist alles weg: Wer den Anruf mitgeschnitten hat,
/// kann ihn auch später nicht öffnen.
class AnrufSchluessel {
  AnrufSchluessel({
    required String id,
    required Uint8List salzAnrufer,
    required Uint8List salzAngerufener,
    required this.binAnrufer,
  }) : _zusatz = utf8.encode('Fuchsbau-Anruf-1/$id') {
    // HKDF nach RFC 5869
    final kern = Hmac(sha256, _zusatz).convert([...salzAnrufer, ...salzAngerufener]);
    List<int> ableiten(String wofuer) =>
        Hmac(sha256, kern.bytes).convert([...utf8.encode(wofuer), 1]).bytes;
    Aes256GcmSiv chiffre(String wofuer) =>
        Aes256GcmSiv(key: Uint8List.fromList(ableiten(wofuer)));
    final (hin, zurueck) = (chiffre('Anrufer'), chiffre('Angerufener'));
    _senden = binAnrufer ? hin : zurueck;
    _empfangen = binAnrufer ? zurueck : hin;
    raum = Digest(ableiten('Raum')).toString();
  }

  static const _kopf = 8; // die Nummer des Pakets
  static const _siegel = 16;

  /// So groß ist jedes Paket, ohne Ausnahme. Der Server prüft es auch.
  static const paket = _kopf + Adpcm.bytes + _siegel;

  final bool binAnrufer;
  final Uint8List _zusatz;
  late final Aes256GcmSiv _senden;
  late final Aes256GcmSiv _empfangen;

  /// Unter dieser Nummer verbindet der Server die beiden Enden.
  late final String raum;

  int _gesendet = 0;
  int _empfangenBis = 0;

  static Uint8List _nonce(int nr) =>
      Uint8List(12)..buffer.asByteData().setUint64(4, nr);

  Uint8List verschliessen(Uint8List rahmen) {
    if (rahmen.length != Adpcm.bytes) throw ArgumentError.value(rahmen.length);
    final nonce = _nonce(++_gesendet); // Jede Nummer gibt es nur einmal.
    return Uint8List(paket)
      ..setRange(0, _kopf, nonce, 4)
      ..setAll(
        _kopf,
        _senden.encrypt(nonce: nonce, plaintext: rahmen, associatedData: _zusatz),
      );
  }

  /// null bei allem, was nicht echt, nicht neu oder nicht für uns ist.
  Uint8List? oeffnen(List<int> daten) {
    if (daten.length != paket) return null;
    final bytes = Uint8List.fromList(daten);
    final nr = ByteData.sublistView(bytes).getUint64(0);
    if (nr <= _empfangenBis) return null; // auch negative (über 2^63)
    try {
      final rahmen = _empfangen.decrypt(
        nonce: _nonce(nr),
        ciphertext: Uint8List.sublistView(bytes, _kopf),
        associatedData: _zusatz,
      );
      _empfangenBis = nr;
      return rahmen;
    } on LibSignalException {
      return null;
    }
  }
}
