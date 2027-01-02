import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'koppelung.dart';
import 'leitung.dart';
import 'qr_bild.dart';
import 'server_felder.dart';
import 'sprache.dart';

/// Macht aus einem Gerät ohne Konto das zweite Gerät zu einem Konto.
class KoppelnSeite extends StatefulWidget {
  /// Speichert, was vom ersten Gerät kam.
  final Future<void> Function(Koppelung koppelung) onKoppeln;
  final String adresse; // schon eingetippt
  final String code;

  const KoppelnSeite({
    super.key,
    required this.onKoppeln,
    this.adresse = '',
    this.code = '',
  });

  /// Tauschen nur die Tests aus.
  @visibleForTesting
  static Future<Koppler> Function(Uri adresse, String serverCode) beginnen =
      Koppler.beginnen;

  @override
  State<KoppelnSeite> createState() => _KoppelnSeiteState();
}

class _KoppelnSeiteState extends State<KoppelnSeite> {
  late final _adresse = TextEditingController(text: widget.adresse);
  late final _code = TextEditingController(text: widget.code);
  Koppler? _koppler; // null = noch nicht am Server
  bool _laeuft = false;
  String? _fehler;

  @override
  void dispose() {
    _koppler?.abbrechen();
    _adresse.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _anfangen() async {
    if (_laeuft) return;
    final (:adresse, :code, :fehler) =
        ServerFelder.lesen(_adresse.text, _code.text);
    if (adresse == null || code == null) {
      setState(() => _fehler = fehler);
      return;
    }
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      final koppler = await KoppelnSeite.beginnen(adresse, code);
      if (!mounted) return koppler.abbrechen();
      setState(() => _koppler = koppler);
      final koppelung = await koppler.warten();
      if (!mounted) return; // abgebrochen
      await widget.onKoppeln(koppelung);
      if (mounted) Navigator.pop(context);
      return;
    } on VerbindungsFehler catch (fehler) {
      _fehler = fehler.text;
    } catch (fehler) {
      debugPrint('Koppeln: ${fehler.runtimeType}');
      _fehler = tr('Das hat nicht geklappt. Versuch es bitte noch einmal.');
    }
    if (!mounted) return;
    setState(() {
      _koppler = null;
      _laeuft = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final koppler = _koppler;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Mit meinem Handy koppeln'))),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children:
                    koppler == null ? _server() : _zeigen(koppler.passwort),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _server() => [
        Text(
          tr(
            'So benutzt du dein Konto auf zwei Geräten gleichzeitig. Öffne an '
            'deinem ersten Gerät: Einstellungen, „Zweites Gerät“. Dort stehen '
            'auch die Server-Adresse und der Server-Code.',
          ),
        ),
        const SizedBox(height: 20),
        ServerFelder(adresse: _adresse, code: _code, onFertig: _anfangen),
        if (_fehler case final fehler?) ...[
          const SizedBox(height: 12),
          Text(fehler, style: const TextStyle(color: Farben.warnung)),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _laeuft ? null : _anfangen,
          child: Text(_laeuft ? tr('Einen Moment …') : tr('Weiter')),
        ),
      ];

  List<Widget> _zeigen(String passwort) => [
        Text(
          tr(
            'Scanne diesen Code mit deinem ersten Gerät, oder tippe ihn dort ab.',
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Center(child: QrBild(text: Koppelung.qrText(passwort))),
        const SizedBox(height: 20),
        SelectableText(
          '${passwort.substring(0, 14)}\n${passwort.substring(15)}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, height: 1.5),
        ),
        const SizedBox(height: 12),
        Text(
          tr(
            'Zeig ihn niemandem, und schick ihn nicht weiter. Er gilt 5 Minuten.',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(color: Farben.leise),
        ),
        const SizedBox(height: 20),
        const Center(child: CircularProgressIndicator()),
      ];
}
