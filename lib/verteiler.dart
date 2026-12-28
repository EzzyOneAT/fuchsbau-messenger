import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'krypto/tresor.dart';

/// Etwas Kleines von mir, das alle meine Kontakte haben sollen: das Profilbild
/// oder der Status. Merkt sich, wer den neuesten Stand schon hat.
///
/// Am Server liegt davon nichts. Es reist wie eine Nachricht Ende-zu-Ende
/// verschlüsselt zu jedem Kontakt.
abstract class Verteiler {
  Verteiler(
    this._tresor,
    this._jetzt, {
    required this.art,
    required this.feld,
  });
  final Tresor _tresor;
  final DateTime Function() _jetzt;

  /// So heißt es in den Nachrichten und im Tresor.
  final String art;
  final String feld;

  static const ich = 'ich'; // statt eines Codes: das eigene

  /// So lange hebt der Server etwas auf. Kam bis dahin keine Antwort, ist es
  /// verloren gegangen.
  static const _nochmalNach = Duration(hours: 24);

  Uint8List? von(String code) => _tresor.lesen('$art/$code');

  /// Ein Fingerabdruck. Leer = es gibt nichts.
  static String _summe(Uint8List? wert) =>
      wert == null ? '' : base64Encode(sha256.convert(wert).bytes);

  // ---------------------------------------------------------------
  // Meins
  // ---------------------------------------------------------------

  /// null entfernt es. [kontakte] dürfen es ab jetzt sehen.
  Future<void> setzen(Uint8List? wert, Iterable<String> kontakte) =>
      _tresor.transaktion(() async {
        _tresor.schreiben('$art/$ich', wert);
        kontakte.forEach(_eintragen);
      });

  // Pro Kontakt steht im Tresor: zuletzt geschickt, bestätigt, wann geschickt.
  String _name(String code) => '${art}_an/$code';

  // Gibt es den Eintrag zum Profilbild, darf der Kontakt auch den Rest sehen.
  static String _erlaubnis(String code) => 'profilbild_an/$code';

  static Uint8List _eintrag(String geschickt, String bestaetigt, int zeit) =>
      utf8.encode(jsonEncode([geschickt, bestaetigt, zeit]));

  void _eintragen(String code) {
    if (_tresor.lesen(_erlaubnis(code)) == null) {
      _tresor.schreiben(_erlaubnis(code), _eintrag('', '', 0));
    }
  }

  /// Diesen Kontakt habe ich selbst angefragt oder angenommen. Nur dann
  /// schickt ihm die App von allein etwas. Sonst könnte ein böser Server
  /// einen Kontakt erfinden und es sich so holen.
  Future<void> erlauben(String code, {bool ja = true}) =>
      _tresor.transaktion(() async =>
          ja ? _eintragen(code) : _tresor.schreiben(_erlaubnis(code), null));

  /// Alles, was beim Entfernen eines Kontakts mit weg muss.
  List<String> eintraege(String code) => ['$art/$code', _name(code)];

  (String, String, int)? _stand(String code) {
    if (_tresor.lesen(_erlaubnis(code)) == null) return null;
    final bytes = _tresor.lesen(_name(code));
    if (bytes == null) return ('', '', 0);
    final [geschickt, bestaetigt, zeit] = jsonDecode(utf8.decode(bytes)) as List;
    return (geschickt as String, bestaetigt as String, zeit as int);
  }

  /// Muss dieser Kontakt es (noch einmal) bekommen?
  bool faellig(String code) {
    final stand = _stand(code);
    if (stand == null) return false;
    final (geschickt, bestaetigt, zeit) = stand;
    final summe = _summe(von(ich));
    if (geschickt != summe) return true;
    final her = _jetzt().millisecondsSinceEpoch - zeit;
    return bestaetigt != summe && her.abs() > _nochmalNach.inMilliseconds;
  }

  /// Mein anderes Gerät hat es gerade allen geschickt.
  void allesGeschickt() {
    const anfang = 'profilbild_an/';
    for (final name in _tresor.namen(anfang)) {
      geschickt(name.substring(anfang.length), von(ich));
    }
  }

  Map<String, dynamic> sendung(Uint8List? wert) =>
      {'art': art, feld: wert == null ? null : base64Encode(wert)};

  /// In derselben Transaktion wie das Verschlüsseln.
  void geschickt(String code, Uint8List? wert) => _tresor.schreiben(
        _name(code),
        _eintrag(
          _summe(wert),
          _stand(code)?.$2 ?? '',
          _jetzt().millisecondsSinceEpoch,
        ),
      );

  // ---------------------------------------------------------------
  // Von den anderen. Nur in einer Transaktion.
  // ---------------------------------------------------------------

  /// Prüft, was ein anderer geschickt hat, und gibt es sauber zurück. Wirft
  /// eine Exception, wenn es nicht so aussieht, wie es die App selbst macht.
  Uint8List pruefen(Uint8List roh);

  void empfangen(String von, Map<String, dynamic> inhalt) {
    final text = inhalt[feld] as String?;
    _tresor.schreiben(
      '$art/$von',
      text == null ? null : pruefen(base64Decode(text)),
    );
  }

  /// Sagt dem anderen, was wir von ihm haben.
  Map<String, dynamic> bestaetigung(String von) =>
      {'art': '${art}_ok', 'summe': summe(von)};

  String summe(String von) => _summe(this.von(von));

  void bestaetigt(String von, String summe) {
    final stand = _stand(von);
    if (stand != null) {
      _tresor.schreiben(_name(von), _eintrag(stand.$1, summe, stand.$3));
    }
  }
}
