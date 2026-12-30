import 'dart:typed_data';

/// Verkleinert Sprache auf ein Viertel (Verfahren: IMA-ADPCM).
///
/// Jeder Messwert wird immer genau 4 Bit groß, egal ob jemand spricht, schreit
/// oder schweigt. Andere Verfahren machen Stille kleiner. Dann könnte man an der
/// Größe der Pakete ablesen, wer wann spricht, obwohl sie verschlüsselt sind.
class Adpcm {
  static const rate = 16000; // Messwerte pro Sekunde
  static const werte = 640; // in einem Rahmen: 40 Millisekunden
  static const bytes = 4 + werte ~/ 2; // Startwert, dann 4 Bit je Messwert

  static const _schritte = [
    7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, //
    50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230,
    253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963,
    1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327,
    3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442,
    11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794,
    32767,
  ];
  static const _anpassen = [-1, -1, -1, -1, 2, 4, 6, 8];

  int _wert = 0;
  int _stufe = 0;

  Uint8List verkleinern(Int16List ton) {
    if (ton.length != werte) throw ArgumentError.value(ton.length, 'ton');
    final aus = Uint8List(bytes);
    // Damit lässt sich jeder Rahmen allein abspielen, auch wenn einer fehlt.
    ByteData.sublistView(aus)
      ..setInt16(0, _wert, Endian.little)
      ..setUint8(2, _stufe);
    for (var i = 0; i < werte; i++) {
      final schritt = _schritte[_stufe];
      final abstand = ton[i] - _wert;
      final vorzeichen = abstand < 0 ? 8 : 0;
      final code = vorzeichen | (abstand.abs() * 4 ~/ schritt).clamp(0, 7);
      _weiter(code);
      aus[4 + i ~/ 2] |= code << (i.isEven ? 0 : 4);
    }
    return aus;
  }

  /// Wirft [FormatException], wenn das kein Rahmen ist.
  static Int16List vergroessern(Uint8List rahmen) {
    if (rahmen.length != bytes || rahmen[2] >= _schritte.length) {
      throw const FormatException('rahmen');
    }
    final a = Adpcm()
      .._wert = ByteData.sublistView(rahmen).getInt16(0, Endian.little)
      .._stufe = rahmen[2];
    final ton = Int16List(werte);
    for (var i = 0; i < werte; i++) {
      ton[i] = a._weiter(rahmen[4 + i ~/ 2] >> (i.isEven ? 0 : 4) & 15);
    }
    return ton;
  }

  int _weiter(int code) {
    final schritt = _schritte[_stufe];
    final abstand = schritt * (2 * (code & 7) + 1) ~/ 8;
    _wert = (_wert + (code & 8 == 0 ? abstand : -abstand)).clamp(-32768, 32767);
    _stufe = (_stufe + _anpassen[code & 7]).clamp(0, _schritte.length - 1);
    return _wert;
  }
}
