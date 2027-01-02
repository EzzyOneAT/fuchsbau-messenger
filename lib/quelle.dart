import 'dart:io';
import 'dart:typed_data';

/// Etwas, aus dem man einzelne Stellen lesen kann. Ein Video kann mehrere
/// hundert MB haben und liegt darum nie als Ganzes im Arbeitsspeicher.
abstract interface class Quelle {
  int get laenge;

  /// Liefert genau [anzahl] Bytes ab der Stelle [ab], oder wirft
  /// [QuelleFehler].
  Future<Uint8List> lesen(int ab, int anzahl);

  Future<void> schliessen();
}

class QuelleFehler implements Exception {
  const QuelleFehler();
}

class BytesQuelle implements Quelle {
  const BytesQuelle(this._bytes);
  final Uint8List _bytes;

  @override
  int get laenge => _bytes.length;

  @override
  Future<Uint8List> lesen(int ab, int anzahl) async {
    if (ab < 0 || anzahl < 0 || ab + anzahl > laenge) throw const QuelleFehler();
    return Uint8List.sublistView(_bytes, ab, ab + anzahl);
  }

  @override
  Future<void> schliessen() async {}
}

/// Eine Datei, die der Nutzer am PC ausgewählt hat.
class DateiQuelle implements Quelle {
  DateiQuelle._(this._datei, this.laenge);
  final RandomAccessFile _datei;

  @override
  final int laenge;

  static Future<DateiQuelle> oeffnen(String pfad) async {
    try {
      final datei = await File(pfad).open();
      return DateiQuelle._(datei, await datei.length());
    } on FileSystemException {
      throw const QuelleFehler();
    }
  }

  @override
  Future<Uint8List> lesen(int ab, int anzahl) async {
    try {
      // Ohne „await“ dazwischen kann niemand die Stelle verschieben.
      _datei.setPositionSync(ab);
      final bytes = _datei.readSync(anzahl);
      if (bytes.length == anzahl) return bytes;
    } on FileSystemException {
      // Zum Beispiel: USB-Stick abgezogen.
    }
    throw const QuelleFehler();
  }

  @override
  Future<void> schliessen() => _datei.close();
}

/// Holt immer gleich einen größeren Abschnitt. So werden aus vielen kleinen
/// Zugriffen wenige große.
class Vorausleser implements Quelle {
  Vorausleser(this._quelle);
  final Quelle _quelle;

  static const _abschnitt = 1024 * 1024;

  int _ab = 0;
  Uint8List _da = Uint8List(0);

  @override
  int get laenge => _quelle.laenge;

  @override
  Future<Uint8List> lesen(int ab, int anzahl) async {
    if (ab < 0 || anzahl < 0 || ab + anzahl > laenge) throw const QuelleFehler();
    if (ab < _ab || ab + anzahl > _ab + _da.length) {
      if (anzahl >= _abschnitt) return _quelle.lesen(ab, anzahl);
      final neu = await _quelle.lesen(ab, (laenge - ab).clamp(0, _abschnitt));
      _ab = ab;
      _da = neu;
      return Uint8List.sublistView(neu, 0, anzahl);
    }
    return Uint8List.sublistView(_da, ab - _ab, ab - _ab + anzahl);
  }

  @override
  Future<void> schliessen() => _quelle.schliessen();
}
