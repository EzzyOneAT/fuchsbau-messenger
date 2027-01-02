import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'code.dart';
import 'qr_bild.dart';
import 'scanner.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Zeigt den eigenen Code und nimmt den Code von anderen entgegen.
class HinzufuegenSeite extends StatefulWidget {
  final Verbindung verbindung;
  final String meinCode;

  const HinzufuegenSeite({
    super.key,
    required this.verbindung,
    required this.meinCode,
  });

  @override
  State<HinzufuegenSeite> createState() => _HinzufuegenSeiteState();
}

class _HinzufuegenSeiteState extends State<HinzufuegenSeite> {
  final _codeFeld = TextEditingController();
  String? _fehler;

  @override
  void dispose() {
    _codeFeld.dispose();
    super.dispose();
  }

  void _anfragen() {
    final code = codeLesen(_codeFeld.text);
    if (code == null) {
      setState(() => _fehler = tr('Muss so aussehen: FUX-7K2M-9QXD-4TRW-H6PA'));
      return;
    }
    if (code == widget.meinCode) {
      setState(() => _fehler = tr('Das ist dein eigener Code.'));
      return;
    }
    if (widget.verbindung.istBlockiert(code)) {
      setState(() => _fehler = tr(
        'Den hast du blockiert. Gib ihn zuerst in den '
        'Einstellungen frei.',
      ));
      return;
    }
    if (!widget.verbindung.verbunden || !widget.verbindung.anfrageSenden(code)) {
      setState(() => _fehler = tr('Gerade keine Verbindung zum Server.'));
      return;
    }
    // Ob es den Code gibt, meldet der Server auf der Kontaktseite.
    Navigator.pop(context);
  }

  Future<void> _scannen() async {
    final code = await Scanner.scannen(tr('QR-Code scannen'), codeLesen);
    if (code == null || !mounted) return;
    _codeFeld.text = code;
    _anfragen();
  }

  Future<void> _kopieren() async {
    await Clipboard.setData(ClipboardData(text: widget.meinCode));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Code kopiert'))));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Kontakt hinzufügen'))),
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
                    tr('Dein Code'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Center(child: QrBild(text: widget.meinCode)),
                  const SizedBox(height: 12),
                  SelectableText(
                    widget.meinCode,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 17),
                  ),
                  TextButton.icon(
                    onPressed: _kopieren,
                    icon: const Icon(Icons.copy),
                    label: Text(tr('Code kopieren')),
                  ),
                  const Divider(height: 40),
                  TextField(
                    controller: _codeFeld,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.characters,
                    onSubmitted: (_) => _anfragen(),
                    decoration: InputDecoration(
                      labelText: tr('Code des anderen'),
                      hintText: 'FUX-…',
                      errorText: _fehler,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _anfragen,
                    child: Text(tr('Anfrage senden')),
                  ),
                  // Den Scanner gibt es nur unter Android.
                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _scannen,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: Text(tr('QR-Code scannen')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
