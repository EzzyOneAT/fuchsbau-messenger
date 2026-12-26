import 'dart:math';
import 'dart:typed_data';

/// Rechnet mit aufgenommenem Ton. Mikrofon und Lautsprecher stehen in
/// tongeraet.dart.
///
/// Der Ton wird NICHT komprimiert: 48000 Messwerte pro Sekunde, je 16 Bit.
/// Das hat zwei Vorteile: volle Qualität, und es gibt kein kompliziertes
/// Dateiformat, mit dem ein Angreifer die App austricksen könnte.
class Ton {
  static const bytesProSekunde = 48000 * 2;
  static const laengstens = Duration(minutes: 5);

  static Duration dauer(int bytes) =>
      Duration(milliseconds: bytes * 1000 ~/ bytesProSekunde);

  static const balken = 48;

  /// Die Lautstärke in 48 Balken (0 bis 255) für das kleine Bild im Chat.
  static Uint8List wellenform(Uint8List ton) {
    final werte = ByteData.sublistView(ton);
    final anzahl = ton.length ~/ 2;
    final spitzen = List.filled(balken, 0);
    // Jeder achte Messwert reicht für das Bild völlig.
    for (var i = 0; i < anzahl; i += 8) {
      final b = i * balken ~/ anzahl;
      spitzen[b] = max(spitzen[b], werte.getInt16(i * 2, Endian.little).abs());
    }
    final lauteste = max(spitzen.reduce(max), 1000); // Stille bleibt flach
    return Uint8List.fromList(
      [for (final s in spitzen) (s * 255 / lauteste).round().clamp(0, 255)],
    );
  }

  /// „0:07“ oder „4:59“
  static String text(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
}
