import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'sprache.dart';

/// Kleine Bausteine, die auf mehreren Seiten vorkommen.

/// Fragt nach und gibt true zurück, wenn bestätigt wurde. [oben] steht noch
/// über dem Text.
Future<bool> nachfragen(
  BuildContext context,
  String titel,
  String text,
  String knopf, {
  Widget? oben,
}) async {
  final antwort = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(titel),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [?oben, Text(text)],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: Text(tr('Abbrechen')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(knopf),
        ),
      ],
    ),
  );
  return antwort ?? false;
}

/// Merkt, wenn jemand auf der Seite nach links oder rechts wischt.
class Wischen extends StatelessWidget {
  final VoidCallback? nachLinks;
  final VoidCallback? nachRechts;
  final Widget child;

  const Wischen({
    super.key,
    this.nachLinks,
    this.nachRechts,
    required this.child,
  });

  static const _tempo = 250; // in Bildpunkten pro Sekunde

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (ende) {
          final tempo = ende.primaryVelocity ?? 0;
          if (tempo < -_tempo) nachLinks?.call();
          if (tempo > _tempo) nachRechts?.call();
        },
        child: child,
      );
}

/// Eine Seite, die von rechts hereinkommt, passend zum Wischen.
Route<void> vonRechts(Widget seite) => PageRouteBuilder(
      pageBuilder: (_, _, _) => seite,
      transitionsBuilder: (_, bewegung, _, kind) => SlideTransition(
        position: bewegung.drive(
          Tween(begin: const Offset(1, 0), end: Offset.zero)
              .chain(CurveTween(curve: Curves.easeOutCubic)),
        ),
        child: kind,
      ),
    );

/// Rundes Bild oder der erste Buchstabe. Mit farbigem Punkt, wenn jemand online ist.
/// Bei Gruppen steht statt des Buchstabens ein Symbol.
class Profilbild extends StatelessWidget {
  final String name;
  final Uint8List? bild;
  final Color? punkt;
  final bool gruppe;
  final double groesse;

  const Profilbild({
    super.key,
    required this.name,
    this.bild,
    this.punkt,
    this.gruppe = false,
    this.groesse = 44,
  });

  @override
  Widget build(BuildContext context) {
    final bild = this.bild;
    // Nur Schmuck. Den Namen liest ein Screenreader schon daneben vor.
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: groesse,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Farben.fremdeBlase,
                border: Border.all(color: Farben.fuchs, width: 1.5),
              ),
              child: Center(
                child: gruppe
                    ? Icon(Icons.groups, size: groesse * 0.55, color: Colors.white)
                    : Text(
                        // Ohne das „~“ vor fremden Namen
                        name.replaceFirst('~', '').characters.first.toUpperCase(),
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontSize: groesse * 0.42,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
              ),
            ),
            if (bild != null)
              Padding(
                padding: const EdgeInsets.all(1.5),
                child: ClipOval(
                  child: Image.memory(
                    bild,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    // Kaputt? Dann bleibt der Buchstabe zu sehen.
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            if (punkt != null)
              Align(
                alignment: Alignment.bottomRight,
                child: Container(
                  width: groesse * 0.3,
                  height: groesse * 0.3,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: punkt,
                    border: Border.all(color: Farben.hintergrund, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Eine Sprechblase zum Ausprobieren von Schrift und Farben.
class Musterblase extends StatelessWidget {
  final String text;
  final Color farbe;
  final bool rechts;
  const Musterblase(this.text, this.farbe, {super.key, this.rechts = false});

  @override
  Widget build(BuildContext context) => Align(
        alignment: rechts ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: farbe,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(text, style: const TextStyle(color: Colors.white)),
        ),
      );
}

/// Der Fuchs aus dem Hintergrundbild, aus Linien gezeichnet.
class Fuchs extends StatelessWidget {
  final double breite;
  const Fuchs({super.key, this.breite = 120});

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(breite, breite * 0.94),
        painter: _FuchsMaler(Farben.fuchs),
      );
}

class _FuchsMaler extends CustomPainter {
  const _FuchsMaler(this.akzent);
  final Color akzent;

  // Punkte von 0 bis 1. Die rechte Hälfte ist gespiegelt.
  static const _ohr = Offset(0.09, 0);
  static const _innen = Offset(0.35, 0.29);
  static const _stirn = Offset(0.5, 0.32);
  static const _auge = Offset(0.32, 0.55);
  static const _wange = Offset(0, 0.61);
  static const _kiefer = Offset(0.385, 0.84);
  static const _nase = Offset(0.5, 1);

  @override
  void paint(Canvas canvas, Size size) {
    final linie = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.018
      ..strokeCap = StrokeCap.round;
    for (final gespiegelt in [false, true]) {
      Offset p(Offset o) => Offset(
            (gespiegelt ? 1 - o.dx : o.dx) * size.width,
            o.dy * size.height,
          );
      void strecke(Offset von, Offset bis, Color farbe) =>
          canvas.drawLine(p(von), p(bis), linie..color = farbe);

      canvas.drawPath(
        Path()..addPolygon([p(_ohr), p(_innen), p(_auge)], true),
        Paint()..color = akzent.withValues(alpha: 0.25),
      );
      strecke(_ohr, _innen, akzent);
      strecke(_ohr, _auge, akzent);
      strecke(_ohr, _wange, akzent);
      strecke(_wange, _auge, akzent);
      strecke(_wange, _kiefer, akzent);
      strecke(_innen, _auge, Farben.minze);
      strecke(_innen, _stirn, Farben.minze);
      strecke(_stirn, _auge, Farben.minze);
      strecke(_auge, _kiefer, Farben.minze);
      strecke(_kiefer, _nase, Farben.minze);
      strecke(_auge, const Offset(0.5, 0.55), Farben.minze);
      for (final o in [_ohr, _innen, _wange]) {
        canvas.drawCircle(p(o), size.width * 0.022, Paint()..color = akzent);
      }
    }
  }

  @override
  bool shouldRepaint(_FuchsMaler alt) => akzent != alt.akzent;
}
