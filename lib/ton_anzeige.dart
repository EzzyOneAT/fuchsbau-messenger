import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'sprache.dart';
import 'ton.dart';
import 'tongeraet.dart';

/// Spielt immer höchstens eine Aufnahme ab und weiß, wie weit sie ist.
class Spieler extends ChangeNotifier {
  String? _id;
  Uint8List? _ton;
  Duration _beginn = Duration.zero; // dort ging es zuletzt los
  Duration _stelle = Duration.zero;
  bool _spielt = false;
  bool _laedt = false;
  bool _weg = false;
  Timer? _uhr;

  bool spielt(String id) => _id == id && _spielt;
  bool laedt(String id) => _id == id && _laedt;
  Duration stelle(String id) => _id == id ? _stelle : Duration.zero;

  /// Startet, pausiert oder setzt fort. [laden] holt den Ton erst dann, wenn
  /// er wirklich gebraucht wird.
  Future<void> umschalten(String id, Future<Uint8List> Function() laden) async {
    if (_laedt) return;
    if (spielt(id)) return pause();
    await _starten(id, laden, stelle(id));
  }

  /// Springt an eine Stelle (0 bis 1) und spielt von dort.
  Future<void> springen(
    String id,
    Future<Uint8List> Function() laden,
    double anteil,
    Duration dauer,
  ) async {
    if (_laedt) return;
    await _starten(id, laden, dauer * anteil.clamp(0.0, 1.0));
  }

  Future<void> _starten(
    String id,
    Future<Uint8List> Function() laden,
    Duration ab,
  ) async {
    _uhr?.cancel();
    if (_id != id) _ton = null;
    _id = id;
    _stelle = _beginn = ab;
    _spielt = false;
    _laedt = true;
    notifyListeners();
    try {
      final ton = _ton ?? await laden();
      if (_weg || _id != id) return;
      _ton = ton;
      await Tongeraet.abspielen(ton, ab);
      if (_weg || _id != id) return await Tongeraet.anhalten();
      _spielt = true;
      _uhr = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
    } catch (_) {
      if (!_weg) _vergessen();
      rethrow;
    } finally {
      _laedt = false;
      if (!_weg) notifyListeners();
    }
  }

  Future<void> _tick() async {
    final Duration? gehoert;
    try {
      gehoert = await Tongeraet.stelle();
    } on TonFehler {
      return beenden();
    }
    if (_weg || !_spielt) return;
    if (gehoert == null) {
      _vergessen(); // Zu Ende: Klartext sofort wieder freigeben.
    } else {
      _stelle = _beginn + gehoert;
    }
    notifyListeners();
  }

  Future<void> pause() async {
    _uhr?.cancel();
    _spielt = false;
    notifyListeners();
    await Tongeraet.anhalten();
  }

  /// Hört auf und vergisst den Ton.
  Future<void> beenden() async {
    if (_id == null) return;
    final lief = _spielt;
    _vergessen();
    if (!_weg) notifyListeners();
    if (lief) await Tongeraet.anhalten();
  }

  /// Gibt es die Nachricht nicht mehr, darf man sie auch nicht mehr hören.
  void pruefen(bool Function(String id) gibtEs) {
    final id = _id;
    if (id != null && !gibtEs(id)) unawaited(beenden());
  }

  void _vergessen() {
    _uhr?.cancel();
    _id = null;
    _ton = null;
    _spielt = false;
    _stelle = _beginn = Duration.zero;
  }

  @override
  void dispose() {
    _weg = true;
    unawaited(beenden());
    super.dispose();
  }
}

/// Abspielknopf, Wellenform und Zeit. Antippen der Wellenform springt.
class TonLeiste extends StatelessWidget {
  final Spieler spieler;
  final String id;
  final Uint8List wellenform;
  final Duration dauer;

  /// Holt den Ton. null, solange er noch heruntergeladen wird.
  final Future<Uint8List> Function()? laden;
  final void Function(Object fehler) onFehler;

  const TonLeiste({
    super.key,
    required this.spieler,
    required this.id,
    required this.wellenform,
    required this.dauer,
    required this.laden,
    required this.onFehler,
  });

  Future<void> _versuchen(Future<void> Function() aktion) async {
    try {
      await aktion();
    } catch (fehler) {
      onFehler(fehler);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: spieler,
      builder: (context, _) {
        final holen = laden;
        final spielt = spieler.spielt(id);
        final stelle = spieler.stelle(id);
        final anteil = dauer == Duration.zero
            ? 0.0
            : stelle.inMilliseconds / dauer.inMilliseconds;
        return Row(
          children: [
            IconButton(
              onPressed: holen == null || spieler.laedt(id)
                  ? null
                  : () => _versuchen(() => spieler.umschalten(id, holen)),
              icon: Icon(spielt ? Icons.pause : Icons.play_arrow),
              iconSize: 32,
              color: Colors.white,
              tooltip: spielt ? tr('Pause') : tr('Abspielen'),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, platz) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: holen == null
                      ? null
                      : (tipp) => _versuchen(
                            () => spieler.springen(
                              id,
                              holen,
                              tipp.localPosition.dx / platz.maxWidth,
                              dauer,
                            ),
                          ),
                  child: CustomPaint(
                    size: const Size(double.infinity, 40),
                    painter: _WellenMaler(wellenform, anteil),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              Ton.text(stelle == Duration.zero ? dauer : stelle),
              style: const TextStyle(
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _WellenMaler extends CustomPainter {
  final Uint8List werte;
  final double anteil; // schon gehört
  const _WellenMaler(this.werte, this.anteil);

  @override
  void paint(Canvas canvas, Size size) {
    final schritt = size.width / werte.length;
    final stift = Paint()
      ..strokeWidth = schritt * 0.55
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < werte.length; i++) {
      final hoehe = 3 + werte[i] / 255 * (size.height - 6);
      final x = (i + 0.5) * schritt;
      stift.color = i < anteil * werte.length ? Colors.white : Colors.white38;
      canvas.drawLine(
        Offset(x, (size.height - hoehe) / 2),
        Offset(x, (size.height + hoehe) / 2),
        stift,
      );
    }
  }

  @override
  bool shouldRepaint(_WellenMaler alt) =>
      alt.anteil != anteil || alt.werte != werte;
}

/// Ersetzt das Textfeld, solange man etwas aufnimmt: Man sieht Zeit und
/// Lautstärke, kann die Aufnahme anhören, löschen oder senden.
class AufnahmeLeiste extends StatefulWidget {
  final Spieler spieler;
  final void Function(Uint8List ton) onSenden;
  final VoidCallback onVerwerfen;
  final void Function(Object fehler) onFehler;

  const AufnahmeLeiste({
    super.key,
    required this.spieler,
    required this.onSenden,
    required this.onVerwerfen,
    required this.onFehler,
  });

  @override
  State<AufnahmeLeiste> createState() => _AufnahmeLeisteState();
}

class _AufnahmeLeisteState extends State<AufnahmeLeiste>
    with WidgetsBindingObserver {
  static const _id = 'entwurf';

  bool _laeuft = false;
  bool _fertig = false; // Diese Leiste hat nichts mehr zu tun.
  Uint8List? _ton; // nach dem Anhalten
  Uint8List? _welle;
  Duration _dauer = Duration.zero;
  double _pegel = 0;
  Timer? _uhr;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_starten());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _uhr?.cancel();
    if (!_fertig && _ton == null) unawaited(_mikrofonAus());
    super.dispose();
  }

  static Future<void> _mikrofonAus() async {
    try {
      await Tongeraet.verwerfen();
    } on TonFehler {
      // Dann war es schon aus.
    }
  }

  // Im Hintergrund wird nicht weiter aufgenommen. Das Mikrofon soll nie an
  // sein, ohne dass man es sieht.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isAndroid && state == AppLifecycleState.paused) {
      unawaited(_anhalten());
    }
  }

  Future<void> _starten() async {
    try {
      await Tongeraet.aufnehmen();
    } on TonFehler catch (fehler) {
      _aufgeben(fehler);
      return;
    }
    if (!mounted) return _mikrofonAus(); // Chat inzwischen verlassen
    setState(() => _laeuft = true);
    _uhr = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  Future<void> _tick() async {
    try {
      final (dauer, pegel) = await Tongeraet.stand();
      if (!mounted || !_laeuft) return;
      setState(() {
        _dauer = dauer;
        _pegel = pegel;
      });
      if (dauer >= Ton.laengstens) await _anhalten();
    } on TonFehler catch (fehler) {
      _aufgeben(fehler);
    }
  }

  void _aufgeben(Object fehler) {
    if (!mounted || _fertig) return;
    _uhr?.cancel();
    widget.onFehler(fehler);
    widget.onVerwerfen();
  }

  Future<void> _anhalten() async {
    if (!_laeuft) return;
    _laeuft = false;
    _uhr?.cancel();
    try {
      final ton = await Tongeraet.stopp();
      if (!mounted) return;
      setState(() {
        _ton = ton;
        _dauer = Ton.dauer(ton.length);
      });
    } on TonFehler catch (fehler) {
      _aufgeben(fehler);
    }
  }

  Future<void> _verwerfen() async {
    _fertig = true;
    _uhr?.cancel();
    await widget.spieler.beenden();
    if (_ton == null) await _mikrofonAus();
    if (mounted) widget.onVerwerfen();
  }

  Future<void> _senden() async {
    await _anhalten();
    final ton = _ton;
    if (ton == null || !mounted) return;
    if (Ton.dauer(ton.length) < const Duration(milliseconds: 500)) {
      return _aufgeben(const TonFehler('Die Aufnahme war zu kurz.'));
    }
    _fertig = true;
    await widget.spieler.beenden();
    if (mounted) widget.onSenden(ton);
  }

  @override
  Widget build(BuildContext context) {
    final ton = _ton;
    return Container(
      color: Farben.leiste,
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          IconButton(
            onPressed: _verwerfen,
            icon: const Icon(Icons.delete_outline),
            color: Farben.warnung,
            tooltip: tr('Aufnahme löschen'),
          ),
          Expanded(
            child: ton == null
                ? _laufend()
                : TonLeiste(
                    spieler: widget.spieler,
                    id: _id,
                    wellenform: _welle ??= Ton.wellenform(ton),
                    dauer: _dauer,
                    laden: () async => ton,
                    onFehler: widget.onFehler,
                  ),
          ),
          if (_laeuft)
            IconButton(
              onPressed: _anhalten,
              icon: const Icon(Icons.stop_circle_outlined),
              color: Farben.fuchs,
              tooltip: tr('Aufnahme anhalten'),
            ),
          const SizedBox(width: 8),
          IconButton.filled(
            onPressed: _laeuft || ton != null ? _senden : null,
            icon: const Icon(Icons.send),
            tooltip: tr('Sprachnachricht senden'),
          ),
        ],
      ),
    );
  }

  Widget _laufend() {
    return Row(
      children: [
        const SizedBox(width: 4),
        Icon(Icons.mic, color: Farben.warnung, semanticLabel: tr(
          'Aufnahme',
        )),
        const SizedBox(width: 8),
        Text(
          Ton.text(_dauer),
          style: const TextStyle(
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: LinearProgressIndicator(
            // Leises sichtbarer machen: Das Ohr hört auch nicht linear.
            value: (_pegel * 4).clamp(0.0, 1.0),
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            color: Farben.fuchs,
            backgroundColor: Farben.rand,
          ),
        ),
      ],
    );
  }
}
