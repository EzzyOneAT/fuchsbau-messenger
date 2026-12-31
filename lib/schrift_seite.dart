import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'schrift.dart';
import 'verbindung.dart';

/// Schriftgröße mit Vorschau. Beim Loslassen gilt sie für die ganze App.
class SchriftSeite extends StatefulWidget {
  final Verbindung verbindung;
  const SchriftSeite({super.key, required this.verbindung});

  @override
  State<SchriftSeite> createState() => _SchriftSeiteState();
}

class _SchriftSeiteState extends State<SchriftSeite> {
  late Schrift _wahl = widget.verbindung.schrift;

  @override
  Widget build(BuildContext context) {
    final geraet = MediaQueryData.fromView(View.of(context)).textScaler;
    return Scaffold(
      appBar: AppBar(title: const Text('Schriftgröße')),
      // Der Regler bleibt unten stehen, sonst rutscht er beim Ziehen weg.
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: _wahl.anwenden(geraet)),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Blase('Kannst du das gut lesen?', eigene: false),
                      _Blase('Ja, so passt es!', eigene: true),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                children: [
                  Text(_wahl.text),
                  Slider(
                    value: _wahl.index.toDouble(),
                    max: Schrift.values.length - 1,
                    divisions: Schrift.values.length - 1,
                    semanticFormatterCallback: (wert) =>
                        Schrift.values[wert.round()].text,
                    onChanged: (wert) =>
                        setState(() => _wahl = Schrift.values[wert.round()]),
                    onChangeEnd: (_) => widget.verbindung.schriftSetzen(_wahl),
                  ),
                  const Text(
                    'Gilt nur auf diesem Gerät.',
                    style: TextStyle(color: Farben.leise),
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

class _Blase extends StatelessWidget {
  final String text;
  final bool eigene;
  const _Blase(this.text, {required this.eigene});

  @override
  Widget build(BuildContext context) => Align(
        alignment: eigene ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: eigene ? Farben.eigeneBlase : Farben.fremdeBlase,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(text, style: const TextStyle(color: Colors.white)),
        ),
      );
}
