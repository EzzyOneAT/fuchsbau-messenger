import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'adpcm.dart';
import 'anrufgeraet.dart';
import 'code.dart';
import 'frist.dart';
import 'krypto/anruf_schluessel.dart';
import 'krypto/tresor.dart';
import 'sprache.dart';
import 'tongeraet.dart';

enum AnrufStand {
  waehlt('Ruft an …'),
  klingeltDort('Es klingelt …'),
  klingelt('Eingehender Anruf'),
  verbindet('Verbindet …'),
  spricht('Verbunden');

  const AnrufStand(this._text);
  final String _text;
  String get text => tr(_text);
}

class Anruf {
  Anruf._(this.id, this.partner, {required this.vonMir})
      : stand = vonMir ? AnrufStand.waehlt : AnrufStand.klingelt;

  final String id;
  final String partner; // Code des Kontakts
  final bool vonMir;
  AnrufStand stand;
  bool stumm = false;
  bool laut = false;

  final _salz = Tresor.zufall(32);
  Uint8List? _anderesSalz;
  Timer? _wecker;
  WebSocket? _leitung;
  final _seitTon = Stopwatch(); // seit dem letzten echten Paket
  final _dauer = Stopwatch();

  Duration get dauer => _dauer.elapsed;
  bool get stockt => _dauer.isRunning && _seitTon.elapsed.inSeconds >= 3;
}

/// Sprachanrufe, Ende-zu-Ende-verschlüsselt. Es gibt immer nur einen.
///
/// Anklingeln, annehmen und auflegen sind normale verschlüsselte Nachrichten.
/// Der Ton läuft über eine eigene Leitung zum Server. Dort meldet sich niemand
/// mit seinem Code an, und jedes Paket ist gleich groß, auch wenn man schweigt
/// oder das Mikrofon aus ist.
class Anrufe extends ChangeNotifier {
  Anrufe({
    required this._schicken,
    required this._oeffnen,
    required this._meinGeraet,
    required this._melden,
    required this._darfKlingeln,
    required this._vorne,
    AnrufGeraet? geraet,
  }) : _geraet = geraet ?? AnrufGeraet();

  /// Schickt dem Kontakt etwas über den verschlüsselten Chat.
  final void Function(String an, Map<String, dynamic> inhalt, Duration gilt)
      _schicken;

  /// Öffnet die Leitung für den Ton. null, wenn es gerade nicht geht.
  final Future<WebSocket?> Function(String raum, int seite) _oeffnen;
  final String Function() _meinGeraet;
  final void Function(String text) _melden;
  final bool Function() _darfKlingeln;
  final bool Function() _vorne;
  final AnrufGeraet _geraet;

  static const _klingelzeit = Duration(seconds: 45);
  static final _idMuster = RegExp(r'^[0-9a-f]{32}$');

  /// So lange darf der Ton wegbleiben, zum Beispiel im Tunnel.
  @visibleForTesting
  var geduld = const Duration(seconds: 20);

  /// Verpasst, seit die App das letzte Mal vorne war.
  int verpasste = 0;

  Anruf? get laufend => _laufend;
  Anruf? _laufend;

  // ---------------------------------------------------------------
  // Knöpfe
  // ---------------------------------------------------------------

  Future<void> anrufen(String partner) async {
    if (_laufend != null) return;
    final id = [
      for (final b in Tresor.zufall(16)) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    final a = _laufend = Anruf._(id, partner, vonMir: true);
    notifyListeners();
    if (!await _mikrofonDa(a)) return _fertig(a);
    _sagen(a, 'start', {'salz': base64Encode(a._salz)});
    _wecken(a, _klingelzeit, () {
      _melden(a.stand == AnrufStand.klingeltDort
          ? tr('Niemand hat abgenommen.')
          : tr(
            'Nicht erreichbar. Vielleicht ist das Gerät aus, oder die App dort '
            'ist älter als 0.12.0.',
          ));
      _verpasst(a);
    });
  }

  Future<void> annehmen() async {
    final a = _laufend;
    if (a == null || a.stand != AnrufStand.klingelt) return;
    a.stand = AnrufStand.verbindet;
    _tun(_geraet.ruhe());
    notifyListeners();
    if (!await _mikrofonDa(a)) {
      if (_laufend == a) auflegen();
      return;
    }
    _sagen(a, 'annehmen', {'salz': base64Encode(a._salz)});
    _wecken(a, geduld, _abgerissen);
  }

  /// Auflegen, ablehnen oder den eigenen Anruf abbrechen.
  void auflegen() {
    final a = _laufend;
    if (a == null) return;
    if (a.vonMir && a._anderesSalz == null) return _verpasst(a);
    _sagen(a, a.stand == AnrufStand.klingelt ? 'ablehnen' : 'ende');
    _fertig(a);
  }

  void stummSetzen(bool wert) {
    _laufend?.stumm = wert;
    notifyListeners();
  }

  void lautSetzen(bool wert) {
    _laufend?.laut = wert;
    _tun(_geraet.lautsprecher(wert));
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Was der andere schickt
  // ---------------------------------------------------------------

  /// [von] ist das Gerät eines Kontakts. Der Inhalt ist echt, aber die App dort
  /// könnte verändert sein.
  void empfangen(String von, Map<String, dynamic> inhalt) {
    final id = inhalt['id'];
    if (id is! String || !_idMuster.hasMatch(id)) return;
    final salz = _salzLesen(inhalt['salz']);
    final a = _laufend;
    if (inhalt['was'] == 'start') {
      if (salz != null) _angerufen(kontoVon(von), id, salz);
      return;
    }
    if (inhalt['verpasst'] != null && !_vorne()) verpasste++;
    if (a == null || a.id != id || a.partner != kontoVon(von)) return;
    final offen = a._anderesSalz == null; // Es hat noch niemand angenommen.
    switch (inhalt['was']) {
      case 'klingelt' when a.stand == AnrufStand.waehlt:
        a.stand = AnrufStand.klingeltDort;
        _tun(_geraet.freizeichen());
        notifyListeners();
      case 'annehmen' when a.vonMir && offen && salz != null:
        a._anderesSalz = salz;
        // Hat er zwei Geräte, klingelt das andere jetzt nicht mehr weiter.
        _sagen(a, 'vergeben', {'geraet': von});
        unawaited(_sprechen(a));
      case 'ablehnen' when a.vonMir && offen:
        final besetzt = inhalt['besetzt'] == true;
        _melden(besetzt ? tr('Gerade besetzt.') : tr('Der Anruf wurde abgelehnt.'));
        // Auch für sein anderes Gerät.
        if (besetzt) return _verpasst(a);
        _sagen(a, 'ende');
        _fertig(a);
      case 'vergeben' when !a.vonMir:
        if (inhalt['geraet'] != _meinGeraet()) {
          _fertig(a); // Mein anderes Gerät war schneller.
        } else if (a.stand == AnrufStand.verbindet && !a._seitTon.isRunning) {
          // Nur, wenn ICH auf „Annehmen“ getippt habe.
          unawaited(_sprechen(a));
        }
      case 'ende':
        if (a._dauer.isRunning) _melden(tr('Anruf beendet.'));
        _fertig(a);
    }
  }

  void _angerufen(String partner, String id, Uint8List salz) {
    final alt = _laufend;
    final beide = alt != null &&
        alt.vonMir &&
        alt.partner == partner &&
        alt._anderesSalz == null;
    if (alt != null && !beide) {
      if (alt.id != id) {
        _sagen(Anruf._(id, partner, vonMir: false), 'ablehnen', {'besetzt': true});
      }
      return;
    }
    if (beide) {
      // Wir rufen uns gerade gegenseitig an. Die kleinere Nummer gilt.
      if (alt.id.compareTo(id) <= 0) return;
      _sagen(alt, 'ende');
      _fertig(alt);
    }
    final a = _laufend = Anruf._(id, partner, vonMir: false).._anderesSalz = salz;
    if (beide) return unawaited(annehmen());
    _sagen(a, 'klingelt');
    _tun(_geraet.klingeln(
      ton: _darfKlingeln(),
      melden: _darfKlingeln() && !_vorne(),
      ablehnen: () {
        if (_laufend == a) auflegen();
      },
    ));
    _wecken(a, _klingelzeit + const Duration(seconds: 5), () => _fertig(a));
    notifyListeners();
  }

  static Uint8List? _salzLesen(Object? text) {
    if (text is! String) return null;
    try {
      final salz = base64Decode(text);
      return salz.length == 32 ? salz : null;
    } on FormatException {
      return null;
    }
  }

  // ---------------------------------------------------------------
  // Sprechen
  // ---------------------------------------------------------------

  Future<void> _sprechen(Anruf a) async {
    final schluessel = AnrufSchluessel(
      id: a.id,
      salzAnrufer: a.vonMir ? a._salz : a._anderesSalz!,
      salzAngerufener: a.vonMir ? a._anderesSalz! : a._salz,
      binAnrufer: a.vonMir,
    );
    a
      ..stand = AnrufStand.verbindet
      .._seitTon.start();
    _wecken(a, geduld, _abgerissen);
    notifyListeners();
    final klein = Adpcm();
    try {
      await _geraet.starten((ton) {
        final leitung = a._leitung;
        if (_laufend != a || leitung?.readyState != WebSocket.open) return;
        // Stumm heißt: Es geht Stille hinaus, im selben Takt und gleich groß.
        final rahmen = klein.verkleinern(a.stumm ? Int16List(ton.length) : ton);
        leitung!.add(schluessel.verschliessen(rahmen));
      });
    } on TonFehler catch (fehler) {
      if (_laufend != a) return;
      _melden(fehler.text);
      return auflegen();
    }
    while (_laufend == a) {
      final leitung = await _oeffnen(schluessel.raum, a.vonMir ? 0 : 1);
      if (_laufend == a && leitung != null) {
        a._leitung = leitung;
        await _zuhoeren(a, leitung, schluessel);
        a._leitung = null;
      }
      unawaited(leitung?.close());
      // Abgerissen? Gleich noch einmal, solange die Geduld reicht.
      if (_laufend == a) await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  Future<void> _zuhoeren(Anruf a, WebSocket leitung, AnrufSchluessel s) async {
    try {
      await for (final daten in leitung.timeout(const Duration(seconds: 6))) {
        if (_laufend != a) return;
        final rahmen = daten is List<int> ? s.oeffnen(daten) : null;
        if (rahmen == null) continue; // gefälscht oder wiederholt
        a._seitTon.reset();
        _wecken(a, geduld, _abgerissen);
        if (!a._dauer.isRunning) {
          a._dauer.start();
          a.stand = AnrufStand.spricht;
          notifyListeners();
        }
        _geraet.spielen(Adpcm.vergroessern(rahmen));
      }
    } on Exception catch (fehler) {
      debugPrint('Anruf: ${fehler.runtimeType}');
    }
  }

  // ---------------------------------------------------------------
  // Ende
  // ---------------------------------------------------------------

  void _abgerissen() {
    _melden(tr('Die Verbindung zum anderen ist abgerissen.'));
    auflegen();
  }

  /// Es kam kein Gespräch zustande. Das steht dann beim anderen im Chat, auch
  /// wenn er erst in ein paar Stunden wieder online ist.
  void _verpasst(Anruf a) {
    _sagen(
      a,
      'ende',
      {'verpasst': DateTime.now().millisecondsSinceEpoch},
      Frist.laengste,
    );
    _fertig(a);
  }

  /// Konto weg oder App zu.
  void abbrechen() {
    final a = _laufend;
    if (a != null) _fertig(a);
  }

  void _fertig(Anruf a) {
    if (_laufend != a) return;
    _laufend = null;
    a._wecker?.cancel();
    a._leitung?.close();
    _tun(_geraet.stopp());
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Hilfen
  // ---------------------------------------------------------------

  /// Darf ich ans Mikrofon, und ist der Anruf dann noch da?
  Future<bool> _mikrofonDa(Anruf a) async {
    try {
      await _geraet.erlauben();
      if (_laufend == a) return true;
      // Die Frage stand noch da, als der andere schon aufgelegt hat.
      if (_laufend == null) _tun(_geraet.stopp());
      return false;
    } on TonFehler catch (fehler) {
      _melden(fehler.text);
      return false;
    }
  }

  void _sagen(
    Anruf a,
    String was, [
    Map<String, dynamic> dazu = const {},
    Duration gilt = _klingelzeit,
  ]) =>
      _schicken(
        a.partner,
        {'art': 'anruf', 'was': was, 'id': a.id, ...dazu},
        gilt,
      );

  void _wecken(Anruf a, Duration nach, void Function() dann) {
    a._wecker?.cancel();
    a._wecker = Timer(nach, dann);
  }

  /// Klingeln und Tuten sind nicht so wichtig: Ohne geht es auch.
  void _tun(Future<void> aufgabe) => unawaited(aufgabe.onError<TonFehler>(
        (fehler, _) => debugPrint('Anruf: ${fehler.text}'),
      ));
}
