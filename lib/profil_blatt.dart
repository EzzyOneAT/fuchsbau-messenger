import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'farben.dart';
import 'gruppe.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// Klappt von unten auf: das Profilbild in groß, Name, Status und Code.
/// [gruppe] ist die Gruppe, in der man auf jemanden getippt hat.
Future<void> profilZeigen(
  BuildContext context,
  Verbindung verbindung,
  String code, {
  Gruppe? gruppe,
}) async {
  final anfragen = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ListenableBuilder(
      listenable: verbindung,
      builder: (blatt, _) => _Profil(verbindung, code, gruppe),
    ),
  );
  if (anfragen != true || !context.mounted) return;
  final ok = verbindung.anfrageSenden(code);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content:
        Text(ok ? tr('Anfrage gesendet') : tr('Gerade keine Verbindung zum Server.')),
  ));
}

class _Profil extends StatelessWidget {
  final Verbindung verbindung;
  final String code;
  final Gruppe? gruppe;
  const _Profil(this.verbindung, this.code, this.gruppe);

  @override
  Widget build(BuildContext context) {
    final name = verbindung.nameIn(gruppe, code);
    final kontakt = verbindung.kontakt(code);
    final status = verbindung.statusVon(code);
    final (text, farbe) = switch (kontakt) {
      _ when verbindung.binIch(code) => (tr('Das bist du'), Farben.leise),
      null => (tr('Nicht in deinen Kontakten'), Farben.leise),
      _ when !kontakt.geprueft => (
          tr('Schlüssel passt nicht zum Code!'),
          Farben.warnung,
        ),
      _ => (
          status.zeile(online: kontakt.online),
          kontakt.online ? Farben.fuer(status.lage) : Farben.leise,
        ),
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            children: [
              Profilbild(
                name: name,
                bild: verbindung.profilbild(code),
                groesse: 220,
              ),
              const SizedBox(height: 20),
              Text(
                name,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(color: farbe),
              ),
              const SizedBox(height: 16),
              Text(
                code,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Farben.leise),
              ),
              if (verbindung.istFremd(code)) ...[
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.person_add_outlined),
                  label: Text(tr('Kontaktanfrage senden')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
