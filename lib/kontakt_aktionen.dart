import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Was man mit einem Kontakt tun kann, vom Chat und von der Hauptseite aus.
/// Beide fragen nach und geben true zurück, wenn es passiert ist.

Future<bool> kontaktLoeschen(
  BuildContext context,
  Verbindung verbindung,
  String code,
  String name,
) async {
  final ja = await nachfragen(
    context,
    tr('{1} löschen?', [name]),
    tr(
      'Ihr verschwindet beide aus der Liste des anderen, '
      'und der Chat wird gelöscht.',
    ),
    tr('Löschen'),
  );
  if (ja) verbindung.entfernen(code);
  return ja;
}

Future<bool> kontaktBlockieren(
  BuildContext context,
  Verbindung verbindung,
  String code,
  String name,
) async {
  final ja = await nachfragen(
    context,
    tr('{1} blockieren?', [name]),
    tr(
      '{1} kann dir nicht mehr schreiben und sieht dich nur noch als offline. '
      'Eine Meldung darüber gibt es nicht. In gemeinsamen Gruppen lest ihr '
      'euch weiterhin.\n\n'
      'Aufheben: Einstellungen → Blockierte Kontakte',
      [name],
    ),
    tr('Blockieren'),
  );
  if (ja) await verbindung.blockieren(code, name);
  return ja;
}

/// Erscheint nach langem Drücken auf einen Kontakt.
Future<void> kontaktMenue(
  BuildContext context,
  Verbindung verbindung,
  String code,
  String name, {
  bool istKontakt = true,
}) async {
  final aktion = await showModalBottomSheet<
      Future<bool> Function(BuildContext, Verbindung, String, String)>(
    context: context,
    builder: (blatt) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(code),
          ),
          ListTile(
            leading: const Icon(Icons.block),
            title: Text(tr('Blockieren')),
            onTap: () => Navigator.pop(blatt, kontaktBlockieren),
          ),
          if (istKontakt)
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(tr('Kontakt löschen')),
              onTap: () => Navigator.pop(blatt, kontaktLoeschen),
            ),
        ],
      ),
    ),
  );
  if (aktion != null && context.mounted) {
    await aktion(context, verbindung, code, name);
  }
}
