import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// Zeichnet einen Text als QR-Code.
class QrBild extends StatelessWidget {
  final String text;
  final double groesse;

  const QrBild({super.key, required this.text, this.groesse = 240});

  @override
  Widget build(BuildContext context) {
    final bild = QrImage(
      QrCode(
        payload: QrPayload.fromString(text),
        errorCorrectLevel: QrErrorCorrectLevel.low,
      ),
    );
    return Container(
      width: groesse,
      height: groesse,
      // Kameras brauchen dunkle Kästchen auf hellem Grund und einen Rand.
      color: Colors.white,
      padding: EdgeInsets.all(groesse * 0.1),
      child: CustomPaint(painter: _QrMaler(bild)),
    );
  }
}

class _QrMaler extends CustomPainter {
  final QrImage bild;
  const _QrMaler(this.bild);

  @override
  void paint(Canvas canvas, Size size) {
    final farbe = Paint()
      ..color = Colors.black
      ..isAntiAlias = false; // sonst entstehen feine helle Linien
    final kante = size.width / bild.moduleCount;
    for (var zeile = 0; zeile < bild.moduleCount; zeile++) {
      for (var spalte = 0; spalte < bild.moduleCount; spalte++) {
        if (!bild.isDark(zeile, spalte)) continue;
        canvas.drawRect(
          Rect.fromLTWH(spalte * kante, zeile * kante, kante, kante),
          farbe,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrMaler alt) => alt.bild != bild;
}
