import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'farben.dart';
import 'koppelung.dart';
import 'modelle.dart';
import 'scanner.dart';
import 'sperre.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Koppelt am ersten Gerät ein zweites und meldet es wieder ab.
class ZweitesGeraetSeite extends StatefulWidget {
  final Konto konto;
  final Verbindung verbindung;
  const ZweitesGeraetSeite({
    super.key,
    required this.konto,
    required this.verbindung,
  });

  @override
  State<ZweitesGeraetSeite> createState() => _ZweitesGeraetSeiteState();
}

class _ZweitesGeraetSeiteState extends State<ZweitesGeraetSeite> {
  final _feld = TextEditingController();
  bool _laeuft = false;
  String? _fehler;

  @override
  void dispose() {
    _feld.dispose();
    super.dispose();
  }

  Future<void> _scannen() async {
    final passwort =
        await Scanner.scannen(tr('Zweites Gerät scannen'), Koppelung.qrLesen);
    if (passwort == null || !mounted) return;
    _feld.text = passwort;
    await _koppeln();
  }

  Future<void> _koppeln() async {
    final passwort = Koppelung.passwortLesen(_feld.text);
    if (_laeuft) return;
    if (passwort == null) {
      setState(() => _fehler = tr('Der Code hat 24 Zeichen in 6 Blöcken.'));
      return;
    }
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    // Wer den Code eines Fremden eingibt, gibt ihm sein ganzes Konto.
    final ja = await nachfragen(
      context,
      tr('Ist das DEIN Gerät?'),
      tr(
        'Das Gerät mit diesem Code kann danach alle deine Nachrichten lesen und '
        'in deinem Namen schreiben. Hat dir jemand den Code geschickt? Dann '
        'ist es ein Betrug. Brich ab.',
      ),
      tr('Mein Gerät'),
    );
    final darf = ja && await Sperre.fragen() != Entsperrt.nein;
    final da = darf && await widget.verbindung.koppeln(passwort);
    if (!mounted) return;
    setState(() {
      _laeuft = false;
      if (da) _feld.clear();
    });
  }

  Future<void> _abmelden() async {
    final ja = await nachfragen(
      context,
      tr('Zweites Gerät abmelden?'),
      tr('Dort werden dein Konto und alle Chats gelöscht. Hier bleibt alles.'),
      tr('Abmelden'),
    );
    if (!ja || !mounted || widget.verbindung.geraetAbmelden()) return;
    setState(() => _fehler = tr('Gerade keine Verbindung zum Server.'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Zweites Gerät'))),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ListenableBuilder(
                listenable: widget.verbindung,
                builder: (_, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...widget.verbindung.anderesDa ? _da() : _nochKeins(),
                    if (_fehler case final fehler?) ...[
                      const SizedBox(height: 12),
                      Text(fehler, style: const TextStyle(color: Farben.warnung)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _da() => [
        if (widget.verbindung.zuZweit) ...[
          const Icon(Icons.check_circle, color: Farben.minze, size: 40),
          const SizedBox(height: 12),
          Text(
            tr(
              'Dein zweites Gerät ist gekoppelt. Neue Nachrichten kommen auf '
              'beiden an.',
            ),
            textAlign: TextAlign.center,
          ),
        ] else
          Text(
            tr(
              'Achtung: An deinem Konto hängt ein zweites Gerät, das du hier '
              'nicht gekoppelt hast. Melde es ab.',
            ),
            style: TextStyle(color: Farben.warnung),
          ),
        const SizedBox(height: 24),
        Text(
          tr(
            'Hast du es verloren, melde es sofort ab. Wurde es geknackt, hilft '
            'nur ein neues Konto: Dein geheimer Schlüssel liegt auf beiden '
            'Geräten.',
          ),
          style: TextStyle(color: Farben.leise),
        ),
        const SizedBox(height: 24),
        OutlinedButton(
          onPressed: _abmelden,
          child: Text(tr('Zweites Gerät abmelden')),
        ),
      ];

  List<Widget> _nochKeins() => [
        Text(
          tr(
            '1. Öffne die App auf deinem anderen Gerät, und tippe dort auf „Mit '
            'meinem Handy koppeln“. Gib das hier ein:',
          ),
        ),
        const SizedBox(height: 12),
        SelectableText(
          '${widget.konto.adresse.host}:${widget.konto.adresse.port}\n'
          '${widget.konto.serverCode}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
        const SizedBox(height: 24),
        Text(Platform.isAndroid
            ? tr('2. Scanne den Code, der dort erscheint, oder tippe ihn ab.')
            : tr('2. Tippe den Code ab, der dort erscheint.')),
        if (Platform.isAndroid) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _laeuft ? null : _scannen,
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(tr('Code scannen')),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _feld,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          maxLines: 2,
          decoration: InputDecoration(
            labelText: tr('Code vom anderen Gerät'),
            helperText: tr('Kleinbuchstaben und fehlende Striche sind egal.'),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _laeuft ? null : _koppeln,
          child: Text(_laeuft ? tr('Einen Moment …') : tr('Koppeln')),
        ),
        const SizedBox(height: 24),
        Text(
          tr(
            'Das andere Gerät bekommt auch die Chats der letzten 24 Stunden. '
            'Deine Freunde brauchen dafür die neueste Version der App, sonst '
            'kommen ihre Nachrichten nur hier an.',
          ),
          style: TextStyle(color: Farben.leise),
        ),
      ];
}
