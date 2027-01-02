import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'anruf.dart';
import 'bausteine.dart';
import 'farben.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Ist zu sehen, solange es klingelt oder jemand spricht. Zu geht sie erst mit
/// dem Anruf selbst.
class AnrufSeite extends StatefulWidget {
  final Verbindung verbindung;
  final Anruf anruf;

  const AnrufSeite({super.key, required this.verbindung, required this.anruf});

  @override
  State<AnrufSeite> createState() => _AnrufSeiteState();
}

class _AnrufSeiteState extends State<AnrufSeite> {
  late final Timer _uhr;

  Anruf get _anruf => widget.anruf;
  Anrufe get _anrufe => widget.verbindung.anrufe;

  @override
  void initState() {
    super.initState();
    _anrufe.addListener(_neu);
    _uhr = Timer.periodic(const Duration(seconds: 1), (_) => _neu());
  }

  @override
  void dispose() {
    _uhr.cancel();
    _anrufe.removeListener(_neu);
    super.dispose();
  }

  void _neu() => setState(() {});

  String get _text {
    if (_anruf.stockt) return tr('Die Verbindung stockt …');
    if (_anruf.stand != AnrufStand.spricht) return _anruf.stand.text;
    final sekunden = _anruf.dauer.inSeconds;
    return '${sekunden ~/ 60}:${'${sekunden % 60}'.padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.verbindung.kontakt(_anruf.partner)?.name ?? tr('Kontakt');
    final klingelt = _anruf.stand == AnrufStand.klingelt;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(32),
              child: Column(
                children: [
                  Profilbild(
                    name: name,
                    bild: widget.verbindung.profilbild(_anruf.partner),
                    groesse: 128,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _text,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      color: _anruf.stockt ? Farben.gelb : Farben.leise,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock, size: 16, color: Farben.minze),
                      SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          tr('Ende-zu-Ende-verschlüsselt'),
                          style: TextStyle(color: Farben.minze),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 56),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 28,
                    runSpacing: 24,
                    children: [
                      if (!klingelt)
                        _Knopf(
                          text: tr('Stumm'),
                          symbol: _anruf.stumm ? Icons.mic_off : Icons.mic,
                          an: _anruf.stumm,
                          onTap: () => _anrufe.stummSetzen(!_anruf.stumm),
                        ),
                      _Knopf(
                        text: klingelt ? tr('Ablehnen') : tr('Auflegen'),
                        symbol: Icons.call_end,
                        farbe: Farben.warnung,
                        onTap: _anrufe.auflegen,
                      ),
                      if (klingelt)
                        _Knopf(
                          text: tr('Annehmen'),
                          symbol: Icons.call,
                          farbe: Farben.minze,
                          onTap: _anrufe.annehmen,
                        ),
                      if (!klingelt && Platform.isAndroid)
                        _Knopf(
                          text: tr('Lautsprecher'),
                          symbol: Icons.volume_up,
                          an: _anruf.laut,
                          onTap: () => _anrufe.lautSetzen(!_anruf.laut),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Knopf extends StatelessWidget {
  final String text;
  final IconData symbol;
  final Color? farbe;
  final bool? an; // null: kein Schalter
  final VoidCallback onTap;

  const _Knopf({
    required this.text,
    required this.symbol,
    required this.onTap,
    this.farbe,
    this.an,
  });

  @override
  Widget build(BuildContext context) {
    final hell = farbe ?? (an ?? false ? Colors.white : null);
    return Semantics(
      button: true,
      toggled: an,
      label: text,
      onTap: onTap,
      excludeSemantics: true,
      child: SizedBox(
        width: 92,
        child: Column(
          children: [
            IconButton.filled(
              onPressed: onTap,
              icon: Icon(symbol),
              iconSize: 30,
              padding: const EdgeInsets.all(18),
              style: IconButton.styleFrom(
                backgroundColor: hell ?? Farben.fremdeBlase,
                foregroundColor: hell == null ? Colors.white : Farben.hintergrund,
              ),
            ),
            const SizedBox(height: 8),
            FittedBox(fit: BoxFit.scaleDown, child: Text(text)),
          ],
        ),
      ),
    );
  }
}
