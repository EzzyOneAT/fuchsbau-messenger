import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Zeigt die Sicherheitsnummer zum Vergleichen.
class SicherheitSeite extends StatelessWidget {
  final Verbindung verbindung;
  final String partner;
  final String name;

  const SicherheitSeite({
    super.key,
    required this.verbindung,
    required this.partner,
    required this.name,
  });

  /// 60 Ziffern in 12 Fünferblöcken, vier pro Zeile.
  static String formatiert(String nummer) {
    final bloecke = [
      for (var i = 0; i + 5 <= nummer.length; i += 5) nummer.substring(i, i + 5),
    ];
    return [
      for (var i = 0; i < bloecke.length; i += 4)
        bloecke.skip(i).take(4).join('  '),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Verschlüsselung'))),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: verbindung,
          builder: (context, _) {
            final nummer = verbindung.sicherheitsnummer(partner);
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Icon(Icons.lock, size: 48, color: Farben.minze),
                const SizedBox(height: 12),
                Text(
                  tr('Nur du und {1} könnt eure Nachrichten lesen.', [name]),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 18),
                ),
                const SizedBox(height: 24),
                Text(
                  nummer == null ? tr('Nicht verfügbar') : formatiert(nummer),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 20,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  tr(
                    'Vergleiche diese Nummer mit der auf dem Gerät von {1}, '
                    'am besten persönlich. Ist sie gleich, sitzt niemand '
                    'dazwischen.\n\nCode: {2}',
                    [name, partner],
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Farben.leise),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: Text(tr('Nummern sind gleich')),
                  value: verbindung.verglichen(partner),
                  onChanged: nummer == null
                      ? null
                      : (wert) => verbindung.verglichenSetzen(partner, wert),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
