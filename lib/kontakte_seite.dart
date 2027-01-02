import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'anruf_seite.dart';
import 'bausteine.dart';
import 'chat_seite.dart';
import 'einstellungen_seite.dart';
import 'farben.dart';
import 'gruppe.dart';
import 'gruppe_seite.dart';
import 'hinzufuegen_seite.dart';
import 'kontakt_aktionen.dart';
import 'leitung.dart';
import 'modelle.dart';
import 'neues.dart';
import 'neues_anzeige.dart';
import 'server_seite.dart';
import 'sprache.dart';
import 'update_leiste.dart';
import 'verbindung.dart';

/// Die Hauptseite: Anfragen, aktuelle Chats, die übrigen Gruppen und Kontakte
/// und der Knopf zum Hinzufügen.
class KontakteSeite extends StatefulWidget {
  final Konto konto;
  final Verbindung verbindung;
  final Future<void> Function(Konto konto) onKontoGeaendert;
  final Future<void> Function() onAbmelden;

  const KontakteSeite({
    super.key,
    required this.konto,
    required this.verbindung,
    required this.onKontoGeaendert,
    required this.onAbmelden,
  });

  @override
  State<KontakteSeite> createState() => _KontakteSeiteState();
}

class _KontakteSeiteState extends State<KontakteSeite> {
  late final StreamSubscription<String> _meldungen;
  Route<void>? _anrufSeite; // offen, solange es einen Anruf gibt

  @override
  void initState() {
    super.initState();
    widget.verbindung.anrufe.addListener(_anruf);
    _meldungen = widget.verbindung.meldungen.listen(_meldung);
    unawaited(_neues());
  }

  /// Nach einem Update einmal zeigen, was sich geändert hat.
  Future<void> _neues() async {
    final neu = neuSeit(await neuesLaden(), widget.verbindung.neuesGesehen);
    if (neu.isEmpty || !mounted) return;
    await neuesZeigen(context, neu);
    await widget.verbindung.neuesGesehenSetzen(neu.first.version);
  }

  @override
  void dispose() {
    _meldungen.cancel();
    widget.verbindung.anrufe.removeListener(_anruf);
    super.dispose();
  }

  void _anruf() {
    final offen = _anrufSeite;
    final anruf = widget.verbindung.anrufe.laufend;
    if ((anruf == null) == (offen == null)) return;
    if (anruf != null) {
      _anrufSeite = MaterialPageRoute(
        builder: (_) => AnrufSeite(verbindung: widget.verbindung, anruf: anruf),
      );
      Navigator.push(context, _anrufSeite!);
    } else {
      _anrufSeite = null;
      if (offen!.isActive) Navigator.removeRoute(context, offen);
    }
  }

  void _meldung(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _hinzufuegen() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => HinzufuegenSeite(
          verbindung: widget.verbindung,
          meinCode: widget.konto.code,
        ),
      ),
    );
  }

  void _neueGruppe() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => GruppeBearbeitenSeite(verbindung: widget.verbindung),
      ),
    );
  }

  /// Für alles rund um Gruppen: Ging es nicht, steht der Grund unten.
  Future<void> _gruppeTun(Future<String?> aufgabe) async {
    final fehler = await aufgabe;
    if (fehler != null) _meldung(fehler);
  }

  Future<void> _chatOeffnen(String partner) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            ChatSeite(verbindung: widget.verbindung, partner: partner),
      ),
    );
    // Zurück aus dem Chat: neu zeichnen, damit die Zahl der
    // ungelesenen Nachrichten verschwindet.
    if (mounted) setState(() {});
  }

  void _einstellungen() {
    Navigator.push(
      context,
      vonRechts(
        EinstellungenSeite(
          konto: widget.konto,
          verbindung: widget.verbindung,
          onKontoGeaendert: widget.onKontoGeaendert,
          onAbmelden: widget.onAbmelden,
        ),
      ),
    );
  }

  void _serverEintragen() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ServerSeite(
          konto: widget.konto,
          onKontoGeaendert: widget.onKontoGeaendert,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Fuchsbau'),
        actions: [
          IconButton(
            onPressed: _neueGruppe,
            icon: const Icon(Icons.group_add_outlined),
            tooltip: tr('Neue Gruppe'),
          ),
          IconButton(
            onPressed: _einstellungen,
            icon: const Icon(Icons.settings_outlined),
            tooltip: tr('Einstellungen'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _hinzufuegen,
        icon: const Icon(Icons.person_add),
        label: Text(tr('Kontakt')),
      ),
      body: Wischen(
        nachLinks: _einstellungen,
        child: SafeArea(
          child: ListenableBuilder(
            listenable: widget.verbindung,
            builder: (context, _) => _inhalt(widget.verbindung),
          ),
        ),
      ),
    );
  }

  Widget _inhalt(Verbindung v) {
    final einladungen = v.einladungen;
    final gruppen = v.gruppen;
    final leer = v.kontakte.isEmpty &&
        v.anfragen.isEmpty &&
        v.gesendet.isEmpty &&
        einladungen.isEmpty &&
        gruppen.isEmpty;
    final aktuell = v.aktuelleChats;
    final andereGruppen = gruppen.where((g) => !aktuell.contains(g.id)).toList();
    final andereKontakte =
        v.kontakte.where((k) => !aktuell.contains(k.code)).toList();
    return ListView(
      // Unten Platz lassen, damit der Knopf nichts verdeckt.
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        _statusLeiste(v),
        UpdateLeiste(updater: v.updater),
        if (v.anfragen.isNotEmpty || einladungen.isNotEmpty)
          _ueberschrift(tr('Neue Anfragen')),
        for (final anfrage in v.anfragen)
          _anfrageZeile(
            bild: Profilbild(name: anfrage.name),
            titel: anfrage.name,
            // Namen kann sich jeder aussuchen, der Code ist eindeutig.
            text: anfrage.code,
            onAblehnen: () => v.ablehnen(anfrage.code),
            onAnnehmen: () => v.annehmen(anfrage.code),
            onLange: () => kontaktMenue(context, v, anfrage.code, anfrage.name,
                istKontakt: false),
          ),
        for (final g in einladungen)
          _anfrageZeile(
            bild: Profilbild(name: g.name, gruppe: true),
            titel: tr('Gruppe „{1}“', [g.name]),
            text: tr(
              'Einladung von {1}. '
              '{2} Mitglieder. Sie sehen dann deinen Code.',
              [v.nameIn(g, g.chef), g.mitglieder.length],
            ),
            onAblehnen: () => _gruppeTun(v.gruppeVerlassen(g.id)),
            onAnnehmen: () => _gruppeTun(v.gruppeBeitreten(g.id)),
          ),
        if (aktuell.isNotEmpty) _ueberschrift(tr('Aktuell')),
        for (final code in aktuell)
          if (v.kontakt(code) case final kontakt?)
            _kontaktZeile(v, kontakt)
          else if (v.gruppe(code) case final g?)
            _gruppenZeile(v, g),
        if (andereGruppen.isNotEmpty) _ueberschrift(tr('Gruppen')),
        for (final g in andereGruppen) _gruppenZeile(v, g),
        if (andereKontakte.isNotEmpty) _ueberschrift(tr('Kontakte')),
        for (final kontakt in andereKontakte) _kontaktZeile(v, kontakt),
        if (v.gesendet.isNotEmpty) _ueberschrift(tr('Wartet auf Antwort')),
        for (final code in v.gesendet)
          ListTile(
            leading: const Icon(Icons.hourglass_empty),
            title: Text(code),
            trailing: IconButton(
              onPressed: () => v.ablehnen(code),
              icon: const Icon(Icons.close),
              tooltip: tr('Anfrage zurückziehen'),
            ),
          ),
        if (leer && v.verbunden)
          Padding(
            padding: EdgeInsets.fromLTRB(40, 80, 40, 40),
            child: Column(
              children: [
                Fuchs(),
                SizedBox(height: 28),
                Text(
                  tr('Noch ganz ruhig im Bau'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 8),
                Text(
                  tr(
                    'Tippe unten auf „Kontakt“, um deinen Code zu zeigen oder '
                    'den eines anderen einzugeben.',
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Farben.leise),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Zeigt nur dann etwas an, wenn die Verbindung fehlt.
  Widget _statusLeiste(Verbindung v) {
    if (v.verbunden) return const SizedBox.shrink();

    final String text;
    final Widget? knopf;
    if (v.serverCodeFehlt) {
      text = tr(
        'Neu: Die Verbindung zum Server ist jetzt verschlüsselt. '
        'Trage dafür einmal den Server-Code ein.',
      );
      knopf = TextButton(
        onPressed: _serverEintragen,
        child: Text(tr('Eintragen')),
      );
    } else if (v.fremderServer) {
      text = const FremderServer().text;
      knopf = null;
    } else if (v.kontoUnbekannt) {
      text = tr(
        'Der Server kennt dieses Gerät nicht. Bist du mit deinem Konto auf '
        'ein anderes umgezogen?',
      );
      knopf = TextButton(
        onPressed: widget.onAbmelden,
        child: Text(tr('Neues Konto')),
      );
    } else if (v.angehalten) {
      text = tr('Dein Konto ist woanders angemeldet.');
      knopf = TextButton(
        onPressed: v.neuVersuchen,
        child: Text(tr('Hier anmelden')),
      );
    } else {
      text = tr('Verbinde mit {1} …', [widget.konto.adresse.host]);
      knopf = null;
    }
    return Container(
      color: v.fremderServer ? const Color(0xFF5A1A1A) : Farben.fremdeBlase,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(child: Text(text)),
          ?knopf,
        ],
      ),
    );
  }

  Widget _ueberschrift(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        text,
        style: TextStyle(
          color: Farben.fuchs,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _anfrageZeile({
    required Widget bild,
    required String titel,
    required String text,
    required VoidCallback onAblehnen,
    required VoidCallback onAnnehmen,
    VoidCallback? onLange,
  }) {
    return ListTile(
      onLongPress: onLange,
      leading: bild,
      title: Text(titel),
      subtitle: Text(text),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: onAblehnen,
            icon: const Icon(Icons.close),
            tooltip: tr('Ablehnen'),
          ),
          IconButton.filled(
            onPressed: onAnnehmen,
            icon: const Icon(Icons.check, color: Colors.black),
            tooltip: tr('Annehmen'),
          ),
        ],
      ),
    );
  }

  TextStyle _titelStil(int ungelesen) => TextStyle(
        fontWeight: ungelesen > 0 ? FontWeight.w700 : FontWeight.w500,
      );

  Widget? _zahl(int ungelesen) => ungelesen == 0
      ? null
      : Badge(
          label: Text('$ungelesen'),
          backgroundColor: Farben.fuchs,
          textColor: Colors.black,
        );

  Widget _gruppenZeile(Verbindung v, Gruppe g) {
    final ungelesen = v.ungelesen(g.id);
    return ListTile(
      leading: Profilbild(name: g.name, gruppe: true),
      title: Text(g.name, style: _titelStil(ungelesen)),
      subtitle: Text(
        tr('{1} dabei', [g.mitglieder.where((m) => m.dabei == Dabei.ja).length]),
        style: const TextStyle(color: Farben.leise),
      ),
      trailing: _zahl(ungelesen),
      onTap: () => _chatOeffnen(g.id),
    );
  }

  Widget _kontaktZeile(Verbindung v, Kontakt kontakt) {
    final ungelesen = v.ungelesen(kontakt.code);
    final status = v.statusVon(kontakt.code);
    final farbe = kontakt.online && kontakt.geprueft ? Farben.fuer(status.lage) : null;
    return ListTile(
      leading: Profilbild(
        name: kontakt.name,
        bild: v.profilbild(kontakt.code),
        punkt: farbe,
      ),
      title: Text(kontakt.name, style: _titelStil(ungelesen)),
      subtitle: Text(
        !kontakt.geprueft
            ? tr('Schlüssel passt nicht zum Code!')
            : status.zeile(online: kontakt.online),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: kontakt.geprueft ? farbe ?? Farben.leise : Farben.warnung,
        ),
      ),
      trailing: _zahl(ungelesen),
      onTap: () => _chatOeffnen(kontakt.code),
      onLongPress: () => kontaktMenue(context, v, kontakt.code, kontakt.name),
    );
  }
}
