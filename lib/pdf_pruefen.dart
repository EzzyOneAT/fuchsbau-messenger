import 'dart:convert';
import 'dart:typed_data';

import 'dokument.dart';
import 'packen.dart';

/// Findet Skripte, Programme und versteckte Dateien in einem PDF.
///
/// Ein Leseprogramm findet alles über Objekte: „12 0 obj << … >>“. Darum
/// lesen wir ab JEDEM „obj“ in der Datei mit, egal ob das Inhaltsverzeichnis
/// des PDF davon weiß. Objekte können auch verpackt in einem Objektstrom
/// liegen. Den packen wir aus und lesen ihn genauso.
class PdfPruefer {
  PdfPruefer(this._datei);

  final Uint8List _datei;

  // Gegen Dateien, die nur gebaut wurden, um uns aufzuhalten.
  late var _arbeit = 8 * _datei.length + 50 * 1000 * 1000;
  var _ausgepackt = 100 * 1000 * 1000;

  // Links dürfen auch in einem eigenen Objekt stehen. Ob sie harmlos sind,
  // wissen wir erst am Ende.
  final _links = <int>{};
  final _texte = <int, List<List<int>>>{};

  static const _skript = 'ein Skript (JavaScript)';
  static const _versteckt = 'eine versteckte Datei';
  static const _medien = 'eingebettete Medien oder 3D-Inhalte';
  static const _fremd = 'einen Verweis auf eine andere Datei';
  static const _formular = 'ein Formular, das Daten verschickt oder nachlädt';

  static const _verboten = {
    'JavaScript': _skript,
    'JS': _skript,
    'AA': 'etwas, das sich von selbst ausführt',
    'Launch': 'einen Befehl, der ein Programm startet',
    'EmbeddedFile': _versteckt,
    'EmbeddedFiles': _versteckt,
    'FileAttachment': _versteckt,
    'EF': _versteckt,
    'Collection': _versteckt,
    'RichMedia': _medien,
    'Rendition': _medien,
    'Movie': _medien,
    'Sound': _medien,
    '3D': _medien,
    'GoToR': _fremd,
    'GoToE': _fremd,
    'XFA': _formular,
    'SubmitForm': _formular,
    'ImportData': _formular,
  };

  static const _nichtPruefbar = DokumentFehler(
    'Das PDF hat ein Passwort oder ist gesperrt. So lässt es sich nicht '
    'prüfen. Speichere es ohne Passwort.',
  );

  void pruefen() {
    var objekte = 0;
    for (var i = 5; i < _datei.length; i++) {
      final z = _datei[i];
      if (z == 0x6F && _steht('obj', i) && !_steht('end', i - 3)) {
        objekte++;
        _objekt(i + 3, nummer: _nummerVor(i));
      } else if (z == 0x74 && _steht('trailer', i)) {
        _objekt(i + 7);
      }
    }
    if (objekte == 0) throw DokumentFehler.beschaedigt;
    for (final nummer in _links) {
      final texte = _texte[nummer];
      if (texte == null) throw DokumentFehler.beschaedigt;
      texte.map(latin1.decode).forEach(linkPruefen);
    }
  }

  static final _nummerMuster = RegExp(r'(\d+)\s+\d+\s*$');

  /// Die 12 aus „12 0 obj“.
  int? _nummerVor(int obj) {
    final davor = Uint8List.sublistView(_datei, obj < 24 ? 0 : obj - 24, obj);
    return int.tryParse(
      _nummerMuster.firstMatch(latin1.decode(davor))?[1] ?? '',
    );
  }

  bool _steht(String wort, int ab) {
    if (ab + wort.length > _datei.length) return false;
    for (var i = 0; i < wort.length; i++) {
      if (_datei[ab + i] != wort.codeUnitAt(i)) return false;
    }
    return true;
  }

  void _objekt(int ab, {int? nummer}) {
    final leser = _Leser(_datei, ab);
    final angaben = _Angaben(nummer);
    while (true) {
      final z = _lesen(leser, angaben);
      if (z == null) return;
      if (angaben.tiefe > 0) continue;
      if (z.startsWith('stream')) {
        // „stream“ steht manchmal ohne Abstand vor den Daten.
        if (angaben.istObjektstrom) {
          _objektstrom(angaben, leser.wortAb + 'stream'.length);
        }
        return;
      }
      if (z == 'endobj' || z == 'obj' || z == 'startxref') return;
    }
  }

  void _objektstrom(_Angaben a, int ab) {
    final erstes = a.zahl('First');
    if (erstes == null || !a.lesbar) throw DokumentFehler.beschaedigt;
    if (_datei[ab] == 13) ab++;
    if (_datei[ab] == 10) ab++;
    // Wo die Daten beginnen, muss für alle Leseprogramme gleich sein.
    if (_Leser.istLeer(_datei[ab])) throw DokumentFehler.beschaedigt;
    // Stimmt die Länge nicht, nehmen wir alles bis zum Ende der Datei. Das
    // Entpacken hört von selbst auf.
    var bis = ab + (a.zahl('Length') ?? -1);
    if (bis < ab || _Leser(_datei, bis).weiter() != 'endstream') {
      bis = _datei.length;
    }
    _arbeiten(bis - ab);
    final roh = Uint8List.sublistView(_datei, ab, bis);
    final inhalt = a.verpackt
        ? entpacken(roh, roh: false, hoechstens: _ausgepackt)
        : roh;
    _ausgepackt -= inhalt.length;

    // Vorne stehen Paare: Nummer und Stelle jedes Objekts.
    final kopf = _Leser(inhalt, 0);
    final stellen = <(int, int)>[];
    var nummer = 0;
    for (var n = 0; ; n++) {
      final zahl = int.tryParse(kopf.weiter() ?? '');
      if (zahl == null) break;
      if (n.isOdd) stellen.add((erstes + zahl, nummer));
      nummer = zahl;
    }
    stellen.sort((x, y) => x.$1.compareTo(y.$1));
    for (final (i, (stelle, nummer)) in stellen.indexed) {
      final naechste = stellen.elementAtOrNull(i + 1)?.$1 ?? inhalt.length;
      final leser = _Leser(inhalt, stelle);
      final angaben = _Angaben(nummer);
      while (leser.i < naechste || angaben.tiefe > 0) {
        if (_lesen(leser, angaben) == null) break;
      }
    }
  }

  void _arbeiten(int bytes) {
    _arbeit -= bytes;
    if (_arbeit < 0) throw DokumentFehler.beschaedigt;
  }

  /// Liest ein Zeichen oder Wort und prüft es. null = Ende der Daten.
  String? _lesen(_Leser leser, _Angaben a) {
    final ab = leser.i;
    final z = leser.weiter();
    _arbeiten(leser.i - ab + 1);
    if (z == null) return null;
    if (z == '(' && a.leer && a.nummer != null) {
      _texte.putIfAbsent(a.nummer!, () => []).add(leser.text);
    }
    a.merken(z);
    if (!z.startsWith('/')) return z;
    final name = z.substring(1);
    if (name == 'Encrypt') throw _nichtPruefbar;
    if (_verboten[name] case final was?) throw DokumentFehler.enthaelt(was);
    if (name == 'URI' || name == 'Base') {
      // Nur nachsehen, nicht weiterrücken.
      final wert = _Leser(leser.b, leser.i);
      final was = wert.weiter() ?? '';
      if (was == '(') linkPruefen(latin1.decode(wert.text));
      if (int.tryParse(was) case final nummer?) _links.add(nummer);
    }
    return z;
  }
}

/// Was in einem Objekt vor „stream“ steht.
class _Angaben {
  _Angaben(this.nummer);

  final int? nummer;
  bool leer = true; // noch nichts gelesen
  final _offen = <String>[];
  final _namen = <String>{};
  final _werte = <String, List<String>>{};
  List<String>? _sammelt;

  int get tiefe => _offen.length;

  static const _wichtig = {'First', 'Length', 'Filter'};

  void merken(String z) {
    leer = false;
    // Nach einem wichtigen Namen die nächsten drei Wörter aufheben.
    if (_sammelt case final s?) {
      s.add(z);
      if (s.length == 3) _sammelt = null;
    }
    switch (z) {
      case '<<':
        _offen.add('>>');
      case '[':
        _offen.add(']');
      case '>>' || ']':
        // Leseprogramme überlesen eine Klammer, die nicht passt.
        if (_offen.lastOrNull == z) _offen.removeLast();
      default:
        if (!z.startsWith('/')) return;
        final name = z.substring(1);
        if (!_namen.add(name) && _wichtig.contains(name)) _doppelt = true;
        if (_wichtig.contains(name)) _sammelt = _werte[name] = [];
    }
  }

  var _doppelt = false;

  bool get istObjektstrom => _namen.contains('ObjStm') || _namen.contains('First');

  /// Nicht, wenn etwas doppelt, in einer anderen Datei oder mit einem
  /// ungewöhnlichen Verfahren verpackt ist.
  bool get lesbar =>
      !_doppelt &&
      !_namen.any(const {'F', 'FFilter', 'Predictor'}.contains) &&
      (verpackt || !_namen.contains('Filter'));

  bool get verpackt => switch (_werte['Filter']) {
        ['/FlateDecode' || '/Fl', ...] => true,
        ['[', '/FlateDecode' || '/Fl', ']'] => true,
        _ => false,
      };

  /// null, wenn die Zahl fehlt oder in einem anderen Objekt steht.
  int? zahl(String name) => switch (_werte[name]) {
        [_, final z, 'R'] when int.tryParse(z) != null => null,
        [final z, ...] => int.tryParse(z),
        _ => null,
      };
}

/// Zerlegt PDF-Text in Wörter. Eine Zeichenkette kommt als „(“ zurück, ihr
/// Inhalt steht dann in [text].
class _Leser {
  _Leser(this.b, this.i);
  final Uint8List b;
  int i;
  int wortAb = 0;
  List<int> text = const [];

  static bool istLeer(int z) =>
      z == 32 || z == 10 || z == 13 || z == 9 || z == 12 || z == 0;

  static final _trenner = [
    for (var z = 0; z < 256; z++)
      istLeer(z) || '()<>[]{}/%'.contains(String.fromCharCode(z)),
  ];
  static bool _trennt(int z) => _trenner[z];

  String? weiter() {
    while (i < b.length) {
      if (b[i] == 0x25) {
        // „%“: Der Rest der Zeile ist ein Kommentar.
        while (i < b.length && b[i] != 10 && b[i] != 13) {
          i++;
        }
      } else if (istLeer(b[i])) {
        i++;
      } else {
        break;
      }
    }
    if (i >= b.length) return null;
    wortAb = i;
    final z = b[i++];
    switch (z) {
      case 0x28: // (
        _zeichenkette();
        return '(';
      case 0x3C: // <
        if (i < b.length && b[i] == 0x3C) {
          i++;
          return '<<';
        }
        _hex();
        return '(';
      case 0x3E: // >
        if (i >= b.length || b[i] != 0x3E) return '>';
        i++;
        return '>>';
      case 0x2F: // /
        return '/${_name()}';
    }
    if (_trennt(z)) return String.fromCharCode(z);
    while (i < b.length && !_trennt(b[i])) {
      i++;
    }
    // Lange Wörter gibt es nur in Bilddaten.
    return latin1.decode(Uint8List.sublistView(b, wortAb, i.clamp(0, wortAb + 40)));
  }

  /// „#4A“ im Namen steht für das Zeichen mit dieser Nummer. So lässt sich
  /// „/JavaScript“ auch als „/J#61vaScript“ schreiben.
  String _name() {
    final zeichen = <int>[];
    while (i < b.length && !_trennt(b[i])) {
      final mitHex = b[i] == 0x23 && i + 2 < b.length;
      final eins = mitHex ? _ziffer(b[i + 1]) : null;
      final zwei = mitHex ? _ziffer(b[i + 2]) : null;
      final ist = eins != null && zwei != null;
      zeichen.add(ist ? eins * 16 + zwei : b[i]);
      i += ist ? 3 : 1;
    }
    return latin1.decode(zeichen);
  }

  static int? _ziffer(int z) => int.tryParse(String.fromCharCode(z), radix: 16);

  void _zeichenkette() {
    final fertig = <int>[];
    var tiefe = 1;
    while (i < b.length) {
      var z = b[i++];
      if (z == 0x28) tiefe++;
      if (z == 0x29 && --tiefe == 0) break;
      if (z == 0x5C && i < b.length) {
        z = b[i++];
        if (z >= 0x30 && z <= 0x37) {
          z -= 0x30;
          for (var n = 0; n < 2 && i < b.length && b[i] >= 0x30 && b[i] <= 0x37; n++) {
            z = z * 8 + b[i++] - 0x30;
          }
        } else {
          z = const {0x6E: 10, 0x72: 13, 0x74: 9, 0x62: 8, 0x66: 12}[z] ?? z;
        }
      }
      fertig.add(z & 0xFF);
    }
    text = fertig;
  }

  void _hex() {
    final fertig = <int>[];
    int? halb;
    while (i < b.length) {
      final z = b[i++];
      if (z == 0x3E) break;
      final ziffer = _ziffer(z);
      if (ziffer == null) continue;
      if (halb == null) {
        halb = ziffer;
      } else {
        fertig.add(halb * 16 + ziffer);
        halb = null;
      }
    }
    if (halb != null) fertig.add(halb * 16);
    text = fertig;
  }
}
