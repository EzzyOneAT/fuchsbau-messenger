import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'bild_saeubern.dart';
import 'bildwahl.dart';
import 'farben.dart';
import 'modelle.dart';
import 'profilbilder.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Der eigene Name und das eigene Profilbild.
class ProfilSeite extends StatefulWidget {
  final Konto konto;
  final Verbindung verbindung;

  const ProfilSeite({super.key, required this.konto, required this.verbindung});

  @override
  State<ProfilSeite> createState() => _ProfilSeiteState();
}

class _ProfilSeiteState extends State<ProfilSeite> {
  static const _seite = 256.0; // so groß ist der Ausschnitt am Bildschirm

  final _ausschnitt = GlobalKey();
  final _lage = TransformationController();
  ImageProvider? _neu; // ausgesucht, aber noch nicht übernommen
  Size _groesse = Size.zero;
  bool _laeuft = false;
  late final _name = TextEditingController(text: widget.verbindung.meinName);

  @override
  void dispose() {
    _name.dispose();
    _lage.dispose();
    super.dispose();
  }

  /// Sperrt die Knöpfe, solange etwas läuft.
  Future<void> _tun(Future<void> Function() aufgabe) async {
    if (_laeuft) return;
    setState(() => _laeuft = true);
    try {
      await aufgabe();
    } on BildFehler catch (fehler) {
      _meldung(fehler.text);
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  void _meldung(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _umbenennen() async {
    final name = _name.text.trim();
    if (name.isEmpty) return _meldung(tr('Bitte gib einen Namen ein.'));
    if (name == widget.verbindung.meinName) {
      return _meldung(tr('So heißt du schon.'));
    }
    // Klappt es nicht, zeigt die Hauptseite den Grund.
    if (!await widget.verbindung.nameAendern(name) || !mounted) return;
    FocusScope.of(context).unfocus();
    _meldung(tr('Du heißt jetzt {1}.', [name]));
  }

  Future<void> _waehlen(Future<SauberesBild?> Function() quelle) async {
    final bild = await quelle();
    if (bild == null || !mounted) return;
    final kurz = min(bild.breite, bild.hoehe);
    // Große Fotos gleich verkleinert auspacken. Zum Hineinzoomen reicht das.
    final kleiner = min(1.0, 1200 / kurz);
    final neu = ResizeImage(
      MemoryImage(bild.bytes),
      width: max(1, (bild.breite * kleiner).round()),
      height: max(1, (bild.hoehe * kleiner).round()),
      policy: ResizeImagePolicy.fit,
    );
    var kaputt = false;
    await precacheImage(neu, context, onError: (_, _) => kaputt = true);
    if (kaputt) throw const BildFehler('Das Bild kann nicht angezeigt werden.');
    if (!mounted) return;
    setState(() {
      _neu = neu;
      // Die kurze Seite füllt den Ausschnitt, die lange kann man schieben.
      _groesse = Size(bild.breite.toDouble(), bild.hoehe.toDouble()) * (_seite / kurz);
      _lage.value = Matrix4.translationValues(
        (_seite - _groesse.width) / 2,
        (_seite - _groesse.height) / 2,
        0,
      );
    });
  }

  /// Fotografiert den Ausschnitt. Übrig bleibt genau das, was man sieht: kein
  /// Ort, keine Uhrzeit, kein abgeschnittener Rand.
  Future<void> _uebernehmen() async {
    final flaeche =
        _ausschnitt.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bild = await flaeche.toImage(pixelRatio: Profilbilder.kante / _seite);
    final punkte = await bild.toByteData();
    await _speichern(
      Profilbilder.packen(punkte!.buffer, bild.width, bild.height),
    );
    bild.dispose();
  }

  Future<void> _speichern(Uint8List? bild) async {
    await widget.verbindung.profilbildSetzen(bild);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final neu = _neu;
    final altes = widget.verbindung.profilbild(widget.konto.code);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Profil'))),
      body: SafeArea(
        // Das Bild scrollt nicht mit, sonst könnte man es nicht verschieben.
        child: OrientationBuilder(
          builder: (context, lage) => Flex(
            direction:
                lage == Orientation.portrait ? Axis.vertical : Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: neu == null
                    ? Profilbild(
                        name: widget.verbindung.meinName,
                        bild: altes,
                        groesse: Profilbilder.kante.toDouble(),
                      )
                    : _zuschneiden(neu),
              ),
              Expanded(child: _bedienung(neu != null, altes != null)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bedienung(bool ausgesucht, bool vorhanden) {
    VoidCallback? knopf(Future<void> Function() aufgabe) =>
        _laeuft ? null : () => _tun(aufgabe);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!ausgesucht) ...[
                TextField(
                  controller: _name,
                  maxLength: 20,
                  onSubmitted: (_) => _tun(_umbenennen),
                  decoration: InputDecoration(
                    labelText: tr('Dein Name'),
                    helperText: tr(
                      'Deine Kontakte sehen im Chat, dass du dich '
                      'umbenannt hast. Dein Code bleibt gleich.',
                    ),
                    helperMaxLines: 8,
                    suffixIcon: IconButton(
                      onPressed: knopf(_umbenennen),
                      icon: _laeuft
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check),
                      tooltip: tr('Namen speichern'),
                    ),
                  ),
                ),
                const SizedBox(height: 28),
              ],
              Text(
                ausgesucht
                    ? tr('Schiebe und zoome das Bild, bis der Kreis passt.')
                    : tr(
                      'Dein Profilbild sehen nur deine Kontakte. Es geht '
                      'verschlüsselt an ihre Geräte und bleibt dort, bis du '
                      'es änderst oder entfernst.',
                    ),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Farben.leise),
              ),
              const SizedBox(height: 20),
              if (ausgesucht) ...[
                FilledButton(
                  onPressed: knopf(_uebernehmen),
                  child: Text(tr('Übernehmen')),
                ),
                const SizedBox(height: 8),
              ],
              if (Bildwahl.kamera) ...[
                OutlinedButton.icon(
                  onPressed: knopf(() => _waehlen(Bildwahl.aufnehmen)),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(tr('Foto aufnehmen')),
                ),
                const SizedBox(height: 8),
              ],
              OutlinedButton.icon(
                onPressed: knopf(() => _waehlen(Bildwahl.waehlen)),
                icon: const Icon(Icons.image_outlined),
                label: Text(ausgesucht ? tr('Anderes Bild') : tr('Bild auswählen')),
              ),
              if (!ausgesucht && vorhanden)
                TextButton.icon(
                  onPressed: knopf(() => _speichern(null)),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(tr('Bild entfernen')),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _zuschneiden(ImageProvider bild) => SizedBox.square(
        dimension: _seite,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              key: _ausschnitt,
              child: ColoredBox(
                color: Farben.fremdeBlase, // hinter durchsichtigen Bildern
                child: InteractiveViewer(
                  transformationController: _lage,
                  constrained: false,
                  minScale: 1,
                  maxScale: 6,
                  child: Image(
                    image: bild,
                    width: _groesse.width,
                    height: _groesse.height,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            const IgnorePointer(child: CustomPaint(painter: _Kreis())),
          ],
        ),
      );
}

/// Dunkelt alles außerhalb des Kreises ab.
class _Kreis extends CustomPainter {
  const _Kreis();

  @override
  void paint(Canvas canvas, Size size) {
    final alles = Offset.zero & size;
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(alles)
          ..addOval(alles),
        Paint()..color = Farben.hintergrund.withValues(alpha: 0.75),
      )
      ..drawOval(
        alles.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Farben.fuchs,
      );
  }

  @override
  bool shouldRepaint(_Kreis alt) => false;
}
