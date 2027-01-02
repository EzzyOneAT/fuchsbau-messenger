import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bild_saeubern.dart';
import 'dateien.dart';
import 'farben.dart';
import 'nachricht.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// „4,2 MB“ oder „350 KB“
String groesseText(int bytes) => bytes >= 1000 * 1000
    ? '${(bytes / 1000 / 1000).toStringAsFixed(1).replaceAll('.', aufEnglisch ? '.' : ',')} MB'
    : '${(bytes / 1000).ceil()} KB';

/// Entschlüsselt ein Bild und zeigt es. Der Klartext liegt nur im
/// Arbeitsspeicher und verschwindet mit diesem Baustein.
class BildAnzeige extends StatefulWidget {
  final Verbindung verbindung;
  final String partner;
  final Nachricht nachricht;

  /// So viele Bildpunkte braucht die längere Seite höchstens. Verschickt und
  /// gespeichert ist immer das Original, das hier spart nur Arbeitsspeicher.
  final int bildpunkte;
  final BoxFit form;

  /// Läuft, wenn das Bild fertig ausgepackt ist, aber noch BEVOR man es sieht.
  /// Bei false wird es nicht gezeigt.
  final Future<bool> Function()? vorDemZeigen;

  const BildAnzeige({
    super.key,
    required this.verbindung,
    required this.partner,
    required this.nachricht,
    required this.bildpunkte,
    this.form = BoxFit.contain,
    this.vorDemZeigen,
  });

  @override
  State<BildAnzeige> createState() => _BildAnzeigeState();
}

class _BildAnzeigeState extends State<BildAnzeige> {
  ImageProvider? _bild;
  bool _kaputt = false;

  @override
  void initState() {
    super.initState();
    _laden();
  }

  @override
  void dispose() {
    _bild?.evict();
    super.dispose();
  }

  Future<void> _laden() async {
    final Uint8List bytes;
    try {
      bytes = await widget.verbindung.bildLesen(widget.partner, widget.nachricht);
    } on DateiFehler {
      if (mounted) setState(() => _kaputt = true);
      return;
    } on BildFehler {
      if (mounted) setState(() => _kaputt = true);
      return;
    }
    if (!mounted) return;
    final bild = ResizeImage(
      MemoryImage(bytes),
      width: widget.bildpunkte,
      height: widget.bildpunkte,
      policy: ResizeImagePolicy.fit,
    );
    var ok = true;
    if (widget.vorDemZeigen case final vorher?) {
      // Große Bilder brauchen etwas. Das soll nicht von der Zeit abgehen.
      await precacheImage(bild, context, onError: (_, _) => ok = false);
      ok = ok && mounted && await vorher();
    }
    if (!mounted) {
      unawaited(bild.evict());
      return;
    }
    setState(() {
      _bild = ok ? bild : null;
      _kaputt = !ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bild = _bild;
    if (_kaputt) return const _Kaputt();
    if (bild == null) return const SizedBox.expand();
    return Image(
      image: bild,
      fit: widget.form,
      gaplessPlayback: true,
      semanticLabel: tr('Bild'),
      errorBuilder: (_, _, _) => const _Kaputt(),
    );
  }
}

class _Kaputt extends StatelessWidget {
  const _Kaputt();

  @override
  Widget build(BuildContext context) => Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: Farben.leise,
          semanticLabel: tr('Bild kann nicht angezeigt werden'),
        ),
      );
}

/// Ein Bild im Vollbild, mit zwei Fingern (oder dem Mausrad) zoombar.
/// Löscht sich die Nachricht, schließt sich auch diese Seite. Ein Bild von
/// jemand anderem ist danach für immer weg.
class BildSeite extends StatefulWidget {
  final Verbindung verbindung;
  final String partner;
  final Nachricht nachricht;

  const BildSeite({
    super.key,
    required this.verbindung,
    required this.partner,
    required this.nachricht,
  });

  @override
  State<BildSeite> createState() => _BildSeiteState();
}

class _BildSeiteState extends State<BildSeite> {
  bool _zu = false;
  Timer? _uhr;

  @override
  void initState() {
    super.initState();
    widget.verbindung.addListener(_pruefen);
  }

  @override
  void dispose() {
    _uhr?.cancel();
    widget.verbindung.removeListener(_pruefen);
    if (!widget.nachricht.eigene) {
      unawaited(widget.verbindung
          .bildGeschlossen(widget.partner, widget.nachricht.id));
    }
    super.dispose();
  }

  Future<bool> _zeitStarten() async {
    final ok = await widget.verbindung
        .bildAngesehen(widget.partner, widget.nachricht.id);
    if (ok && mounted) {
      _uhr = Timer.periodic(const Duration(milliseconds: 200), (_) {
        _pruefen();
        if (mounted) setState(() {});
      });
    }
    return ok;
  }

  String _titel(Bild bild) {
    final n = widget.verbindung.nachricht(widget.partner, widget.nachricht.id);
    if (_uhr == null || n == null) {
      return '${bild.breite} × ${bild.hoehe} · ${groesseText(bild.groesse)}';
    }
    final rest = widget.verbindung.rest(n).inMilliseconds / 1000;
    return tr('Löscht sich in {1} s', [rest.ceil()]);
  }

  void _pruefen() {
    final weg = widget.verbindung
            .nachricht(widget.partner, widget.nachricht.id) ==
        null;
    if (!weg || _zu || !mounted) return;
    _zu = true;
    final route = ModalRoute.of(context);
    if (route != null) Navigator.of(context).removeRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    final bild = widget.nachricht.anhang! as Bild;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(
          _titel(bild),
          style: const TextStyle(fontSize: 14, color: Farben.leise),
        ),
      ),
      body: SafeArea(
        child: InteractiveViewer(
          maxScale: 10,
          child: Center(
            child: BildAnzeige(
              verbindung: widget.verbindung,
              partner: widget.partner,
              nachricht: widget.nachricht,
              bildpunkte: 4096,
              vorDemZeigen: widget.nachricht.eigene ? null : _zeitStarten,
            ),
          ),
        ),
      ),
    );
  }
}

/// Vor dem Senden: Bild noch einmal ansehen und einen Text dazuschreiben.
/// Gibt den Text zurück, oder null bei „Zurück“.
class VorschauSeite extends StatefulWidget {
  final SauberesBild bild;
  final String empfaenger;

  const VorschauSeite({super.key, required this.bild, required this.empfaenger});

  @override
  State<VorschauSeite> createState() => _VorschauSeiteState();
}

class _VorschauSeiteState extends State<VorschauSeite> {
  final _text = TextEditingController();
  late final _bild = ResizeImage(
    MemoryImage(widget.bild.bytes),
    width: 2048,
    height: 2048,
    policy: ResizeImagePolicy.fit,
  );

  @override
  void dispose() {
    _bild.evict();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Bild an {1}', [widget.empfaenger]))),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Image(
                  image: _bild,
                  fit: BoxFit.contain,
                  semanticLabel: tr('Vorschau'),
                  errorBuilder: (_, _, _) => const _Kaputt(),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                tr(
                  'Originalqualität, {1}. '
                  'Ort und andere versteckte Daten sind entfernt. '
                  'Nach dem Ansehen löscht es sich.',
                  [groesseText(widget.bild.bytes.length)],
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Farben.leise),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 3,
                      maxLength: 1000,
                      textCapitalization: TextCapitalization.sentences,
                      enableIMEPersonalizedLearning: false,
                      decoration: InputDecoration(
                        hintText: tr('Text dazu (muss nicht sein)'),
                        counterText: '',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: () => Navigator.pop(context, _text.text.trim()),
                    icon: const Icon(Icons.send),
                    tooltip: tr('Bild senden'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
