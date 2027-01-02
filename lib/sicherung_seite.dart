import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'dateiwahl.dart';
import 'farben.dart';
import 'leitung.dart';
import 'sicherung.dart';
import 'sperre.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Schreibt das Konto in eine verschlüsselte Datei.
class SicherungSeite extends StatefulWidget {
  final Verbindung verbindung;
  const SicherungSeite({super.key, required this.verbindung});

  @override
  State<SicherungSeite> createState() => _SicherungSeiteState();
}

class _SicherungSeiteState extends State<SicherungSeite> {
  String? _passwort; // null = noch nicht angefangen
  bool _laeuft = false;
  bool _fertig = false;

  void _meldung(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Wer nur kurz ein entsperrtes Handy in der Hand hat, soll das Konto nicht
  /// mitnehmen können.
  Future<void> _anfangen() async {
    if (await Sperre.fragen() == Entsperrt.nein || !mounted) return;
    setState(() => _passwort = Sicherung.neuesPasswort());
  }

  Future<void> _speichern() async {
    final v = widget.verbindung;
    final sicherung = v.sicherungErstellen();
    if (_laeuft || sicherung == null) return;
    if (!v.verbunden) return _meldung(tr('Gerade keine Verbindung zum Server.'));
    setState(() => _laeuft = true);
    try {
      final tag = DateTime.now().toIso8601String().substring(0, 10);
      final da = await Dateiwahl.speichern(
        'Fuchsbau-Sicherung-$tag.fuchsbau',
        sicherung.verschliessen(_passwort!),
      );
      if (!da) return;
      // Erst jetzt gilt sie, und eine ältere nicht mehr.
      if (await v.sicherungGilt(sicherung)) {
        if (mounted) setState(() => _fertig = true);
      } else {
        _meldung(tr(
          'Diese Datei gilt noch nicht. Speichere sie bitte noch einmal.',
        ));
      }
    } on DateiwahlFehler catch (fehler) {
      _meldung(fehler.text);
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final passwort = _passwort;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Konto sichern'))),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: passwort == null ? _erklaerung() : _schritte(passwort),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _erklaerung() => [
        Text(
          tr(
            'Geht dein Gerät kaputt oder verloren, ist dein Konto ohne Sicherung '
            'für immer weg. Hier speicherst du es in einer verschlüsselten Datei.',
          ),
        ),
        const SizedBox(height: 16),
        Text(
          tr(
            'Enthalten: dein Code, deine Kontakte und Gruppen, dein Profilbild und '
            'deine Einstellungen.\n\n'
            'Nicht enthalten: deine Chats. Und Gruppen, die du erst danach '
            'anlegst.',
          ),
          style: TextStyle(color: Farben.leise),
        ),
        const SizedBox(height: 16),
        Text(
          tr(
            'Es gilt immer nur deine neueste Sicherung. Die alten kannst du löschen.',
          ),
          style: TextStyle(color: Farben.leise),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _anfangen,
          child: Text(tr('Sicherung erstellen')),
        ),
      ];

  List<Widget> _schritte(String passwort) => [
        Text(
          tr('1. Schreib dir dieses Passwort auf Papier.'),
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Farben.karte,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Farben.fuchs),
          ),
          child: SelectableText(
            // Zwei Zeilen lassen sich leichter abschreiben.
            '${passwort.substring(0, 14)}\n${passwort.substring(15)}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 20, height: 1.5),
          ),
        ),
        TextButton.icon(
          onPressed: () => Clipboard.setData(ClipboardData(text: passwort)),
          icon: const Icon(Icons.copy),
          label: Text(tr('Passwort kopieren')),
        ),
        Text(
          tr(
            'Ohne das Passwort ist die Datei wertlos, und niemand kann es dir '
            'wieder sagen. Heb beides getrennt voneinander auf.',
          ),
          style: TextStyle(color: Farben.leise),
        ),
        const SizedBox(height: 24),
        Text(
          tr('2. Speichere die Datei. Am besten nicht nur auf diesem Gerät.'),
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        if (_fertig) ...[
          const Icon(Icons.check_circle, color: Farben.minze, size: 40),
          const SizedBox(height: 8),
          Text(tr('Gespeichert. Diese Sicherung gilt ab jetzt.'),
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Ich habe das Passwort notiert')),
          ),
        ] else
          FilledButton(
            onPressed: _laeuft ? null : _speichern,
            child: Text(_laeuft ? tr('Einen Moment …') : tr('Datei speichern')),
          ),
      ];
}

/// Holt das Konto auf einem neuen Gerät aus der Datei zurück.
class WiederherstellenSeite extends StatefulWidget {
  /// Wirft [SicherungsFehler] oder [VerbindungsFehler], wenn etwas nicht passt.
  final Future<void> Function(Uint8List datei, String passwort) onHolen;
  const WiederherstellenSeite({super.key, required this.onHolen});

  @override
  State<WiederherstellenSeite> createState() => _WiederherstellenSeiteState();
}

class _WiederherstellenSeiteState extends State<WiederherstellenSeite> {
  final _feld = TextEditingController();
  Uint8List? _datei;
  bool _laeuft = false;
  String? _fehler;

  @override
  void dispose() {
    _feld.dispose();
    super.dispose();
  }

  Future<void> _tun(Future<void> Function() aufgabe) async {
    if (_laeuft) return;
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      await aufgabe();
    } on SicherungsFehler catch (fehler) {
      _fehler = fehler.text;
    } on DateiwahlFehler catch (fehler) {
      _fehler = fehler.text;
    } on VerbindungsFehler catch (fehler) {
      _fehler = fehler.text;
    } catch (fehler) {
      debugPrint('Wiederherstellen: ${fehler.runtimeType}');
      _fehler = tr(
        'Das Konto konnte nicht geholt werden. Versuch es noch einmal.',
      );
    }
    if (mounted) setState(() => _laeuft = false);
  }

  Future<void> _waehlen() async => _datei =
      (await Dateiwahl.oeffnen(Dateisorte.sicherung))?.inhalt ?? _datei;

  Future<void> _holen() async {
    await widget.onHolen(_datei!, _feld.text);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final fehler = _fehler;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Konto zurückholen'))),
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
                      'Wähle deine neueste Sicherung und gib das Passwort dazu '
                      'ein. Dein altes Gerät wird dabei abgemeldet.',
                    ),
                  ),
                  const SizedBox(height: 20),
                  OutlinedButton.icon(
                    onPressed: _laeuft ? null : () => _tun(_waehlen),
                    icon: Icon(_datei == null ? Icons.folder_open : Icons.check),
                    label: Text(_datei == null ? tr('Datei auswählen') : tr(
                      'Datei ausgewählt',
                    )),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _feld,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: tr('Passwort der Sicherung'),
                      helperText: tr(
                        'Kleinbuchstaben und fehlende Striche sind egal.',
                      ),
                      helperMaxLines: 3,
                    ),
                  ),
                  if (fehler != null) ...[
                    const SizedBox(height: 12),
                    Text(fehler, style: const TextStyle(color: Farben.warnung)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _laeuft || _datei == null ? null : () => _tun(_holen),
                    child: Text(_laeuft ? tr('Einen Moment …') : tr(
                      'Konto zurückholen',
                    )),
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
