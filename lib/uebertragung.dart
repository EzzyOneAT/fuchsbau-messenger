import 'dart:convert';
import 'dart:typed_data';

import 'dateien.dart';
import 'nachricht.dart';
import 'postfach.dart';
import 'sprache.dart';

class _Hochladen {
  _Hochladen(Umschlag erster) : umschlaege = [erster];
  final List<Umschlag> umschlaege; // in einer Gruppe einer pro Mitglied
  int naechstes = 0; // dieses Stück schicken wir als nächstes
  bool begonnen = false;
}

class _Herunterladen {
  _Herunterladen(this.chat, this.von, this.id, this.naechstes);
  final String chat;
  final String von;
  final String id;
  int naechstes; // dieses Stück erwarten wir als nächstes
  int gebeten = 0; // bis hierher haben wir Stücke bestellt
}

/// Bringt Bilder, Aufnahmen und Videos in Stücken zum Server und holt sie von dort.
///
/// Es sind immer nur wenige Stücke gleichzeitig unterwegs. Dadurch kommen
/// Textnachrichten auch während eines großen Bildes sofort durch. Reißt die
/// Verbindung ab, geht es später beim letzten fertigen Stück weiter.
class Uebertragung {
  Uebertragung(this._postfach, this._senden);

  final Postfach _postfach;
  final bool Function(Map<String, dynamic> paket) _senden;

  final _hoch = <String, _Hochladen>{};
  final _runter = <String, _Herunterladen>{};
  final _fortschritt = <String, double>{};
  final _gewollt = <String>{}; // Videos, die der Nutzer angetippt hat

  static const _unterwegs = 8;

  Dateien get _dateien => _postfach.dateien;

  /// 0 bis 1, solange ein Anhang unterwegs ist, sonst null.
  double? fortschritt(String id) => _fortschritt[id];

  /// Nach einem Verbindungsabbruch: alles vergessen und neu anfragen.
  void zuruecksetzen() {
    _hoch.clear();
    _runter.clear();
    _fortschritt.clear();
  }

  // ---------------------------------------------------------------
  // Hochladen
  // ---------------------------------------------------------------

  /// Schickt eine Sendung ab. Gehört ein Anhang dazu, dann zuerst der. Auch
  /// für eine ganze Gruppe wird er nur einmal hochgeladen.
  void abschicken(Umschlag umschlag) {
    if (umschlag.stuecke == 0) {
      _senden(_postfach.paket(umschlag));
      return;
    }
    final id = umschlag.nachricht;
    if (_hoch[id]?.umschlaege case final andere?) {
      if (!andere.contains(umschlag)) andere.add(umschlag);
      return;
    }
    _hoch[id] = _Hochladen(umschlag);
    _fortschritt[id] = 0;
    _senden({
      'typ': 'datei_neu',
      'id': id,
      'an': _postfach.empfaenger(umschlag),
      'stuecke': umschlag.stuecke,
      'frist': _postfach.paket(umschlag)['frist'],
    });
  }

  /// Der Server hat alle Stücke vor [ab].
  void bestaetigt(String id, int ab) {
    final h = _hoch[id];
    if (h == null || ab < 0) return;
    final u = h.umschlaege.first;
    if (!h.begonnen) {
      h.begonnen = true;
      h.naechstes = ab;
    }
    if (ab >= u.stuecke) {
      // Der Anhang ist oben: Jetzt darf die Nachricht mit dem Schlüssel hinterher.
      for (final umschlag in hochladenBeenden(id)) {
        _senden(_postfach.paket(umschlag));
      }
      return;
    }
    _fortschritt[id] = ab / u.stuecke;
    while (h.naechstes < u.stuecke && h.naechstes < ab + _unterwegs) {
      final daten = _dateien.stueckLesen(u.chat, id, h.naechstes);
      if (daten == null) {
        // Inzwischen gelöscht oder abgelaufen.
        hochladenBeenden(id);
        return;
      }
      _senden({
        'typ': 'datei_stueck',
        'id': id,
        'nr': h.naechstes++,
        'daten': base64Encode(daten),
      });
    }
  }

  /// Gibt die Sendungen zurück, die auf diesen Anhang gewartet haben.
  List<Umschlag> hochladenBeenden(String id) {
    _fortschritt.remove(id);
    return _hoch.remove(id)?.umschlaege ?? const [];
  }

  // ---------------------------------------------------------------
  // Herunterladen
  // ---------------------------------------------------------------

  /// Holt alle Anhänge, die noch fehlen.
  Future<void> fehlendeHolen() async {
    for (final (chat, n) in _postfach.fehlendeAnhaenge) {
      await vonSelbstHolen(chat, n);
    }
  }

  /// Ein Video kann 200 MB haben und unterwegs viel Datenvolumen kosten. Darum
  /// kommt es erst, wenn man es antippt. Ist es einmal angefangen, geht es nach
  /// einer Unterbrechung von selbst weiter.
  Future<void> vonSelbstHolen(String chat, Nachricht n) async {
    if (n.anhang is Videodatei &&
        !_gewollt.contains(n.id) &&
        _dateien.vorhanden(chat, n.id) == 0) {
      return;
    }
    await holen(chat, n);
  }

  Future<void> videoHolen(String chat, Nachricht n) {
    _gewollt.add(n.id);
    return holen(chat, n);
  }

  Future<void> holen(String chat, Nachricht n) async {
    final anhang = n.anhang;
    final von = n.quelle ?? n.von ?? chat;
    final name = '$von/${n.id}';
    if (anhang == null || anhang.da || _runter.containsKey(name)) return;
    final da = _dateien.vorhanden(chat, n.id);
    final r = _Herunterladen(chat, von, n.id, da);
    if (da >= anhang.stuecke) return _fertig(r);
    _runter[name] = r;
    _fortschritt[n.id] = da / anhang.stuecke;
    _bitten(r);
  }

  /// Bestellt die nächsten acht Stücke.
  void _bitten(_Herunterladen r) {
    r.gebeten = r.naechstes + _unterwegs;
    _senden({
      'typ': 'datei_holen',
      'von': r.von,
      'id': r.id,
      'ab': r.naechstes,
    });
  }

  /// Ein Stück ist angekommen. Gefälschte Stücke fallen sofort auf.
  Future<void> stueck(String von, String id, int nr, Uint8List daten) async {
    final r = _runter['$von/$id'];
    if (r == null || nr != r.naechstes) return;
    final anhang = _postfach.nachricht(r.chat, id)?.anhang;
    if (anhang == null) {
      // Die Nachricht wurde inzwischen gelöscht.
      _dateien.loeschen(r.chat, id);
      _herunterladenBeenden(r);
      return;
    }
    try {
      _dateien.stueckAnhaengen(r.chat, id, anhang, nr, daten);
    } on DateiFehler {
      await _postfach.anhangVerwerfen(
        r.chat,
        id,
        tr('Ein Anhang war ungültig und wurde verworfen.'),
      );
      _herunterladenBeenden(r);
      return;
    }
    r.naechstes++;
    _fortschritt[id] = r.naechstes / anhang.stuecke;
    if (r.naechstes == anhang.stuecke) {
      await _fertig(r);
    } else if (r.naechstes == r.gebeten) {
      _bitten(r);
    }
  }

  Future<void> _fertig(_Herunterladen r) async {
    await _postfach.anhangIstDa(r.chat, r.id);
    _herunterladenBeenden(r);
  }

  /// Der Server hat den Anhang nicht (mehr).
  Future<void> nichtDa(String von, String id) async {
    final r = _runter['$von/$id'];
    if (r == null) return;
    await _postfach.anhangVerwerfen(
      r.chat,
      id,
      tr('Ein Anhang ist nicht mehr am Server.'),
    );
    _herunterladenBeenden(r);
  }

  /// Erst danach, wenn alles gespeichert ist, darf der Server ihn löschen.
  void _herunterladenBeenden(_Herunterladen r) {
    _runter.remove('${r.von}/${r.id}');
    _fortschritt.remove(r.id);
    _senden({'typ': 'datei_fertig', 'von': r.von, 'id': r.id});
  }
}
