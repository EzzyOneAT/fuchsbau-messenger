import 'package:material_ui/material_ui.dart';

import 'farben.dart';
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
      appBar: AppBar(title: const Text('Verschlüsselung')),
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
                  'Nur du und $name könnt eure Nachrichten lesen.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 18),
                ),
                const SizedBox(height: 24),
                Text(
                  nummer == null ? 'Nicht verfügbar' : formatiert(nummer),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 20,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Vergleiche diese Nummer mit der auf dem Gerät von $name, '
                  'am besten persönlich. Ist sie gleich, sitzt niemand '
                  'dazwischen.\n\nCode: $partner',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Farben.leise),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('Nummern sind gleich'),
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
