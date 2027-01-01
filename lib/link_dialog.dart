import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'link.dart';
import 'quellcode.dart';

enum _Wahl { oeffnen, kopieren }

/// Jemand hat im Chat auf einen Link getippt. Bevor die App ihn öffnet, zeigt
/// sie, wohin er wirklich führt.
Future<void> linkFragen(BuildContext context, Uri link) async {
  final wahl = await showDialog<_Wahl>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Du verlässt den Fuchsbau'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Dieser Link öffnet eine fremde Webseite:'),
          const SizedBox(height: 12),
          Text(
            link.host,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text('$link', style: const TextStyle(fontSize: 13, color: Farben.leise)),
          for (final warnung in linkWarnungen(link)) ...[
            const SizedBox(height: 12),
            Text('Achtung: $warnung', style: const TextStyle(color: Farben.warnung)),
          ],
          const SizedBox(height: 12),
          const Text(
            'Die Seite sieht deine IP-Adresse, und die App kann nicht prüfen, ob '
            'sie harmlos ist. Gib dort keine Passwörter ein, wenn du den Link '
            'nicht erwartet hast.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Abbrechen'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog, _Wahl.kopieren),
          child: const Text('Link kopieren'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, _Wahl.oeffnen),
          child: const Text('Öffnen'),
        ),
      ],
    ),
  );
  if (wahl == null) return;
  final offen = wahl == _Wahl.oeffnen && await Webseite.oeffnen(link);
  if (offen) return;
  await Clipboard.setData(ClipboardData(text: '$link'));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(wahl == _Wahl.kopieren
        ? 'Link kopiert.'
        : 'Kein Browser gefunden. Der Link ist kopiert.'),
  ));
}
