import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as jpeg;

import 'bild_saeubern.dart';
import 'krypto/tresor.dart';

/// Bewahrt Profilbilder im Tresor auf und merkt sich, wer meins schon hat.
///
/// Am Server liegt davon nichts. Das Bild reist wie eine Nachricht Ende-zu-Ende
/// verschlüsselt zu jedem Kontakt.
class Profilbilder {
  Profilbilder(this._tresor, this._jetzt);
  final Tresor _tresor;
  final DateTime Function() _jetzt;

  static const ich = 'ich'; // statt eines Codes: mein eigenes Bild
  static const kante = 160; // Breite und Höhe in Bildpunkten
  static const _hoechstens = 5700; // Bytes, passt in eine einzige Nachricht

  /// So lange hebt der Server etwas auf. Kam bis dahin keine Antwort, ist das
  /// Bild verloren gegangen.
  static const _nochmalNach = Duration(hours: 24);

  Uint8List? von(String code) => _tresor.lesen('profilbild/$code');

  /// Ein Fingerabdruck des Bildes. Leer = kein Bild.
  static String _summe(Uint8List? bild) =>
      bild == null ? '' : base64Encode(sha256.convert(bild).bytes);

  // ---------------------------------------------------------------
  // Mein Bild
  // ---------------------------------------------------------------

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

  /// null entfernt das Bild. [kontakte] dürfen es ab jetzt sehen.
  Future<void> setzen(Uint8List? bild, Iterable<String> kontakte) =>
      _tresor.transaktion(() async {
        _tresor.schreiben('profilbild/$ich', bild);
        kontakte.forEach(_eintragen);
      });

  // Pro Kontakt steht im Tresor: zuletzt geschickt, bestätigt, wann geschickt.
  static String _name(String code) => 'profilbild_an/$code';

  void _eintragen(String code) {
    if (_tresor.lesen(_name(code)) == null) _merken(code, '', '', 0);
  }

  void _merken(String code, String geschickt, String bestaetigt, int zeit) =>
      _tresor.schreiben(
        _name(code),
        utf8.encode(jsonEncode([geschickt, bestaetigt, zeit])),
      );

  /// Diesen Kontakt habe ich selbst angefragt oder angenommen. Nur dann
  /// schickt die App ihm von allein mein Bild. Sonst könnte ein böser Server
  /// einen Kontakt erfinden und es sich so holen.
  Future<void> erlauben(String code, {bool ja = true}) =>
      _tresor.transaktion(() async =>
          ja ? _eintragen(code) : _tresor.schreiben(_name(code), null));

  /// Alles, was beim Entfernen eines Kontakts mit weg muss.
  static List<String> eintraege(String code) => ['profilbild/$code', _name(code)];

  (String, String, int)? _stand(String code) {
    final bytes = _tresor.lesen(_name(code));
    if (bytes == null) return null;
    final [geschickt, bestaetigt, zeit] = jsonDecode(utf8.decode(bytes)) as List;
    return (geschickt as String, bestaetigt as String, zeit as int);
  }

  /// Muss dieser Kontakt mein Bild (noch einmal) bekommen?
  bool faellig(String code) {
    final stand = _stand(code);
    if (stand == null) return false;
    final (geschickt, bestaetigt, zeit) = stand;
    final summe = _summe(von(ich));
    if (geschickt != summe) return true;
    final her = _jetzt().millisecondsSinceEpoch - zeit;
    return bestaetigt != summe && her.abs() > _nochmalNach.inMilliseconds;
  }

  static Map<String, dynamic> sendung(Uint8List? bild) =>
      {'art': 'profilbild', 'bild': bild == null ? null : base64Encode(bild)};

  /// In derselben Transaktion wie das Verschlüsseln.
  void geschickt(String code, Uint8List? bild) => _merken(
        code,
        _summe(bild),
        _stand(code)?.$2 ?? '',
        _jetzt().millisecondsSinceEpoch,
      );

  // ---------------------------------------------------------------
  // Bilder der anderen. Nur in einer Transaktion.
  // ---------------------------------------------------------------

  /// Prüft und speichert. Was nicht wie von [packen] aussieht, fliegt raus.
  void empfangen(String von, Map<String, dynamic> inhalt) {
    final text = inhalt['bild'] as String?;
    if (text == null) return _tresor.schreiben('profilbild/$von', null);
    final roh = base64Decode(text);
    final bild = bildSaeubern(roh);
    if (roh.length > _hoechstens || bild.breite > kante || bild.hoehe > kante) {
      throw const FormatException('profilbild');
    }
    _tresor.schreiben('profilbild/$von', bild.bytes);
  }

  Map<String, dynamic> bestaetigung(String von) =>
      {'art': 'profilbild_ok', 'summe': _summe(this.von(von))};

  void bestaetigt(String von, Map<String, dynamic> inhalt) {
    final stand = _stand(von);
    if (stand != null) _merken(von, stand.$1, inhalt['summe'] as String, stand.$3);
  }
}
