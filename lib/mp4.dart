import 'dart:math';
import 'dart:typed_data';

import 'quelle.dart';
import 'sprache.dart';

/// Das Video kann nicht verschickt oder angezeigt werden. Den Text kann man
/// direkt anzeigen.
class FilmFehler implements Exception {
  final String _text;
  const FilmFehler(this._text);
  String get text => tr(_text);
  @override
  String toString() => 'FilmFehler: $text';
}

const _kaputt = FilmFehler('Das Video ist beschädigt.');
const _unbekannt = FilmFehler(
  'Dieses Video ist ungewöhnlich aufgebaut. Das geht leider nicht.',
);

/// Ein Video im Format MP4 oder MOV, gelesen, aber noch nicht gesäubert.
///
/// So eine Datei besteht aus „Kästen“. In `moov` steht, wo jedes einzelne Bild
/// und jedes Stück Ton liegt. Daneben stecken dort Ort, Datum, Handymodell und
/// manchmal eigene Spuren mit GPS-Punkten. Wir lesen nur, was man zum
/// Abspielen braucht, und bauen daraus in [saeubern] eine ganz neue Datei.
/// Alles andere kennt sie gar nicht. Bild und Ton werden dabei NICHT neu
/// komprimiert.
class Film {
  Film._(this._bild, this._ton, {required this.tonFehlt});

  final _Spur _bild;
  final _Spur? _ton;

  /// Es gibt Ton, aber in einem Format, das wir nicht weitergeben.
  final bool tonFehlt;

  static const hoechstens = 200 * 1000 * 1000; // Bytes, fertig gesäubert
  static const laengstens = Duration(hours: 6);
  static const _maxMoov = 32 * 1024 * 1024;

  static Future<Film> lesen(Quelle roh) async {
    final quelle = Vorausleser(roh);
    try {
      return await _lesen(quelle);
    } on RangeError {
      throw _kaputt;
    } on QuelleFehler {
      throw const FilmFehler('Das Video konnte nicht gelesen werden.');
    }
  }

  static Future<Film> _lesen(Quelle quelle) async {
    Uint8List? moov;
    for (var ab = 0; ab + 8 <= quelle.laenge && moov == null;) {
      final kopf = ByteData.sublistView(
        await quelle.lesen(ab, min(16, quelle.laenge - ab)),
      );
      var groesse = kopf.getUint32(0);
      var anfang = 8;
      if (groesse == 1) {
        if (kopf.getUint32(8) >= 1 << 20) throw _kaputt;
        groesse = kopf.getUint32(8) << 32 | kopf.getUint32(12);
        anfang = 16;
      } else if (groesse == 0) {
        groesse = quelle.laenge - ab;
      }
      final name = _name(kopf, 4);
      if (ab == 0 && name != 'ftyp' && name != 'moov' && name != 'mdat' && name != 'wide') {
        throw const FilmFehler(
          'Dieses Format geht nicht. Erlaubt sind MP4 und MOV.',
        );
      }
      if (groesse < anfang) throw _kaputt;
      if (name == 'moof') throw _unbekannt; // für das Streamen zerstückelt
      if (name == 'moov') {
        if (groesse > _maxMoov) throw _unbekannt;
        moov = await quelle.lesen(ab + anfang, groesse - anfang);
      }
      ab += groesse;
    }
    if (moov == null) throw _kaputt;

    final kaesten = _kaesten(moov);
    if (kaesten.any((k) => k.name == 'mvex')) throw _unbekannt;
    final mvhd = _finden(kaesten, 'mvhd');
    final filmTakt =
        ByteData.sublistView(mvhd).getUint32(mvhd[0] == 1 ? 20 : 12);
    if (filmTakt == 0) throw _kaputt;

    _Spur? bild, ton;
    var tonFehlt = false;
    for (final k in kaesten.where((k) => k.name == 'trak')) {
      final art = _Spur.art(k.inhalt);
      if (art == 'vide' && bild == null) {
        bild = _Spur.lesen(k.inhalt, quelle, filmTakt, istBild: true);
      } else if (art == 'soun' && ton == null) {
        ton = _Spur.lesen(k.inhalt, quelle, filmTakt, istBild: false);
        tonFehlt = ton == null;
      }
    }
    if (bild == null) {
      throw const FilmFehler(
        'Dieses Videoformat geht nicht. Erlaubt sind H.264 und H.265.',
      );
    }
    final film = Film._(bild, ton, tonFehlt: tonFehlt && ton == null);
    if (film.schnitte.isEmpty) throw _unbekannt;
    return film;
  }

  /// Dasselbe mit den verkleinerten Bildern aus [klein]. Der Ton bleibt, wie
  /// er war. [von] ist die Stelle, an der [klein] im Original beginnt.
  Film mitBildern(Film klein, Duration von, Duration bis) => Film._(
        klein._bild,
        _ton?.ausschnitt(von.inMicroseconds, bis.inMicroseconds),
        tonFehlt: tonFehlt,
      );

  /// So groß sieht man es, also schon richtig gedreht.
  int get breite => _bild.drehung.isOdd ? _bild.hoehe : _bild.breite;
  int get hoehe => _bild.drehung.isOdd ? _bild.breite : _bild.hoehe;

  /// Im Uhrzeigersinn, in Grad. So speichern Handys hochkant gefilmte Videos.
  int get drehung => _bild.drehung * 90;

  /// H.265 läuft nicht auf jedem Gerät.
  bool get h265 => _bild.hevc;

  double get bilderProSekunde {
    final us = _bild.ende - _bild.zeit(0);
    return us <= 0 ? 30 : _bild.anzahl * 1e6 / us;
  }

  late final Duration dauer = Duration(microseconds: _bild.ende);

  /// Nur an diesen Stellen kann ein Video beginnen. Bei einem Handy gibt es
  /// etwa jede Sekunde eine. Würden wir dazwischen schneiden, müssten die
  /// Bilder davor versteckt mitgeschickt werden.
  late final List<Duration> schnitte = [
    for (var i = 0; i < _bild.anzahl; i++)
      if (_bild.allein(i) && _bild.zeit(i) >= -_toleranz)
        Duration(microseconds: max(0, _bild.zeit(i))),
  ]..sort();

  /// So groß wird der Ausschnitt ungefähr, in Bytes.
  int groesse(Duration von, Duration bis) {
    var summe = 0;
    for (final spur in [_bild, ?_ton]) {
      for (var i = 0; i < spur.anzahl; i++) {
        final us = spur.zeit(i);
        if (us >= von.inMicroseconds - _toleranz && us < bis.inMicroseconds) {
          summe += spur.laengen[i];
        }
      }
    }
    return summe;
  }

  /// Baut aus dem Ausschnitt ein neues Video ohne Zusatzdaten. [von] sollte
  /// eine der Stellen aus [schnitte] sein, sonst gilt die davor.
  ///
  /// Auch ein empfangenes Video geht hier durch, bevor ein Player es sieht.
  Future<SauberesVideo> saeubern({Duration? von, Duration? bis}) async {
    final erste = schnitte.lastWhere(
      (s) => s <= (von ?? Duration.zero),
      orElse: () => schnitte.first,
    );
    try {
      return await _Neubau(this, erste.inMicroseconds, bis?.inMicroseconds)
          .bauen();
    } on RangeError {
      throw _kaputt;
    } on QuelleFehler {
      throw const FilmFehler('Das Video konnte nicht gelesen werden.');
    }
  }
}

const _toleranz = 1000; // Mikrosekunden, beim Umrechnen wird gerundet

/// Ein geprüftes Video ohne versteckte Zusatzdaten. Es gibt es so noch gar
/// nicht am Stück: Der neue Anfang liegt im Arbeitsspeicher, und für alles
/// andere merken wir uns nur, wo es in der alten Datei steht.
class SauberesVideo implements Quelle {
  SauberesVideo._(
    this._kopf,
    this._teile, {
    required this.breite,
    required this.hoehe,
    required this.dauer,
  }) : laenge = _kopf.length + _teile.summe;

  final Uint8List _kopf;
  final _Teile _teile;
  final int breite; // so, wie es angezeigt wird
  final int hoehe;
  final Duration dauer;

  @override
  final int laenge;

  @override
  Future<Uint8List> lesen(int ab, int anzahl) async {
    if (ab < 0 || anzahl < 0 || ab + anzahl > laenge) throw const QuelleFehler();
    final ergebnis = Uint8List(anzahl);
    var da = 0;
    if (ab < _kopf.length) {
      da = min(anzahl, _kopf.length - ab);
      ergebnis.setRange(0, da, _kopf, ab);
    }
    var nr = da < anzahl ? _teile.suchen(ab + da - _kopf.length) : 0;
    while (da < anzahl) {
      final innen = ab + da - _kopf.length - _teile.neu[nr];
      final laenge = min(anzahl - da, _teile.laengen[nr] - innen);
      final quelle = _teile.quellen[nr];
      ergebnis.setRange(
        da,
        da + laenge,
        await quelle.lesen(_teile.alt[nr] + innen, laenge),
      );
      da += laenge;
      nr++;
    }
    return ergebnis;
  }

  @override
  Future<void> schliessen() async {
    for (final quelle in {..._teile.quellen}) {
      await quelle.schliessen();
    }
  }
}

/// Welche Stellen der alten Datei hintereinander die neue ergeben.
class _Teile {
  final quellen = <Quelle>[];
  final alt = <int>[];
  final neu = <int>[];
  final laengen = <int>[];
  int summe = 0;

  void dazu(Quelle quelle, int ab, int laenge) {
    if (laenge == 0) return;
    if (quellen.isNotEmpty &&
        identical(quellen.last, quelle) &&
        alt.last + laengen.last == ab) {
      laengen.last += laenge;
    } else {
      quellen.add(quelle);
      alt.add(ab);
      neu.add(summe);
      laengen.add(laenge);
    }
    summe += laenge;
  }

  int suchen(int stelle) {
    var links = 0, rechts = neu.length - 1;
    while (links < rechts) {
      final mitte = (links + rechts + 1) ~/ 2;
      neu[mitte] <= stelle ? links = mitte : rechts = mitte - 1;
    }
    return links;
  }
}

// ---------------------------------------------------------------
// Kästen: Länge, Name, Inhalt. Im Inhalt können weitere stecken.
// ---------------------------------------------------------------

typedef _Kasten = ({String name, Uint8List inhalt});

String _name(ByteData d, int ab) => String.fromCharCodes([
      for (var i = 0; i < 4; i++) d.getUint8(ab + i),
    ]);

List<_Kasten> _kaesten(Uint8List b, [int ab = 0]) {
  final d = ByteData.sublistView(b);
  final liste = <_Kasten>[];
  while (ab + 8 <= b.length) {
    final groesse = d.getUint32(ab);
    // Manche Programme hängen vier Nullen ans Ende.
    if (groesse == 0) break;
    if (groesse < 8 || ab + groesse > b.length) throw _kaputt;
    liste.add((
      name: _name(d, ab + 4),
      inhalt: Uint8List.sublistView(b, ab + 8, ab + groesse),
    ));
    ab += groesse;
  }
  return liste;
}

Uint8List? _suchen(List<_Kasten> kaesten, String name) =>
    kaesten.where((k) => k.name == name).firstOrNull?.inhalt;

Uint8List _finden(List<_Kasten> kaesten, String name) =>
    _suchen(kaesten, name) ?? (throw _kaputt);

Uint8List _kasten(String name, List<List<int>> inhalt) {
  final laenge = inhalt.fold(8, (summe, teil) => summe + teil.length);
  final neu = BytesBuilder(copy: false)
    ..add(_u32([laenge]))
    ..add(name.codeUnits);
  inhalt.forEach(neu.add);
  return neu.takeBytes();
}

Uint8List _u32(List<int> zahlen) {
  final d = ByteData(zahlen.length * 4);
  for (var i = 0; i < zahlen.length; i++) {
    d.setUint32(i * 4, zahlen[i]);
  }
  return d.buffer.asUint8List();
}

Uint8List _u16(List<int> zahlen) {
  final d = ByteData(zahlen.length * 2);
  for (var i = 0; i < zahlen.length; i++) {
    d.setUint16(i * 2, zahlen[i]);
  }
  return d.buffer.asUint8List();
}

// ---------------------------------------------------------------
// Eine Spur: alle Bilder oder der ganze Ton.
// ---------------------------------------------------------------

class _Spur {
  _Spur._({
    required this.quelle,
    required this.takt,
    required this.eintrag,
    required this.stellen,
    required this.laengen,
    required this.zeiten,
    required this.anzeigen,
    required this.start,
    required this.versatz,
    required this.ende,
    this.einzeln,
    this.breite = 0,
    this.hoehe = 0,
    this.drehung = 0,
    this.hevc = false,
    this.laengenfeld = 0,
  });

  final Quelle quelle;
  final int takt; // so viele Schritte hat eine Sekunde
  final Uint8List eintrag; // womit der Player die Spur versteht, neu gebaut
  final List<int> stellen; // wo jedes Stück liegt
  final List<int> laengen;
  final List<int> zeiten; // wann es ausgepackt wird. Eines mehr: das Ende.
  final List<int> anzeigen; // wann man es sieht oder hört

  /// Was davor kommt, soll niemand sehen. Zum Beispiel, weil es jemand am
  /// Handy schon weggeschnitten hat.
  final int start;
  final int versatz; // Mikrosekunden
  final int ende; // Mikrosekunden

  final Set<int>? einzeln; // Bilder, die ohne die davor auskommen
  final int breite;
  final int hoehe;
  final int drehung; // Viertel im Uhrzeigersinn
  final bool hevc;
  final int laengenfeld;

  int get anzahl => stellen.length;
  bool allein(int i) => einzeln?.contains(i) ?? true;

  int zeit(int i) =>
      ((anzeigen[i] - start) * 1000000 / takt).round() + versatz;

  _Spur ausschnitt(int von, int bis) => _Spur._(
        quelle: quelle,
        takt: takt,
        eintrag: eintrag,
        stellen: stellen,
        laengen: laengen,
        zeiten: zeiten,
        anzeigen: anzeigen,
        start: start,
        versatz: versatz - von,
        ende: min(ende, bis) - von,
      );

  static const _meiste = 500 * 1000;

  static String art(Uint8List trak) {
    final hdlr = _suchen(
      _kaesten(_suchen(_kaesten(trak), 'mdia') ?? Uint8List(0)),
      'hdlr',
    );
    return hdlr == null ? '' : _name(ByteData.sublistView(hdlr), 8);
  }

  /// null, wenn das Format nicht auf unserer Liste steht.
  static _Spur? lesen(
    Uint8List trak,
    Quelle quelle,
    int filmTakt, {
    required bool istBild,
  }) {
    final aussen = _kaesten(trak);
    final mdia = _kaesten(_finden(aussen, 'mdia'));
    final stbl = _kaesten(
      _finden(_kaesten(_finden(mdia, 'minf')), 'stbl'),
    );

    final stsd = _finden(stbl, 'stsd');
    final formate = _kaesten(stsd, 8);
    if (formate.length != 1) return null;
    final format = istBild
        ? _Format.bild(formate.single)
        : _Format.ton(formate.single);
    if (format == null) return null;

    final mdhd = _finden(mdia, 'mdhd');
    final takt = ByteData.sublistView(mdhd).getUint32(mdhd[0] == 1 ? 20 : 12);
    if (takt == 0) throw _kaputt;

    final laengen = _laengen(stbl);
    final anzahl = laengen.length;
    if (anzahl == 0) return istBild ? throw _kaputt : null;
    final stellen = _stellen(stbl, laengen, quelle.laenge);
    final zeiten = _zeiten(_finden(stbl, 'stts'), anzahl);
    final anzeigen = zeiten.sublist(0, anzahl);
    if (_suchen(stbl, 'ctts') case final ctts?) {
      final d = ByteData.sublistView(ctts);
      var i = 0;
      for (var n = 0; n < d.getUint32(4) && i < anzahl; n++) {
        final wert = d.getInt32(12 + n * 8);
        for (var k = d.getUint32(8 + n * 8); k > 0 && i < anzahl; k--) {
          anzeigen[i++] += wert;
        }
      }
    }
    Set<int>? einzeln;
    if (_suchen(stbl, 'stss') case final stss? when istBild) {
      final d = ByteData.sublistView(stss);
      if (d.getUint32(4) > anzahl) throw _kaputt;
      einzeln = {
        for (var n = 0; n < d.getUint32(4); n++) d.getUint32(8 + n * 4) - 1,
      };
    }

    // Der Schnitt: höchstens eine Pause am Anfang und ein Ausschnitt.
    var start = 0, versatz = 0;
    int? bis;
    final edts = _suchen(aussen, 'edts');
    if (edts != null && _suchen(_kaesten(edts), 'elst') != null) {
      final elst = _finden(_kaesten(edts), 'elst');
      final d = ByteData.sublistView(elst);
      final lang = elst[0] == 1;
      final eintraege = [
        for (var n = 0; n < min(d.getUint32(4), 4); n++)
          lang
              ? (d.getInt64(8 + n * 20), d.getInt64(16 + n * 20))
              : (d.getUint32(8 + n * 12), d.getInt32(12 + n * 12)),
      ];
      if (eintraege.firstOrNull case (final pause, -1)?) {
        versatz = (pause * 1000000 / filmTakt).round();
        eintraege.removeAt(0);
      }
      if (eintraege.length > 1) throw _unbekannt;
      if (eintraege.firstOrNull case (final dauer, final ab)?) {
        if (ab < 0) throw _unbekannt;
        start = ab;
        if (dauer > 0) bis = versatz + (dauer * 1000000 / filmTakt).round();
      }
    }

    var ende = 0;
    for (var i = 0; i < anzahl; i++) {
      ende = max(ende, anzeigen[i] + zeiten[i + 1] - zeiten[i]);
    }
    ende = ((ende - start) * 1000000 / takt).round() + versatz;
    final schluss = zeiten.last + anzeigen.reduce(max).abs() + start;
    final grenze = Film.laengstens.inMicroseconds;
    if (ende > grenze || versatz > grenze || schluss >= 1 << 31) {
      throw const FilmFehler('Das Video ist zu lang.');
    }

    return _Spur._(
      quelle: quelle,
      takt: takt,
      eintrag: format.eintrag,
      stellen: stellen,
      laengen: laengen,
      zeiten: zeiten,
      anzeigen: anzeigen,
      start: start,
      versatz: versatz,
      ende: bis == null ? ende : min(ende, bis),
      einzeln: einzeln,
      breite: format.breite,
      hoehe: format.hoehe,
      drehung: istBild ? _drehung(_finden(aussen, 'tkhd')) : 0,
      hevc: format.hevc,
      laengenfeld: format.laengenfeld,
    );
  }

  static int _drehung(Uint8List tkhd) {
    final d = ByteData.sublistView(tkhd);
    final ab = tkhd[0] == 1 ? 52 : 40;
    final a = d.getInt32(ab), b = d.getInt32(ab + 4);
    if (a == 0 && b != 0) return b > 0 ? 1 : 3;
    return a < 0 ? 2 : 0;
  }

  static List<int> _laengen(List<_Kasten> stbl) {
    final d = ByteData.sublistView(_finden(stbl, 'stsz'));
    final alle = d.getUint32(4);
    final anzahl = d.getUint32(8);
    if (anzahl > _meiste) throw _unbekannt;
    return [
      for (var i = 0; i < anzahl; i++) alle != 0 ? alle : d.getUint32(12 + i * 4),
    ];
  }

  static List<int> _stellen(
    List<_Kasten> stbl,
    List<int> laengen,
    int dateilaenge,
  ) {
    final stco = _suchen(stbl, 'stco');
    final d = ByteData.sublistView(stco ?? _finden(stbl, 'co64'));
    final gruppen = d.getUint32(4);
    final zuordnung = ByteData.sublistView(_finden(stbl, 'stsc'));
    final eintraege = zuordnung.getUint32(4);
    final stellen = <int>[];
    var eintrag = 0;
    for (var g = 1; g <= gruppen && stellen.length < laengen.length; g++) {
      while (eintrag + 1 < eintraege &&
          zuordnung.getUint32(8 + (eintrag + 1) * 12) <= g) {
        eintrag++;
      }
      if (zuordnung.getUint32(16 + eintrag * 12) != 1) throw _unbekannt;
      var stelle =
          stco != null ? d.getUint32(4 + g * 4) : d.getInt64(g * 8);
      for (var n = zuordnung.getUint32(12 + eintrag * 12);
          n > 0 && stellen.length < laengen.length;
          n--) {
        final laenge = laengen[stellen.length];
        if (stelle < 0 || laenge == 0 || stelle + laenge > dateilaenge) {
          throw _kaputt;
        }
        stellen.add(stelle);
        stelle += laenge;
      }
    }
    if (stellen.length != laengen.length) throw _kaputt;
    return stellen;
  }

  static List<int> _zeiten(Uint8List stts, int anzahl) {
    final d = ByteData.sublistView(stts);
    final zeiten = [0];
    for (var n = 0; n < d.getUint32(4) && zeiten.length <= anzahl; n++) {
      final schritt = d.getUint32(12 + n * 8);
      if (schritt > 1 << 30) throw _kaputt;
      for (var k = d.getUint32(8 + n * 8); k > 0 && zeiten.length <= anzahl; k--) {
        zeiten.add(zeiten.last + schritt);
      }
    }
    if (zeiten.length != anzahl + 1) throw _kaputt;
    return zeiten;
  }
}

// ---------------------------------------------------------------
// Womit ein Player die Spur auspackt. Auch das bauen wir neu.
// ---------------------------------------------------------------

class _Format {
  const _Format(
    this.eintrag, {
    this.breite = 0,
    this.hoehe = 0,
    this.hevc = false,
    this.laengenfeld = 0,
  });

  final Uint8List eintrag;
  final int breite;
  final int hoehe;
  final bool hevc;
  final int laengenfeld; // So viele Bytes sagen, wie lang ein Teil ist.

  static _Format? bild(_Kasten alt) {
    final hevc = alt.name == 'hvc1' || alt.name == 'hev1';
    if (!hevc && alt.name != 'avc1' && alt.name != 'avc3') return null;
    final d = ByteData.sublistView(alt.inhalt);
    final breite = d.getUint16(24), hoehe = d.getUint16(26);
    // Mehr als 8K soll niemandem den Speicher füllen.
    if (breite < 16 || hoehe < 16 || breite * hoehe > 8192 * 4352) {
      throw const FilmFehler('Das Video hat zu viele Bildpunkte.');
    }
    final kaesten = _kaesten(alt.inhalt, 78);
    final (regeln, laengenfeld) = hevc
        ? _hvcC(_finden(kaesten, 'hvcC'))
        : _avcC(_finden(kaesten, 'avcC'));
    return _Format(
      _kasten(alt.name, [
        _u32([0, 1, 0, 0, 0, 0]), // Die 1 heißt: liegt in dieser Datei.
        _u16([breite, hoehe]),
        _u32([72 << 16, 72 << 16, 0]),
        _u16([1]),
        Uint8List(32), // Hier stünde der Name des Programms.
        _u16([24, 0xFFFF]),
        _kasten(hevc ? 'hvcC' : 'avcC', [regeln]),
        ?_farben(_suchen(kaesten, 'colr')),
        // Form der Bildpunkte und Helligkeit bei HDR. Das sind nur Zahlen.
        for (final (name, laenge) in const [('pasp', 8), ('mdcv', 24), ('clli', 4)])
          if (_suchen(kaesten, name) case final k? when k.length == laenge)
            _kasten(name, [k]),
      ]),
      breite: breite,
      hoehe: hoehe,
      hevc: hevc,
      laengenfeld: laengenfeld,
    );
  }

  /// Nur die drei Kennzahlen, kein eingebettetes Farbprofil.
  static Uint8List? _farben(Uint8List? colr) {
    if (colr == null || colr.length < 10) return null;
    final art = _name(ByteData.sublistView(colr), 0);
    if (art != 'nclx' && art != 'nclc') return null;
    final voll = art == 'nclx' && colr.length > 10 && colr[10] & 0x80 != 0;
    return _kasten('colr', [
      'nclx'.codeUnits,
      Uint8List.sublistView(colr, 4, 10),
      [voll ? 0x80 : 0],
    ]);
  }

  /// Ein Teil mit Länge davor. Erlaubt sind nur die Baupläne selbst.
  static (Uint8List, int) _plan(Uint8List b, int ab, bool Function(int art) passt) {
    final laenge = b[ab] << 8 | b[ab + 1];
    final ende = ab + 2 + laenge;
    if (laenge < 2 || laenge > 4096 || !passt(b[ab + 2])) throw _kaputt;
    return (Uint8List.sublistView(b, ab, ende), ende);
  }

  static (Uint8List, int) _avcC(Uint8List b) {
    final neu = BytesBuilder()..add(Uint8List.sublistView(b, 0, 6));
    var ab = 6;
    for (var n = b[5] & 0x1F; n > 0; n--) {
      final (teil, ende) = _plan(b, ab, (art) => art & 0x1F == 7);
      neu.add(teil);
      ab = ende;
    }
    final anzahl = b[ab++];
    neu.addByte(anzahl);
    for (var n = anzahl; n > 0; n--) {
      final (teil, ende) = _plan(b, ab, (art) => art & 0x1F == 8);
      neu.add(teil);
      ab = ende;
    }
    // Bei den besseren Profilen stehen danach noch drei Kennzahlen.
    if (ab + 4 <= b.length && const {100, 110, 122, 144}.contains(b[1])) {
      neu.add([b[ab], b[ab + 1], b[ab + 2], 0]);
    }
    return (neu.takeBytes(), (b[4] & 3) + 1);
  }

  static (Uint8List, int) _hvcC(Uint8List b) {
    final teile = BytesBuilder();
    var gruppen = 0;
    var ab = 23;
    for (var g = b[22]; g > 0; g--) {
      final art = b[ab] & 0x3F;
      final anzahl = b[ab + 1] << 8 | b[ab + 2];
      // VPS, SPS, PPS. Hier könnten auch freie Texte stehen.
      final erlaubt = art >= 32 && art <= 34;
      if (erlaubt) {
        gruppen++;
        teile.add(Uint8List.sublistView(b, ab, ab + 3));
      }
      ab += 3;
      for (var n = anzahl; n > 0; n--) {
        if (erlaubt) {
          final (teil, ende) = _plan(b, ab, (x) => x >> 1 & 0x3F == art);
          teile.add(teil);
          ab = ende;
        } else {
          ab += 2 + (b[ab] << 8 | b[ab + 1]);
        }
      }
    }
    return (
      Uint8List.fromList([...b.sublist(0, 22), gruppen, ...teile.takeBytes()]),
      (b[21] & 3) + 1,
    );
  }

  /// Nur AAC. Das nehmen alle Handys.
  static _Format? ton(_Kasten alt) {
    if (alt.name != 'mp4a') return null;
    final d = ByteData.sublistView(alt.inhalt);
    final fassung = d.getUint16(8);
    if (fassung > 1) return null;
    final kaesten = _kaesten(alt.inhalt, fassung == 1 ? 44 : 28);
    final esds = _suchen(kaesten, 'esds') ??
        _suchen(_kaesten(_suchen(kaesten, 'wave') ?? Uint8List(0)), 'esds');
    final plan = esds == null ? null : _aacPlan(esds);
    if (plan == null) return null;
    final inneres = [
      4, 13 + 2 + plan.length, 0x40, 0x15, // AAC
      ...List.filled(11, 0),
      5, plan.length, ...plan,
    ];
    return _Format(_kasten('mp4a', [
      _u32([0, 1, 0, 0]),
      _u16([d.getUint16(16), 16, 0, 0]),
      _u32([d.getUint32(24)]),
      _kasten('esds', [
        _u32([0]),
        [3, 3 + inneres.length + 3, 0, 0, 0, ...inneres, 6, 1, 2],
      ]),
    ]));
  }

  /// Sucht in den verschachtelten Angaben die paar Bytes, die AAC beschreiben.
  static Uint8List? _aacPlan(Uint8List esds) {
    var ab = 4;
    (int, int) teil() {
      final art = esds[ab++];
      var laenge = 0;
      for (var n = 0; n < 4; n++) {
        final b = esds[ab++];
        laenge = laenge << 7 | b & 0x7F;
        if (b & 0x80 == 0) break;
      }
      return (art, laenge);
    }

    if (teil().$1 != 3) return null;
    final merkmale = esds[ab + 2];
    ab += 3;
    if (merkmale & 0x80 != 0) ab += 2;
    if (merkmale & 0x40 != 0) ab += 1 + esds[ab];
    if (merkmale & 0x20 != 0) ab += 2;
    if (teil().$1 != 4 || esds[ab] != 0x40) return null;
    ab += 13;
    final (art, laenge) = teil();
    if (art != 5 || laenge < 2 || laenge > 64) return null;
    return Uint8List.sublistView(esds, ab, ab + laenge);
  }
}

// ---------------------------------------------------------------
// Im Bild selbst: lauter Teile (NAL), jedes mit einer Kennzahl.
// ---------------------------------------------------------------

/// Darf dieser Teil bleiben? Zwischen den Bilddaten können freie Texte stehen,
/// zum Beispiel das Programm, die Uhrzeit oder der Ort.
bool _nalErlaubt(Uint8List anfang, bool hevc) {
  if (hevc) {
    if (anfang.length < 2) return false;
    final ebene = (anfang[0] & 1) << 5 | anfang[1] >> 3;
    return switch (anfang[0] >> 1 & 0x3F) {
      _ when ebene != 0 => false, // zweites Bild für 3D
      <= 9 || >= 16 && <= 21 => true, // Bilddaten
      >= 32 && <= 37 => true, // Baupläne und Trennzeichen
      39 => _zusatzErlaubt(anfang, 2, const {4, 6, 137, 144, 147}),
      _ => false,
    };
  }
  return switch (anfang[0] & 0x1F) {
    >= 1 && <= 5 => true, // Bilddaten
    >= 7 && <= 11 || 13 => true, // Baupläne und Trennzeichen
    6 => _zusatzErlaubt(anfang, 1, const {4, 6, 137, 144, 147}),
    _ => false,
  };
}

const _zusatzHoechstens = 1024;

/// Zusatzangaben (SEI): Erlaubt ist nur, was die Farben bei HDR beschreibt (137,
/// 144, 147 und HDR10+) und wo man einsteigen kann (6).
bool _zusatzErlaubt(Uint8List nal, int ab, Set<int> erlaubt) {
  if (nal.length > _zusatzHoechstens) return false;
  // 00 00 03 steht für 00 00, damit nichts wie ein neuer Anfang aussieht.
  final b = <int>[];
  for (var i = ab, nullen = 0; i < nal.length; i++) {
    if (nullen >= 2 && nal[i] == 3) {
      nullen = 0;
      continue;
    }
    nullen = nal[i] == 0 ? nullen + 1 : 0;
    b.add(nal[i]);
  }
  var i = 0;
  while (i < b.length && !(b[i] == 0x80 && i == b.length - 1)) {
    int zahl() {
      var summe = 0;
      while (b[i] == 0xFF) {
        summe += 255;
        i++;
      }
      return summe + b[i++];
    }

    if (i + 2 > b.length) return false;
    final int art, laenge;
    try {
      art = zahl();
      laenge = zahl();
    } on RangeError {
      return false;
    }
    if (!erlaubt.contains(art) || i + laenge > b.length) return false;
    if (art == 4) {
      const hdr10plus = [0xB5, 0x00, 0x3C, 0x00, 0x01, 0x04];
      if (laenge < hdr10plus.length) return false;
      for (var n = 0; n < hdr10plus.length; n++) {
        if (b[i + n] != hdr10plus[n]) return false;
      }
    } else if (laenge > 24) {
      return false;
    }
    i += laenge;
  }
  return i < b.length;
}

// ---------------------------------------------------------------
// Die neue Datei
// ---------------------------------------------------------------

/// Was von einer Spur in die neue Datei kommt.
class _Auswahl {
  _Auswahl(this.spur, this.nummern);
  final _Spur spur;
  final List<int> nummern;
  final laengen = <int>[]; // nach dem Säubern
  final gruppen = <(int stelle, int anzahl)>[];
}

class _Neubau {
  _Neubau(this._film, this._von, int? bis)
      : _bis = min(bis ?? _film._bild.ende, _film._bild.ende);

  final Film _film;
  final int _von; // Mikrosekunden
  final int _bis;
  final _teile = _Teile();

  static const _takt = 90000; // für die Angaben zum ganzen Video

  Future<SauberesVideo> bauen() async {
    final bild = _bilder();
    final ton = _toene();
    await _einteilen([bild, ?ton]);

    final dauer = Duration(microseconds: _ende(bild));
    // Wo die Bilder liegen, hängt davon ab, wie lang der Anfang ist. Seine
    // Länge ändert sich durch die Zahlen aber nicht.
    final laenge = _kopf(bild, ton, 0).length;
    return SauberesVideo._(
      _kopf(bild, ton, laenge),
      _teile,
      breite: _film.breite,
      hoehe: _film.hoehe,
      dauer: dauer,
    );
  }

  _Auswahl _bilder() {
    final spur = _film._bild;
    var i = 0;
    while (!spur.allein(i) || (max(0, spur.zeit(i)) - _von).abs() > 1) {
      i++;
    }
    final erstes = spur.anzeigen[i];
    final nummern = <int>[];
    for (; i < spur.anzahl; i++) {
      // Gehört noch zu den Bildern davor und wäre ohne sie nur Matsch.
      if (spur.anzeigen[i] < erstes) continue;
      // Ab hier Schluss. Spätere Bilder könnten dieses hier brauchen.
      if (spur.zeit(i) >= _bis && nummern.isNotEmpty) break;
      nummern.add(i);
    }
    return _Auswahl(spur, nummern);
  }

  _Auswahl? _toene() {
    final spur = _film._ton;
    if (spur == null) return null;
    final bis = min(_bis, spur.ende);
    final nummern = [
      for (var i = 0; i < spur.anzahl; i++)
        if (spur.zeit(i) >= _von && spur.zeit(i) < bis) i,
    ];
    return nummern.isEmpty ? null : _Auswahl(spur, nummern);
  }

  /// Wechselt jede halbe Sekunde zwischen Bild und Ton. So muss der Player
  /// nicht hin- und herspringen.
  Future<void> _einteilen(List<_Auswahl> spuren) async {
    final naechstes = List.filled(spuren.length, 0);
    for (var bis = _von + 500000; ; bis += 500000) {
      var fertig = true;
      for (final (s, a) in spuren.indexed) {
        final stelle = _teile.summe;
        final vorher = naechstes[s];
        while (naechstes[s] < a.nummern.length &&
            a.spur.zeit(a.nummern[naechstes[s]]) < bis) {
          final i = a.nummern[naechstes[s]++];
          a.laengen.add(await _einpacken(a.spur, i));
          if (_teile.summe > Film.hoechstens) {
            throw const FilmFehler('Das Video ist größer als 200 MB.');
          }
        }
        if (naechstes[s] > vorher) a.gruppen.add((stelle, naechstes[s] - vorher));
        if (naechstes[s] < a.nummern.length) fertig = false;
      }
      if (fertig) return;
    }
  }

  /// Gibt zurück, wie lang das Stück ohne versteckte Daten ist.
  Future<int> _einpacken(_Spur spur, int i) async {
    final anfang = spur.stellen[i];
    final ende = anfang + spur.laengen[i];
    final vorher = _teile.summe;
    if (spur.laengenfeld == 0) {
      _teile.dazu(spur.quelle, anfang, ende - anfang);
      return ende - anfang;
    }
    for (var ab = anfang; ab < ende;) {
      final feld = spur.laengenfeld;
      if (ab + feld > ende) throw _kaputt;
      // Zum Entscheiden reicht der Anfang. Nur Zusatzangaben lesen wir ganz.
      final da = await spur.quelle
          .lesen(ab, min(ende - ab, feld + _zusatzHoechstens + 1));
      var laenge = 0;
      for (var n = 0; n < feld; n++) {
        laenge = laenge << 8 | da[n];
      }
      if (laenge == 0 || ab + feld + laenge > ende) throw _kaputt;
      final nal = Uint8List.sublistView(da, feld, min(da.length, feld + laenge));
      if (_nalErlaubt(nal, spur.hevc)) {
        _teile.dazu(spur.quelle, ab, feld + laenge);
      }
      ab += feld + laenge;
    }
    if (_teile.summe == vorher) throw _kaputt;
    return _teile.summe - vorher;
  }

  // ---------------------------------------------------------------

  int _filmzeit(int us) => (us * _takt / 1000000).round();

  /// Wann das letzte Stück zu Ende ist, in Mikrosekunden ab dem Anfang.
  int _ende(_Auswahl a) {
    var ende = 0;
    for (final i in a.nummern) {
      final schritt = a.spur.zeiten[i + 1] - a.spur.zeiten[i];
      ende = max(
        ende,
        a.spur.zeit(i) + (schritt * 1000000 / a.spur.takt).round() - _von,
      );
    }
    return ende;
  }

  Uint8List _kopf(_Auswahl bild, _Auswahl? ton, int verschoben) {
    final dauer = _filmzeit(max(_ende(bild), ton == null ? 0 : _ende(ton)));
    final ftyp = _kasten('ftyp', [
      'isom'.codeUnits,
      _u32([0x200]),
      'isomiso2mp41'.codeUnits,
    ]);
    final moov = _kasten('moov', [
      _kasten('mvhd', [
        // Wann es gefilmt wurde, steht hier sonst. Bei uns: 0.
        _u32([0, 0, 0, _takt, dauer, 1 << 16, 1 << 24, 0, 0]),
        _u32(_gerade),
        _u32([0, 0, 0, 0, 0, 0, ton == null ? 2 : 3]),
      ]),
      _trak(bild, 1, verschoben),
      if (ton != null) _trak(ton, 2, verschoben),
    ]);
    return Uint8List.fromList([
      ...ftyp,
      ...moov,
      ..._u32([_teile.summe + 8]),
      ...'mdat'.codeUnits,
    ]);
  }

  static const _eins = 1 << 16;
  static const _minus = 0xFFFF0000;
  static const _gerade = [_eins, 0, 0, 0, _eins, 0, 0, 0, 1 << 30];

  Uint8List _trak(_Auswahl a, int nr, int verschoben) {
    final spur = a.spur;
    final istBild = spur.laengenfeld != 0;
    final erste = a.nummern.first;
    final zeiten = spur.zeiten, anzeigen = spur.anzeigen;

    // Abstände zwischen den Stücken, und wie viel später man sie sieht.
    final schritte = <int>[];
    final spaeter = <int>[];
    for (var n = 0; n < a.nummern.length; n++) {
      final i = a.nummern[n];
      final naechste =
          n + 1 < a.nummern.length ? zeiten[a.nummern[n + 1]] : zeiten[i + 1];
      schritte.add(naechste - zeiten[i]);
      spaeter.add(
        anzeigen[i] - anzeigen[erste] - (zeiten[i] - zeiten[erste]),
      );
    }
    final start = -spaeter.reduce(min);
    final gesamt = schritte.fold(0, (summe, s) => summe + s);

    final ende = _ende(a);
    final pause = max(0, spur.zeit(erste) - _von);
    final w = spur.breite << 16, h = spur.hoehe << 16;
    final matrix = switch (spur.drehung) {
      1 => [0, _eins, 0, _minus, 0, 0, h, 0, 1 << 30],
      2 => [_minus, 0, 0, 0, _minus, 0, w, h, 1 << 30],
      3 => [0, _minus, 0, _eins, 0, 0, 0, w, 1 << 30],
      _ => _gerade,
    };

    return _kasten('trak', [
      _kasten('tkhd', [
        _u32([3, 0, 0, nr, 0, _filmzeit(ende), 0, 0, 0]),
        _u16([istBild ? 0 : 0x100, 0]),
        _u32([...matrix, w, h]),
      ]),
      _kasten('edts', [
        _kasten('elst', [
          _u32([0, _filmzeit(pause) > 0 ? 2 : 1]),
          if (_filmzeit(pause) > 0) _u32([_filmzeit(pause), 0xFFFFFFFF, _eins]),
          _u32([_filmzeit(ende - pause), start, _eins]),
        ]),
      ]),
      _kasten('mdia', [
        _kasten('mdhd', [
          _u32([0, 0, 0, spur.takt, gesamt]),
          _u16([0x55C4, 0]), // Sprache: keine Angabe
        ]),
        _kasten('hdlr', [
          _u32([0, 0]),
          (istBild ? 'vide' : 'soun').codeUnits,
          _u32([0, 0, 0]),
          [0],
        ]),
        _kasten('minf', [
          istBild
              ? _kasten('vmhd', [_u32([1, 0, 0])])
              : _kasten('smhd', [_u32([0, 0])]),
          _kasten('dinf', [
            _kasten('dref', [
              _u32([0, 1]),
              _kasten('url ', [_u32([1])]),
            ]),
          ]),
          _kasten('stbl', [
            _kasten('stsd', [_u32([0, 1]), spur.eintrag]),
            _kasten('stts', [_zusammengefasst(schritte)]),
            if (spaeter.any((s) => s != -start))
              _kasten('ctts', [
                _zusammengefasst([for (final s in spaeter) s + start]),
              ]),
            if (istBild && a.nummern.any((i) => !spur.allein(i)))
              _kasten('stss', [_schluesselbilder(a)]),
            _kasten('stsc', [_gruppen(a)]),
            _kasten('stsz', [
              _u32([0, 0, a.laengen.length, ...a.laengen]),
            ]),
            _kasten('stco', [
              _u32([
                0,
                a.gruppen.length,
                for (final (stelle, _) in a.gruppen) stelle + verschoben,
              ]),
            ]),
          ]),
        ]),
      ]),
    ]);
  }

  /// Gleiche Werte hintereinander: einmal schreiben, mit Anzahl davor.
  static Uint8List _zusammengefasst(List<int> werte) {
    final paare = <int>[];
    for (final wert in werte) {
      if (paare.isNotEmpty && paare.last == wert) {
        paare[paare.length - 2]++;
      } else {
        paare.addAll([1, wert]);
      }
    }
    return _u32([0, paare.length ~/ 2, ...paare]);
  }

  static Uint8List _schluesselbilder(_Auswahl a) {
    final liste = [
      for (final (n, i) in a.nummern.indexed)
        if (a.spur.allein(i)) n + 1,
    ];
    return _u32([0, liste.length, ...liste]);
  }

  static Uint8List _gruppen(_Auswahl a) {
    final liste = <int>[];
    var vorher = -1;
    for (final (g, (_, anzahl)) in a.gruppen.indexed) {
      if (anzahl != vorher) liste.addAll([g + 1, anzahl, 1]);
      vorher = anzahl;
    }
    return _u32([0, liste.length ~/ 3, ...liste]);
  }
}
