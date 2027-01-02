import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'leitung.dart';
import 'modelle.dart';
import 'server_felder.dart';
import 'sprache.dart';

/// Zeigt den Server des Kontos. Hier kann man ihn auch ändern, zum Beispiel
/// nach einem Umzug.
class ServerSeite extends StatefulWidget {
  final Konto konto;
  final Future<void> Function(Konto konto) onKontoGeaendert;

  const ServerSeite({
    super.key,
    required this.konto,
    required this.onKontoGeaendert,
  });

  @override
  State<ServerSeite> createState() => _ServerSeiteState();
}

class _ServerSeiteState extends State<ServerSeite> {
  late final _adresse = TextEditingController(
    text: '${widget.konto.adresse.host}:${widget.konto.adresse.port}',
  );
  late final _code = TextEditingController(text: widget.konto.serverCode);
  bool _laedt = false;
  String? _fehler;

  @override
  void dispose() {
    _adresse.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _speichern() async {
    if (_laedt) return;
    final eingabe = ServerFelder.lesen(_adresse.text, _code.text);
    final adresse = eingabe.adresse;
    final code = eingabe.code;
    if (adresse == null || code == null) {
      setState(() => _fehler = eingabe.fehler);
      return;
    }
    setState(() {
      _laedt = true;
      _fehler = null;
    });
    try {
      final fingerabdruck = await Leitung.pruefen(adresse, code);
      await widget.onKontoGeaendert(
        widget.konto.mitServer(adresse, code, fingerabdruck),
      );
      if (mounted) Navigator.pop(context);
    } on VerbindungsFehler catch (fehler) {
      if (mounted) setState(() => _fehler = fehler.text);
    } catch (fehler) {
      debugPrint('Server speichern: ${fehler.runtimeType}');
      if (mounted) setState(() => _fehler = tr('Speichern fehlgeschlagen.'));
    }
    if (mounted) setState(() => _laedt = false);
  }

  @override
  Widget build(BuildContext context) {
    final fehler = _fehler;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Server'))),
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
                      'Am Server-Code erkennt die App den echten Server. Sie '
                      'sendet erst etwas, wenn der Code passt.',
                    ),
                    style: TextStyle(color: Farben.leise),
                  ),
                  const SizedBox(height: 20),
                  ServerFelder(
                    adresse: _adresse,
                    code: _code,
                    onFertig: _speichern,
                  ),
                  if (fehler != null) ...[
                    const SizedBox(height: 12),
                    Text(fehler, style: const TextStyle(color: Farben.warnung)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _laedt ? null : _speichern,
                    child: Text(_laedt ? tr('Prüfe …') : tr('Prüfen und speichern')),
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
