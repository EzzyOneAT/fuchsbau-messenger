import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'farben.dart';
import 'gruppe.dart';
import 'modelle.dart';
import 'profil_blatt.dart';
import 'verbindung.dart';

void _meldung(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Zeigt, wer in der Gruppe ist. Der Chef kann hier alles ändern.
class GruppeSeite extends StatelessWidget {
  final Verbindung verbindung;
  final String id;

  const GruppeSeite({super.key, required this.verbindung, required this.id});

  Future<void> _verlassen(BuildContext context, Gruppe g, bool chef) async {
    final ja = await nachfragen(
      context,
      chef ? '„${g.name}“ auflösen?' : '„${g.name}“ verlassen?',
      chef
          ? 'Die Gruppe verschwindet dann bei allen, samt Chat.'
          : 'Der Chat wird auf diesem Gerät gelöscht. Zurück kommst du nur '
              'mit einer neuen Einladung.',
      chef ? 'Auflösen' : 'Verlassen',
    );
    if (!ja) return;
    final fehler = await verbindung.gruppeVerlassen(g.id);
    if (!context.mounted) return;
    if (fehler != null) return _meldung(context, fehler);
    Navigator.popUntil(context, (route) => route.isFirst);
  }

  Future<void> _entfernen(BuildContext context, Mitglied m, String name) async {
    final ja = await nachfragen(
      context,
      '$name entfernen?',
      'Alles, was ihr ab jetzt in der Gruppe schreibt, bekommt $name nicht mehr.',
      'Entfernen',
    );
    if (!ja) return;
    final fehler = await verbindung.gruppeAendern(id, weg: {m.code});
    if (fehler != null && context.mounted) _meldung(context, fehler);
  }

  void _anfragen(BuildContext context, String code) {
    final ok = verbindung.anfrageSenden(code);
    _meldung(context, ok ? 'Anfrage gesendet' : 'Gerade keine Verbindung zum Server.');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: verbindung,
      builder: (context, _) {
        final g = verbindung.gruppe(id);
        if (g == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Diese Gruppe gibt es nicht mehr.')),
          );
        }
        final chef = verbindung.binIch(g.chef);
        return Scaffold(
          appBar: AppBar(
            title: Text(g.name),
            actions: [
              if (chef)
                IconButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          GruppeBearbeitenSeite(verbindung: verbindung, gruppe: g),
                    ),
                  ),
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Bearbeiten',
                ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              children: [
                for (final m in g.mitglieder) _zeile(context, g, m, chef),
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Jede Nachricht wird für jedes Mitglied einzeln '
                    'verschlüsselt. Ein „~“ vor dem Namen heißt: nicht in '
                    'deinen Kontakten. Den Namen hat dann der Chef der Gruppe '
                    'eingetragen.',
                    style: TextStyle(color: Farben.leise),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: OutlinedButton.icon(
                    onPressed: () => _verlassen(context, g, chef),
                    icon: const Icon(Icons.logout),
                    label: Text(chef ? 'Gruppe auflösen' : 'Gruppe verlassen'),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _zeile(BuildContext context, Gruppe g, Mitglied m, bool chef) {
    final name = verbindung.nameIn(g, m.code);
    final ich = verbindung.binIch(m.code);
    final stand = switch (m.dabei) {
      _ when m.code == g.chef => 'Chef der Gruppe',
      Dabei.ja => 'dabei',
      Dabei.eingeladen => 'eingeladen',
      Dabei.weg => 'nicht dabei',
    };
    return ListTile(
      onTap: () => profilZeigen(context, verbindung, m.code, gruppe: g),
      leading: Profilbild(name: name, bild: verbindung.profilbild(m.code)),
      title: Text(name),
      subtitle: Text('$stand\n${m.code}', style: const TextStyle(color: Farben.leise)),
      isThreeLine: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (verbindung.istFremd(m.code))
            IconButton(
              onPressed: () => _anfragen(context, m.code),
              icon: const Icon(Icons.person_add_outlined),
              tooltip: 'Kontaktanfrage senden',
            ),
          if (chef && !ich)
            IconButton(
              onPressed: () => _entfernen(context, m, name),
              icon: const Icon(Icons.close),
              tooltip: 'Entfernen',
            ),
        ],
      ),
    );
  }
}

/// Legt eine Gruppe an oder ändert (als Chef) Namen und Mitglieder.
class GruppeBearbeitenSeite extends StatefulWidget {
  final Verbindung verbindung;
  final Gruppe? gruppe; // null = neu anlegen

  const GruppeBearbeitenSeite({super.key, required this.verbindung, this.gruppe});

  @override
  State<GruppeBearbeitenSeite> createState() => _GruppeBearbeitenSeiteState();
}

class _GruppeBearbeitenSeiteState extends State<GruppeBearbeitenSeite> {
  late final _nameFeld = TextEditingController(text: widget.gruppe?.name);
  final _gewaehlt = <String>{}; // Codes
  bool _laeuft = false;

  @override
  void dispose() {
    _nameFeld.dispose();
    super.dispose();
  }

  /// Einladen kann man nur Kontakte, deren Schlüssel geprüft ist.
  List<Kontakt> get _auswahl => [
        for (final k in widget.verbindung.kontakte)
          if (k.geprueft && !(widget.gruppe?.hat(k.code) ?? false)) k,
      ];

  Future<void> _fertig() async {
    final name = _nameFeld.text.trim();
    final dazu = _auswahl.where((k) => _gewaehlt.contains(k.code)).toList();
    final gruppe = widget.gruppe;
    final fehlt = name.isEmpty
        ? 'Bitte gib der Gruppe einen Namen.'
        : gruppe == null && dazu.isEmpty
            ? 'Wähle mindestens einen Kontakt aus.'
            : (gruppe?.mitglieder.length ?? 1) + dazu.length > Gruppe.maxMitglieder
                ? 'Mehr als ${Gruppe.maxMitglieder} Mitglieder gehen nicht.'
                : null;
    if (fehlt != null) return _meldung(context, fehlt);
    setState(() => _laeuft = true);
    final fehler = gruppe == null
        ? await widget.verbindung.gruppeAnlegen(name, dazu)
        : await widget.verbindung.gruppeAendern(gruppe.id, name: name, dazu: dazu);
    if (!mounted) return;
    if (fehler == null) return Navigator.pop(context);
    setState(() => _laeuft = false);
    _meldung(context, fehler);
  }

  @override
  Widget build(BuildContext context) {
    final neu = widget.gruppe == null;
    return Scaffold(
      appBar: AppBar(title: Text(neu ? 'Neue Gruppe' : 'Gruppe bearbeiten')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.verbindung,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _nameFeld,
                  maxLength: Gruppe.maxName,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Name der Gruppe'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  _auswahl.isEmpty
                      ? 'Es gibt gerade keinen weiteren Kontakt zum Einladen.'
                      : 'Wen möchtest du einladen? Alle Mitglieder sehen '
                          'gegenseitig ihre Namen und Codes.',
                  style: const TextStyle(color: Farben.leise),
                ),
              ),
              for (final k in _auswahl)
                CheckboxListTile(
                  value: _gewaehlt.contains(k.code),
                  onChanged: (an) => setState(
                    () => an! ? _gewaehlt.add(k.code) : _gewaehlt.remove(k.code),
                  ),
                  secondary: Profilbild(
                    name: k.name,
                    bild: widget.verbindung.profilbild(k.code),
                  ),
                  title: Text(k.name),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  onPressed: _laeuft ? null : _fertig,
                  child: Text(neu ? 'Gruppe anlegen' : 'Speichern'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
