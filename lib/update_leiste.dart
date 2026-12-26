import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'farben.dart';
import 'neues_anzeige.dart';
import 'update.dart';
import 'updater.dart';

/// Zeigt oben auf der Hauptseite, dass es eine neue Version gibt.
class UpdateLeiste extends StatelessWidget {
  final Updater updater;
  const UpdateLeiste({super.key, required this.updater});

  Future<void> _fragen(BuildContext context, UpdateAngaben neu) async {
    final ja = await nachfragen(
      context,
      'Version ${neu.name}',
      '\nDein Konto und deine Chats bleiben erhalten.',
      'Installieren',
      oben: NeuesText(neu.neues),
    );
    if (ja) await updater.laden();
  }

  @override
  Widget build(BuildContext context) {
    final neu = updater.neu;
    final fortschritt = updater.fortschritt;
    final problem = updater.problem;
    if (neu == null) return const SizedBox.shrink();
    return Material(
      color: Farben.fremdeBlase,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.system_update, color: Farben.minze),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    fortschritt == null
                        ? 'Neue Version ${neu.name}'
                        : 'Wird geladen: ${(fortschritt * 100).floor()} %',
                  ),
                ),
                if (fortschritt == null)
                  TextButton(
                    onPressed: () => _fragen(context, neu),
                    child: const Text('Ansehen'),
                  ),
              ],
            ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(problem, style: const TextStyle(color: Farben.leise)),
              ),
            if (fortschritt != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(value: fortschritt),
              ),
          ],
        ),
      ),
    );
  }
}
