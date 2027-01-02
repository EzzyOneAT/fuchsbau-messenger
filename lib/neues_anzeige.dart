import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'neues.dart';
import 'sprache.dart';

Future<List<Neues>> neuesLaden() async =>
    neuesLesen(await rootBundle.loadString(
        aufEnglisch ? 'assets/neues_englisch.txt' : 'assets/neues.txt'));

/// Zeigt die Liste, bis der Nutzer sie schließt.
Future<void> neuesZeigen(BuildContext context, List<Neues> neues) =>
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(tr('Was ist neu?')),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final n in neues) ...[
              Text('Version ${n.version}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              NeuesText(n.text),
              if (n != neues.last) const SizedBox(height: 24),
            ],
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('Alles klar')),
          ),
        ],
      ),
    );

/// Überschriften wie „Neu“ oder „Behoben“ fett, Punkte darunter normal.
class NeuesText extends StatelessWidget {
  final String text;
  const NeuesText(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final zeile in text.split('\n'))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                zeile,
                style: zeile.startsWith('• ')
                    ? null
                    : const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
        ],
      );
}
