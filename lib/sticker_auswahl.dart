import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'bild_saeubern.dart';
import 'bildwahl.dart';
import 'farben.dart';
import 'nachricht.dart';
import 'sprache.dart';
import 'stickersammlung.dart';

/// Macht aus irgendeinem Bild einen Sticker: verkleinert und als PNG, damit
/// Durchsichtiges durchsichtig bleibt. Von einer Animation bleibt das erste
/// Bild. Versteckte Daten sind danach sicher weg.
Future<Uint8List> stickerPacken(SauberesBild bild) async {
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bild.bytes),
      getTargetSize: (breite, hoehe) {
        final kleiner = min(1.0, Sticker.kante / max(breite, hoehe));
        return ui.TargetImageSize(
          width: max(1, (breite * kleiner).floor()),
          height: max(1, (hoehe * kleiner).floor()),
        );
      },
    );
    final klein = (await codec.getNextFrame()).image;
    final png = await klein.toByteData(format: ui.ImageByteFormat.png);
    klein.dispose();
    codec.dispose();
    return png!.buffer.asUint8List();
  } on Exception {
    throw const BildFehler('Aus diesem Bild wird leider kein Sticker.');
  }
}

/// Die eigenen Sticker. Der erste Platz ist für einen neuen.
class StickerGitter extends StatefulWidget {
  final Stickersammlung? sammlung;
  final ValueChanged<String> onSenden;
  final ValueChanged<String> onFehler;

  const StickerGitter({
    super.key,
    required this.sammlung,
    required this.onSenden,
    required this.onFehler,
  });

  @override
  State<StickerGitter> createState() => _StickerGitterState();
}

class _StickerGitterState extends State<StickerGitter> {
  bool _laeuft = false;

  Future<void> _neu() async {
    if (_laeuft) return;
    setState(() => _laeuft = true);
    try {
      final bild = await Bildwahl.waehlen();
      if (bild != null) {
        await widget.sammlung?.hinzufuegen(await stickerPacken(bild));
      }
    } on BildFehler catch (fehler) {
      widget.onFehler(fehler.text);
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Future<void> _loeschen(String id) async {
    final ja = await nachfragen(
      context,
      tr('Sticker löschen?'),
      tr(
        'Er verschwindet aus deiner Sammlung. Schon verschickte löschen sich '
        'wie jede Nachricht.',
      ),
      tr('Löschen'),
    );
    if (!ja) return;
    await widget.sammlung?.loeschen(id);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final alle = widget.sammlung?.alle ?? const [];
    return GridView.extent(
      maxCrossAxisExtent: 96,
      padding: const EdgeInsets.all(8),
      children: [
        IconButton(
          onPressed: _laeuft ? null : _neu,
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 36),
          color: Farben.fuchs,
          tooltip: tr('Neuer Sticker'),
        ),
        for (final id in alle)
          InkWell(
            key: ValueKey(id),
            canRequestFocus: false,
            borderRadius: BorderRadius.circular(10),
            onTap: () => widget.onSenden(id),
            onLongPress: () => _loeschen(id),
            onSecondaryTap: () => _loeschen(id),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: _Vorschau(widget.sammlung!, id),
            ),
          ),
      ],
    );
  }
}

class _Vorschau extends StatefulWidget {
  final Stickersammlung sammlung;
  final String id;
  const _Vorschau(this.sammlung, this.id);

  @override
  State<_Vorschau> createState() => _VorschauState();
}

class _VorschauState extends State<_Vorschau> {
  late final _bild = widget.sammlung.lesen(widget.id);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _bild,
        builder: (_, stand) => switch (stand) {
          AsyncSnapshot(hasError: true) => const Icon(Icons.broken_image_outlined),
          AsyncSnapshot(:final data?) => Image.memory(
              data.bytes,
              fit: BoxFit.contain,
              semanticLabel: tr('Eigener Sticker'),
            ),
          _ => const SizedBox.shrink(),
        },
      );
}
