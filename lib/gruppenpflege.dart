import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'gruppe.dart';
import 'gruppen.dart';
import 'krypto/tresor.dart';
import 'postfach.dart';
import 'sprache.dart';

/// Was der Server über eine Gruppe weiß: nur Codes, keine Namen.
class _AmServer {
  _AmServer(Map<String, dynamic> d)
      : id = d['id'] as String,
        chef = d['chef'] as String,
        nr = d['nr'] as int {
    for (final m in (d['mitglieder'] as List).cast<Map<String, dynamic>>()) {
      final code = m['code'] as String;
      staende[code] = Dabei.values[m['stand'] as int];
      if (m['identitaet'] case final String s) schluessel[code] = base64Decode(s);
    }
  }
  final String id;
  final String chef;
  final int nr;
  final staende = <String, Dabei>{};
  final schluessel = <String, Uint8List>{};
}

/// Hält die Gruppen auf diesem Gerät und am Server gleich.
///
/// Geht unterwegs etwas verloren, fällt es beim nächsten Vergleich auf und
/// wird nachgeholt. Darum muss hier nirgends auf eine Antwort gewartet werden.
class Gruppenpflege {
  Gruppenpflege(
    this._postfach, {
    required this._senden,
    required this._schicken,
    required this._melden,
    required this._warten,
  });

  final Postfach _postfach;

  /// Paket an den Server.
  final bool Function(Map<String, dynamic> paket) _senden;

  /// Ende-zu-Ende-verschlüsselt an ein Mitglied. Der Reihe nach.
  final void Function(String an, String gruppe, Map<String, dynamic> inhalt) _schicken;

  /// Kurzer Text für den Nutzer.
  final void Function(String text) _melden;

  /// Bis alles verschlüsselt und abgeschickt ist, was schon ansteht.
  final Future<void> Function() _warten;

  Map<String, _AmServer>? _amServer; // null = noch keine Liste bekommen
  final _gefragt = <String>{};
  final _geantwortet = <String, DateTime>{};
  Timer? _frageUhr;

  Gruppen get _gruppen => _postfach.gruppen;
  String get _ich => _postfach.krypto.code;

  /// Nach einem Verbindungsabbruch.
  void zuruecksetzen() {
    _frageUhr?.cancel();
    _frageUhr = null;
    _amServer = null;
    _gefragt.clear();
  }

  // ---------------------------------------------------------------
  // Was der Nutzer tun kann
  // ---------------------------------------------------------------

  Future<Gruppe> anlegen(String name, String meinName, List<Mitglied> andere) async {
    final gruppe = Gruppe(
      id: base64Url.encode(Tresor.zufall(12)),
      name: Gruppe.saubererName(name, Gruppe.maxName),
      chef: _ich,
      nr: 1,
      beigetreten: true,
      mitglieder: [Mitglied(_ich, meinName, Dabei.ja), ...andere],
    );
    await _gruppen.anlegen(gruppe);
    _verteilen(gruppe);
    return gruppe;
  }

  /// Nur für den Chef.
  Future<void> aendern(
    String id, {
    String? name,
    List<Mitglied> dazu = const [],
    Set<String> weg = const {},
    Map<String, String> namen = const {},
    int amServer = 0,
  }) async {
    final neu = await _postfach.gruppeAendern(
      id,
      (g) => g.chef != _ich
          ? g
          : g.mit(
              name: name == null ? null : Gruppe.saubererName(name, Gruppe.maxName),
              nr: max(g.nr, amServer) + 1,
              mitglieder: [
                for (final m in g.mitglieder)
                  if (!weg.contains(m.code))
                    Mitglied(m.code, namen[m.code] ?? m.name, m.dabei),
                for (final m in dazu)
                  if (!g.hat(m.code)) m,
              ],
            ),
    );
    if (neu != null && neu.chef == _ich) _verteilen(neu);
  }

  /// Hat sich jemand umbenannt, erfahren es auch die in meinen Gruppen, die
  /// ihn nicht als Kontakt haben.
  Future<void> umbenennen(Map<String, String> namen) async {
    for (final g in _gruppen.alle) {
      if (g.chef == _ich &&
          g.mitglieder.any((m) => (namen[m.code] ?? m.name) != m.name)) {
        await aendern(g.id, namen: namen);
      }
    }
  }

  Future<void> beitreten(String id) async {
    await _gruppen.aendern(id, (g) => g.mit(beigetreten: true));
    _senden({'typ': 'gruppe_beitreten', 'id': id});
  }

  /// Austreten oder eine Einladung ablehnen. Beim Chef: auflösen.
  Future<void> verlassen(String id) async {
    if (_gruppen[id]?.chef == _ich) await _gruppen.aufloesen(id);
    await _postfach.gruppeVergessen(id);
    // Mein anderes Gerät soll es von mir erfahren, nicht vom Server.
    await _warten();
    _senden({'typ': 'gruppe_verlassen', 'id': id});
  }

  // ---------------------------------------------------------------
  // Abgleich mit dem Server
  // ---------------------------------------------------------------

  Future<void> liste(List<dynamic> gruppen) async {
    _amServer = {
      for (final g in gruppen.cast<Map<String, dynamic>>())
        g['id'] as String: _AmServer(g),
    };
    await abgleichen();
    // Neuigkeiten vom Chef kommen meist gleich hinterher. Nur wenn nicht,
    // fragen wir ihn danach.
    _frageUhr ??= Timer(const Duration(seconds: 5), _nachfragen);
  }

  Future<void> abgleichen() async {
    final amServer = _amServer;
    if (amServer == null) return;
    for (final g in _gruppen.alle) {
      final s = amServer[g.id];
      if (g.chef == _ich) {
        if (_postfach.zuZweit && _andersGeaendert(g, s)) {
          if (s == null) await _postfach.gruppeVergessen(g.id);
          continue;
        }
        await _alsChef(g, s);
      } else if (s == null || s.chef != g.chef) {
        await _postfach.gruppeVergessen(g.id);
        if (g.beigetreten) {
          _melden(tr(
            'Die Gruppe „{1}“ wurde aufgelöst, oder du wurdest entfernt.',
            [g.name],
          ));
        }
        continue;
      } else {
        await _gruppen.aendern(g.id, (g) => g.mitStaenden(s.staende));
        if (!g.beigetreten) continue;
        if (s.staende[_ich] == Dabei.eingeladen) {
          _senden({'typ': 'gruppe_beitreten', 'id': g.id}); // ging verloren
        }
      }
      // Schlüssel der Mitglieder merken. Krypto rechnet nach, ob sie zu den
      // Codes passen, die der Chef genannt hat.
      for (final m in g.mitglieder) {
        final schluessel = s?.schluessel[m.code];
        if (schluessel == null || m.code == _ich) continue;
        await _postfach.krypto.kontaktMerken(m.code, schluessel);
      }
    }
    for (final s in amServer.values) {
      if (s.chef != _ich || _gruppen[s.id] != null) continue;
      // Vielleicht habe ich sie gerade am anderen Gerät angelegt.
      if (_postfach.zuZweit && !_gruppen.aufgeloest(s.id)) continue;
      _senden({'typ': 'gruppe_verlassen', 'id': s.id}); // ging verloren
    }
    await _gruppen.aufgeloesteVergessen(amServer.keys);
  }

  /// Habe ich meine Gruppe am anderen Gerät geändert oder aufgelöst? Dann kommt
  /// die neue Fassung von dort, und die alte hier darf sie nicht überschreiben.
  bool _andersGeaendert(Gruppe g, _AmServer? s) => s == null
      // Ist schon jemand dabei, dann war sie auch schon am Server.
      ? g.mitglieder.any((m) => m.code != _ich && m.dabei == Dabei.ja)
      : s.nr > g.nr;

  Future<void> _alsChef(Gruppe g, _AmServer? s) async {
    // Kennt der Server eine neuere Fassung, bin ich mit einer alten Sicherung
    // umgezogen. Dann fliegt auch raus, wer inzwischen nicht mehr dabei ist.
    // Dazunehmen lasse ich mir vom Server aber niemanden.
    final veraltet = s != null && s.nr > g.nr;
    final weg = {
      for (final m in g.mitglieder)
        if (s?.staende[m.code] == Dabei.weg ||
            (veraltet && !s.staende.containsKey(m.code)))
          m.code,
    };
    if (weg.isNotEmpty || veraltet) {
      return aendern(g.id, weg: weg, amServer: s?.nr ?? 0);
    }
    if (s != null) {
      await _gruppen.aendern(g.id, (g) => g.mitStaenden(s.staende));
    }
    final gleich = s != null &&
        s.nr == g.nr &&
        s.staende.length == g.mitglieder.length &&
        g.mitglieder.every((m) => s.staende.containsKey(m.code));
    if (!gleich) _setzen(g);
  }

  void _setzen(Gruppe g) => _senden({
        'typ': 'gruppe_setzen',
        'id': g.id,
        'nr': g.nr,
        'mitglieder': [for (final m in g.mitglieder) m.code],
      });

  /// Zuerst der Server, dann alle, die schon dabei sind, und die Neuen zum
  /// Schluss. So kennt jeder die Neuen, bevor die etwas schreiben können.
  void _verteilen(Gruppe g) {
    _setzen(g);
    for (final neu in [false, true]) {
      for (final m in g.mitglieder) {
        if (m.code == _ich || (m.dabei != Dabei.ja) != neu) continue;
        _schicken(m.code, g.id, g.zurNachricht());
      }
    }
  }

  /// Die Liste vom Chef kann verloren gehen, zum Beispiel wenn man länger als
  /// 24 Stunden offline war. Dann bitten wir ihn, sie noch einmal zu schicken.
  void _nachfragen() {
    _frageUhr = null;
    for (final s in _amServer?.values ?? const <_AmServer>[]) {
      final aktuell = (_gruppen[s.id]?.nr ?? 0) >= s.nr;
      final meine = s.chef == _ich;
      if (aktuell || (meine && !_postfach.zuZweit) || !_gefragt.add(s.id)) continue;
      if (meine) {
        _schicken(_postfach.krypto.anderesGeraet, _ich, {'art': 'stand_bitte'});
        continue;
      }
      _schicken(s.chef, s.id, {'art': 'gruppe_bitte', 'gruppe': s.id});
    }
  }

  /// Jemand bittet mich um die Liste. Höchstens eine Antwort pro Minute, damit
  /// mich niemand mit Bitten beschäftigen kann.
  void gebeten(String von, String id) {
    final g = _gruppen[id];
    if (g == null || g.chef != _ich || !g.hat(von)) return;
    final jetzt = DateTime.now();
    final zuletzt = _geantwortet['$von/$id'];
    if (zuletzt != null && jetzt.difference(zuletzt).inSeconds.abs() < 60) return;
    _geantwortet['$von/$id'] = jetzt;
    _schicken(von, id, g.zurNachricht());
  }
}
