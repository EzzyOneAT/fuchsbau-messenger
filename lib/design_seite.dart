import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'farben.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Die Farben der App. Antippen genügt, es gilt sofort.
class DesignSeite extends StatelessWidget {
  final Verbindung verbindung;
  const DesignSeite({super.key, required this.verbindung});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Farben'))),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: verbindung,
            builder: (context, _) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final schema in Farbschema.values) _karte(schema),
                Text(
                  tr('Gilt nur auf diesem Gerät.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Farben.leise),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _karte(Farbschema schema) {
    final gewaehlt = schema == verbindung.design;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Semantics(
        selected: gewaehlt,
        button: true,
        child: Material(
          color: schema.hintergrund,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: gewaehlt ? schema.akzent : schema.rand,
              width: gewaehlt ? 2.5 : 1,
            ),
          ),
          child: InkWell(
            onTap: () => verbindung.designSetzen(schema),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ColoredBox(
                  color: schema.leiste,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            schema.text,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(
                          gewaehlt ? Icons.check_circle : Icons.circle_outlined,
                          color: schema.akzent,
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Musterblase(tr('Wie gefällt dir das?'), schema.fremdeBlase),
                      Musterblase(tr('Sehr!'), schema.eigeneBlase, rechts: true),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
