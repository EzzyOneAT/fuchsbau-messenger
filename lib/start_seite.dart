import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'code.dart';
import 'datenschutz_seite.dart';
import 'farben.dart';
import 'koppeln_seite.dart';
import 'koppelung.dart';
import 'leitung.dart';
import 'server_felder.dart';
import 'sicherung_seite.dart';
import 'sprache.dart';

/// Erscheint nur beim ersten Start: Name und Server eingeben, Konto anlegen.
class StartSeite extends StatefulWidget {
  /// Legt das Konto an: erzeugt die Schlüssel und meldet sich am Server an.
  final Future<void> Function(
    Uri adresse,
    String serverCode,
    String einladung,
    String name,
  ) onAnlegen;

  /// Holt ein Konto aus einer Sicherung zurück.
  final Future<void> Function(Uint8List datei, String passwort) onZurueckholen;

  /// Übernimmt ein Konto von einem anderen Gerät, das es behält.
  final Future<void> Function(Koppelung koppelung) onKoppeln;

  /// Wurde dieses Gerät gerade abgemeldet?
  final bool abgemeldet;

  const StartSeite({
    super.key,
    required this.onAnlegen,
    required this.onZurueckholen,
    required this.onKoppeln,
    this.abgemeldet = false,
  });

  @override
  State<StartSeite> createState() => _StartSeiteState();
}

class _StartSeiteState extends State<StartSeite> {
  final _nameFeld = TextEditingController();
  // Nur beim Testen in Android Studio schon ausgefüllt:
  // 127.0.0.1 heißt „dieser PC selbst“, und 10.0.2.2 ist im Android-Emulator
  // die Adresse deines PCs.
  final _serverFeld = TextEditingController(
    text: !kDebugMode
        ? ''
        : Platform.isAndroid
            ? '10.0.2.2:8765'
            : '127.0.0.1:8765',
  );

  final _codeFeld = TextEditingController();
  final _einladungFeld = TextEditingController();

  bool _laedt = false;
  String? _fehler;

  @override
  void dispose() {
    _nameFeld.dispose();
    _serverFeld.dispose();
    _codeFeld.dispose();
    _einladungFeld.dispose();
    super.dispose();
  }

  void _zurueckholen() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => WiederherstellenSeite(onHolen: widget.onZurueckholen),
      ),
    );
  }

  void _koppeln() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => KoppelnSeite(
          onKoppeln: widget.onKoppeln,
          adresse: _serverFeld.text,
          code: _codeFeld.text,
        ),
      ),
    );
  }

  Future<void> _kontoAnlegen() async {
    if (_laedt) return;
    final name = _nameFeld.text.trim();
    final eingabe = ServerFelder.lesen(_serverFeld.text, _codeFeld.text);
    final adresse = eingabe.adresse;
    final code = eingabe.code;

    if (name.isEmpty) {
      setState(() => _fehler = tr('Bitte gib einen Namen ein.'));
      return;
    }
    if (adresse == null || code == null) {
      setState(() => _fehler = eingabe.fehler);
      return;
    }
    final einladung = einladungLesen(_einladungFeld.text);
    if (einladung == null) {
      setState(() => _fehler =
          tr('Der Einladungs-Code sieht so aus: EIN-7K2M-9QXD-4TRW-H6PA'));
      return;
    }

    setState(() {
      _laedt = true;
      _fehler = null;
    });

    try {
      await widget.onAnlegen(adresse, code, einladung, name);
    } on VerbindungsFehler catch (fehler) {
      if (mounted) setState(() => _fehler = fehler.text);
    } catch (fehler) {
      debugPrint('Konto anlegen: ${fehler.runtimeType}');
      if (mounted) {
        setState(() => _fehler = tr('Das Konto konnte nicht gespeichert werden.'));
      }
    }
    if (mounted) setState(() => _laedt = false);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Liegt hinter dem Scaffold, damit das Bild nicht springt,
        // wenn die Tastatur aufgeht.
        Image.asset(
          'assets/bilder/hintergrund_handy.png',
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: _formular(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _formular() {
    return Card(
      color: Farben.leiste,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Fuchsbau Messenger',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              tr('Ende-zu-Ende-verschlüsselt (Testversion)'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Farben.minze),
            ),
            if (widget.abgemeldet) ...[
              const SizedBox(height: 12),
              Text(
                tr(
                  'Dieses Gerät wurde abgemeldet. Hier ist nichts mehr gespeichert.',
                ),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 20),
            TextField(
              controller: _nameFeld,
              maxLength: 20,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: tr('Dein Name')),
            ),
            const SizedBox(height: 8),
            ServerFelder(
              adresse: _serverFeld,
              code: _codeFeld,
              einladung: _einladungFeld,
              onFertig: _kontoAnlegen,
            ),
            if (_fehler != null) ...[
              const SizedBox(height: 12),
              Text(_fehler!, style: const TextStyle(color: Farben.warnung)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _laedt ? null : _kontoAnlegen,
              child: Text(_laedt ? tr('Einen Moment …') : tr('Konto anlegen')),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _laedt ? null : _zurueckholen,
              child: Text(tr('Ich habe eine Sicherung')),
            ),
            TextButton(
              onPressed: _laedt ? null : _koppeln,
              child: Text(tr('Mit meinem Handy koppeln')),
            ),
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const DatenschutzSeite()),
              ),
              child: Text(tr('Datenschutz')),
            ),
          ],
        ),
      ),
    );
  }
}
