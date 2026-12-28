import 'dart:convert';
import 'dart:typed_data';

import 'blockliste.dart';
import 'gruppe.dart';
import 'krypto/tresor.dart';
import 'verteiler.dart';

/// Hält Einstellungen, Gruppen und Ähnliches auf meinen zwei Geräten gleich.
///
/// Der Tresor meldet jede Änderung. Was auch das andere Gerät wissen muss,
/// reist dann wie eine Nachricht Ende-zu-Ende-verschlüsselt dorthin.
class Abgleich {
  Abgleich(this._tresor, this._geteilt, this._blockliste, {required this.zuZweit}) {
    _tresor.nachAenderung = _geaendert;
  }

  final Tresor _tresor;
  final List<Verteiler> _geteilt;
  final Blockliste _blockliste;

  /// Gibt es gerade ein anderes Gerät?
  final bool Function() zuZweit;

  /// Es gibt etwas zu schicken. Setzt die Verbindung.
  void Function()? faellig;

  final _offen = <String>{};

  /// Mehr passt nicht in eine Nachricht.
  static const maxLaenge = 7800;

  static const _erlaubnis = 'profilbild_an/';

  static final _laufend = RegExp(
    '^((frist|verglichen|blockiert|gruppe|profilbild_an)/|(profilbild|status)/ich\$)',
  );
  // Ein neues Gerät braucht auch, was die Kontakte schon geschickt haben.
  static final _alles = RegExp(
    '^(frist|verglichen|blockiert|gruppe|profilbild_an|profilbild|status)/',
  );

  void _geaendert(Map<String, Uint8List?> vorher) {
    if (!zuZweit()) return;
    for (final MapEntry(key: name, value: alt) in vorher.entries) {
      if (!_laufend.hasMatch(name)) continue;
      final neu = _tresor.lesen(name);
      final gleich = alt == null || neu == null
          ? alt == neu
          // Wann ich wem mein Bild geschickt habe, merkt sich jedes Gerät selbst.
          : name.startsWith(_erlaubnis) ||
              // Wer schon zugestimmt hat, sagt der Server beiden.
              (name.startsWith('gruppe/')
                  ? _fassung(_gruppe(alt)) == _fassung(_gruppe(neu))
                  : base64Encode(alt) == base64Encode(neu));
      if (!gleich) _offen.add(name);
    }
    if (_offen.isNotEmpty) faellig?.call();
  }

  static (int, bool) _fassung(Gruppe g) => (g.nr, g.beigetreten);

  /// Was seit dem letzten Mal dazugekommen ist, in passenden Stücken.
  List<Map<String, dynamic>> offenes() {
    final namen = _offen.toList();
    _offen.clear();
    return _packen(namen);
  }

  /// Ging das Schicken schief, kommt es beim nächsten Mal wieder mit.
  void nochmal(List<Map<String, dynamic>> stuecke) {
    for (final s in stuecke) {
      _offen.addAll((s['daten'] as Map<String, dynamic>).keys);
    }
  }

  List<Map<String, dynamic>> alles() =>
      _packen(_tresor.namen('').where(_alles.hasMatch));

  List<Map<String, dynamic>> _packen(Iterable<String> namen) {
    final stuecke = <Map<String, dynamic>>[];
    var platz = 0;
    for (final name in namen) {
      final bytes = _tresor.lesen(name);
      final wert = bytes == null ? null : base64Encode(bytes);
      final laenge = utf8.encode(name).length + (wert?.length ?? 4) + 6;
      if (laenge > platz) {
        stuecke.add(<String, dynamic>{});
        platz = maxLaenge;
      }
      stuecke.last[name] = wert;
      platz -= laenge;
    }
    return [for (final s in stuecke) {'art': 'stand', 'daten': s}];
  }

  /// Übernimmt, was das andere Gerät geschickt hat. Nur in einer Transaktion.
  /// Gibt die Gruppen zurück, die es nicht mehr gibt.
  List<String> uebernehmen(Map<String, dynamic> daten) {
    final aufgeloest = <String>[];
    for (final MapEntry(key: name, :value) in daten.entries) {
      if (!_alles.hasMatch(name)) continue; // Schlüssel gehen hier nie mit.
      final wert = value == null ? null : base64Decode(value as String);
      final [art, was] = name.split('/');
      switch (art) {
        case 'gruppe' when wert == null:
          aufgeloest.add(was);
        case 'gruppe':
          final neu = _gruppe(wert!);
          final bytes = _tresor.lesen(name);
          final alt = bytes == null ? null : _gruppe(bytes);
          if (alt != null && alt.nr > neu.nr) continue;
          _schreiben(
            name,
            utf8.encode(jsonEncode(neu
                .mit(beigetreten: neu.beigetreten || (alt?.beigetreten ?? false))
                .zuJson())),
          );
        case 'blockiert':
          _blockliste.vomAnderen(was, wert);
        case 'profilbild_an':
          if (wert == null) {
            _schreiben(name, null);
          } else if (_tresor.lesen(name) == null) {
            // Das andere Gerät hat ihm schon alles geschickt.
            for (final v in _geteilt) {
              v.geschickt(was, v.von(Verteiler.ich));
            }
          }
        case 'profilbild' || 'status':
          final v = _geteilt.firstWhere((v) => v.art == art);
          _schreiben(name, wert == null ? null : v.pruefen(wert));
          if (was == Verteiler.ich) v.allesGeschickt();
        default:
          _schreiben(name, wert);
      }
    }
    return aufgeloest;
  }

  static Gruppe _gruppe(Uint8List bytes) =>
      Gruppe.ausJson(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);

  void _schreiben(String name, Uint8List? wert) =>
      _tresor.schreiben(name, wert, melden: false);
}
