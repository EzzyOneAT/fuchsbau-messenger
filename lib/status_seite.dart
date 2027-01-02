import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'sprache.dart';
import 'status.dart';
import 'verbindung.dart';

/// Hier stellt man ein, was die Kontakte neben dem Namen sehen.
class StatusSeite extends StatefulWidget {
  final Verbindung verbindung;
  const StatusSeite({super.key, required this.verbindung});

  @override
  State<StatusSeite> createState() => _StatusSeiteState();
}

class _StatusSeiteState extends State<StatusSeite> {
  late final _alt = widget.verbindung.meinStatus;
  late final _text = TextEditingController(text: _alt.text);
  late Lage _lage = _alt.lage;

  static Map<Lage, String> get _erklaerung => {
    Lage.da: tr('Du bist ansprechbar.'),
    Lage.abwesend: tr('Du bist gerade nicht am Gerät.'),
    Lage.nichtStoeren: tr(
      'Bei dir meldet die App dann keine neuen Nachrichten. '
      'Ankommen tun sie trotzdem.',
    ),
  };

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _speichern() async {
    await widget.verbindung.statusSetzen(Status(_lage, _text.text));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Status'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            RadioGroup<Lage>(
              groupValue: _lage,
              onChanged: (neu) => setState(() => _lage = neu!),
              child: Column(
                children: [
                  for (final lage in Lage.values)
                    RadioListTile(
                      value: lage,
                      title: Text(lage.wort),
                      subtitle: Text(_erklaerung[lage]!),
                      secondary: Icon(Icons.circle, color: Farben.fuer(lage), size: 16),
                    ),
                ],
              ),
            ),
            // Jedes für sich, sonst liest ein Screenreader alles auf einmal vor.
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _text,
                maxLength: Status.maxText,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => _speichern(),
                decoration: InputDecoration(
                  labelText: tr('Eigener Text (muss nicht sein)'),
                  hintText: tr('Bin im Kino'),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                tr(
                  'Das sehen nur deine Kontakte. Es geht verschlüsselt an ihre '
                  'Geräte und bleibt, bis du es änderst. Der Text steht dort '
                  'auch, wenn du offline bist.',
                ),
                style: TextStyle(color: Farben.leise),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
              child: FilledButton(
                onPressed: _speichern,
                child: Text(tr('Speichern')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
