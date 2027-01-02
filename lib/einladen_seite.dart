import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'adresse.dart';
import 'farben.dart';
import 'modelle.dart';
import 'qr_bild.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Holt beim Server eine Einladung für einen neuen Freund und zeigt sie. Wer
/// das darf, bestimmt der Server.
class EinladenSeite extends StatefulWidget {
  final Konto konto;
  final Verbindung verbindung;

  const EinladenSeite({super.key, required this.konto, required this.verbindung});

  @override
  State<EinladenSeite> createState() => _EinladenSeiteState();
}

class _EinladenSeiteState extends State<EinladenSeite> {
  String? _text;
  bool _laedt = false;

  @override
  void initState() {
    super.initState();
    _holen();
  }

  Future<void> _holen() async {
    setState(() => _laedt = true);
    final code = await widget.verbindung.einladen();
    if (!mounted) return;
    setState(() {
      _laedt = false;
      _text = code == null
          ? null
          : serverText(widget.konto.adresse, widget.konto.serverCode, code);
    });
  }

  Future<void> _kopieren(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Einladung kopiert.'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Freund einladen'))),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr(
                      'Diese Einladung gilt für EINEN neuen Freund und 7 Tage. '
                      'Er scannt sie beim ersten Start der App oder fügt den '
                      'kopierten Text bei „Server-Adresse“ ein.',
                    ),
                    style: TextStyle(color: Farben.leise),
                  ),
                  const SizedBox(height: 24),
                  if (text != null) ...[
                    Center(child: QrBild(text: text)),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: () => _kopieren(text),
                      icon: const Icon(Icons.copy),
                      label: Text(tr('Einladung kopieren')),
                    ),
                  ] else if (!_laedt)
                    Text(
                      tr(
                        'Der Server hat keine Einladung geschickt. '
                        'Versuch es in einer Minute noch einmal.',
                      ),
                      style: TextStyle(color: Farben.warnung),
                    ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _laedt ? null : _holen,
                    child: Text(_laedt ? tr('Einen Moment …') : tr('Neue Einladung')),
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
