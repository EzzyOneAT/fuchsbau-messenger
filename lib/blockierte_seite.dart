import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'farben.dart';
import 'kontakt_aktionen.dart';
import 'verbindung.dart';

/// Alle blockierten Kontakte. Hier kann man sie wieder freigeben.
class BlockierteSeite extends StatelessWidget {
  final Verbindung verbindung;
  const BlockierteSeite({super.key, required this.verbindung});

  void _freigeben(BuildContext context, String code) {
    if (verbindung.freigeben(code)) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Gerade keine Verbindung zum Server.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Blockierte Kontakte')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: verbindung,
          builder: (context, _) {
            final alle = verbindung.blockierte;
            if (alle.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(40),
                  child: Text(
                    'Du hast niemanden blockiert. Das geht im Chat oben rechts '
                    'oder wenn du lange auf einen Kontakt drückst.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Farben.leise),
                  ),
                ),
              );
            }
            return ListView(
              children: [
                for (final (:code, :name) in alle)
                  ListTile(
                    leading: Profilbild(name: name, bild: verbindung.profilbild(code)),
                    title: Text(name),
                    subtitle: Text(code),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (verbindung.istKontakt(code))
                          IconButton(
                            onPressed: () =>
                                kontaktLoeschen(context, verbindung, code, name),
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Kontakt löschen',
                          ),
                        IconButton.filled(
                          onPressed: () => _freigeben(context, code),
                          icon: const Icon(Icons.lock_open, color: Colors.black),
                          tooltip: 'Freigeben',
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
