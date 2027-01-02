import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'bild_saeubern.dart';
import 'bild_seite.dart';
import 'bildwahl.dart';
import 'dateien.dart';
import 'dateiwahl.dart';
import 'dokument.dart';
import 'farben.dart';
import 'film_seite.dart';
import 'filmgeraet.dart';
import 'frist.dart';
import 'gruppe.dart';
import 'gruppe_seite.dart';
import 'kontakt_aktionen.dart';
import 'link_dialog.dart';
import 'mp4.dart';
import 'nachricht.dart';
import 'profil_blatt.dart';
import 'sicherheit_seite.dart';
import 'smiley_auswahl.dart';
import 'smiley_text.dart';
import 'sprache.dart';
import 'status.dart';
import 'sticker_auswahl.dart';
import 'ton.dart';
import 'ton_anzeige.dart';
import 'tongeraet.dart';
import 'verbindung.dart';
import 'video.dart';

/// Der Chat mit einem Kontakt oder einer Gruppe.
class ChatSeite extends StatefulWidget {
  final Verbindung verbindung;
  final String partner; // Code des Kontakts oder Nummer der Gruppe

  const ChatSeite({super.key, required this.verbindung, required this.partner});

  @override
  State<ChatSeite> createState() => _ChatSeiteState();
}

class _ChatSeiteState extends State<ChatSeite> {
  final _textFeld = SmileyFeld();
  final _fokus = FocusNode();
  final _spieler = Spieler();
  bool _waehlt = false; // Auswahl oder Kamera sind offen.
  bool _nimmtAuf = false;
  bool _smileys = false; // Die Auswahl ist offen.
  final _markiert = <String>{}; // Nummern der Nachrichten
  String? _antwortAuf; // Auf diese Nachricht antworte ich gerade.

  @override
  void initState() {
    super.initState();
    widget.verbindung.chatGeoeffnet(widget.partner);
    widget.verbindung.addListener(_tonPruefen);
    _fokus.addListener(_tastaturKommt);
  }

  @override
  void dispose() {
    widget.verbindung.removeListener(_tonPruefen);
    _spieler.dispose();
    widget.verbindung.chatGeschlossen();
    _textFeld.dispose();
    _fokus.dispose();
    super.dispose();
  }

  Gruppe? get _gruppe => widget.verbindung.gruppe(widget.partner);

  String get _name =>
      _gruppe?.name ??
      widget.verbindung.kontakt(widget.partner)?.name ??
      tr('Nicht mehr da');

  /// Ohne geprüften Schlüssel wird gar nichts gesendet.
  bool get _erlaubt =>
      _gruppe != null ||
      (widget.verbindung.kontakt(widget.partner)?.geprueft ?? false);

  // Tastatur und Auswahl zugleich hätten am Handy keinen Platz.
  static bool get _mitTastatur =>
      defaultTargetPlatform == TargetPlatform.android;

  void _tastaturKommt() {
    if (_mitTastatur && _fokus.hasFocus && _smileys) {
      setState(() => _smileys = false);
    }
  }

  void _smileysUmschalten() {
    setState(() => _smileys = !_smileys);
    if (_mitTastatur && _smileys) {
      _fokus.unfocus();
    } else {
      _fokus.requestFocus();
    }
  }

  Future<void> _senden() async {
    final text = _textFeld.nachricht;
    if (text.isEmpty) return;
    _textFeld.clear();
    final ok = await _verschicken(
      (auf) => widget.verbindung
          .nachrichtSenden(widget.partner, text, antwortAuf: auf),
    );
    // Hat nicht geklappt: Text zurückgeben, damit nichts verloren geht.
    if (!ok && mounted && _textFeld.text.isEmpty) _textFeld.nachricht = text;
  }

  /// Sendet etwas, wenn gewünscht als Antwort. false, wenn es nicht geht.
  Future<bool> _verschicken(
    Future<String?> Function(String? antwortAuf) senden,
  ) async {
    final auf = _antwortAuf;
    setState(() => _antwortAuf = null);
    final fehler = await senden(auf);
    if (fehler == null) return true;
    if (mounted) setState(() => _antwortAuf ??= auf);
    _meldung(fehler);
    return false;
  }

  void _antworten(Nachricht n) {
    setState(() {
      _markiert.clear();
      _antwortAuf = n.id;
    });
    _fokus.requestFocus();
  }

  void _meldung(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars() // Sonst wartet die neue, bis die alte weg ist.
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _bildSenden(Future<SauberesBild?> Function() quelle) async {
    if (_waehlt) return;
    setState(() => _waehlt = true);
    SauberesBild? bild;
    try {
      bild = await quelle();
    } on BildFehler catch (fehler) {
      _meldung(fehler.text);
    } finally {
      if (mounted) setState(() => _waehlt = false);
    }
    if (bild == null || !mounted) return;
    final text = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => VorschauSeite(
          bild: bild!,
          empfaenger: _name,
        ),
      ),
    );
    if (text == null || !mounted) return;
    await _verschicken(
      (auf) => widget.verbindung
          .bildSenden(widget.partner, text, bild!, antwortAuf: auf),
    );
  }

  Future<void> _videoSenden({bool aufnehmen = false}) async {
    if (_waehlt) return;
    setState(() => _waehlt = true);
    try {
      // Sonst wäre eine laufende Sprachnachricht auf der Aufnahme zu hören.
      if (aufnehmen) await _spieler.beenden();
      final video =
          await (aufnehmen ? Filmgeraet.aufnehmen() : Filmgeraet.waehlen());
      if (video == null) return;
      final film = await Film.lesen(video.quelle);
      if (!mounted) return;
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => FilmSeite(
            film: film,
            verkleinerbar: video.verkleinerbar,
            aufnahme: aufnehmen,
            empfaenger: _name,
            senden: (fertig, text, fortschritt) async {
              String? fehler;
              await _verschicken(
                (auf) async => fehler = await widget.verbindung.videoSenden(
                  widget.partner,
                  text,
                  fertig,
                  antwortAuf: auf,
                  fortschritt: fortschritt,
                ),
              );
              return fehler;
            },
          ),
        ),
      );
    } on FilmFehler catch (fehler) {
      _meldung(fehler.text);
    } finally {
      await Filmgeraet.freigeben();
      if (mounted) setState(() => _waehlt = false);
    }
  }

  Future<void> _dokumentSenden() async {
    if (_waehlt) return;
    setState(() => _waehlt = true);
    SauberesDokument? dokument;
    try {
      final datei = await Dateiwahl.oeffnen(Dateisorte.dokument);
      if (datei != null) {
        dokument = await SauberesDokument.pruefen(datei.inhalt, datei.name);
      }
    } on DateiwahlFehler catch (fehler) {
      _meldung(fehler.text);
    } on DokumentFehler catch (fehler) {
      _meldung(fehler.text);
    } finally {
      if (mounted) setState(() => _waehlt = false);
    }
    if (dokument == null || !mounted) return;
    final ja = await nachfragen(
      context,
      tr('Dokument an {1} senden?', [_name]),
      tr(
        '{1}\n{2}\n\n'
        'Geprüft: Keine Skripte, Makros oder versteckten Dateien gefunden.\n\n'
        'Angaben wie der Name des Autors bleiben im Dokument stehen.',
        [dokument.name, groesseText(dokument.bytes.length)],
      ),
      tr('Senden'),
    );
    if (!ja || !mounted) return;
    await _verschicken(
      (auf) => widget.verbindung
          .dokumentSenden(widget.partner, dokument!, antwortAuf: auf),
    );
  }

  /// Erst nach dem Speichern gilt ein Dokument als gelesen.
  Future<void> _dokumentSpeichern(Nachricht n, Dokument d) async {
    final ja = await nachfragen(
      context,
      tr('Dokument speichern?'),
      tr(
        '{1}\n\n'
        'Die gespeicherte Datei löscht sich NICHT mehr von selbst, und andere '
        'Programme können sie lesen.\n\n'
        'Öffne nur Dokumente, die du erwartest. Die Prüfung findet Skripte '
        'und Makros, aber sie ist kein Virenscanner.',
        [d.name],
      ),
      tr('Speichern'),
    );
    if (!ja) return;
    try {
      final dokument = await widget.verbindung.dokumentLesen(widget.partner, n);
      final da = await Dateiwahl.speichern(
        dokument.name,
        dokument.bytes,
        fremd: !n.eigene,
      );
      if (!da) return;
      if (!n.eigene) widget.verbindung.angezeigt(widget.partner, n.id);
      _meldung(tr('Gespeichert.'));
    } on DokumentFehler catch (fehler) {
      _meldung(fehler.text);
    } on DateiwahlFehler catch (fehler) {
      _meldung(fehler.text);
    } on DateiFehler {
      _meldung(tr('Das Dokument ist nicht mehr da.'));
    }
  }

  Future<void> _stickerSenden(String id) async {
    if (!_erlaubt) return;
    await _verschicken(
      (auf) => widget.verbindung
          .stickerSenden(widget.partner, id, antwortAuf: auf),
    );
  }

  /// Löscht sich eine Nachricht, während sie läuft, verstummt sie.
  void _tonPruefen() => _spieler.pruefen(
        (id) =>
            _nimmtAuf ||
            widget.verbindung.nachricht(widget.partner, id) != null,
      );

  void _tonFehler(Object fehler) => _meldung(
        fehler is TonFehler
            ? fehler.text
            : tr('Die Aufnahme kann nicht abgespielt werden.'),
      );

  Future<void> _aufnehmen() async {
    await _spieler.beenden(); // Sonst nimmt das Mikrofon das mit auf.
    if (mounted) setState(() => _nimmtAuf = true);
  }

  Future<void> _tonSenden(Uint8List ton) async {
    setState(() => _nimmtAuf = false);
    await _verschicken(
      (auf) =>
          widget.verbindung.tonSenden(widget.partner, ton, antwortAuf: auf),
    );
  }

  Future<Uint8List> _tonLaden(Nachricht n) async {
    final ton = await widget.verbindung.anhangLesen(widget.partner, n);
    // „Nach dem Lesen“ heißt hier: nach dem Anhören.
    if (!n.eigene) widget.verbindung.angezeigt(widget.partner, n.id);
    return ton;
  }

  void _markieren(Nachricht n) {
    _fokus.unfocus(); // Sonst springt danach die Tastatur wieder auf.
    setState(() {
      if (!_markiert.remove(n.id)) _markiert.add(n.id);
    });
  }

  Future<void> _fristAendern(List<Nachricht> markiert) async {
    final frist = await showModalBottomSheet<Frist>(
      context: context,
      isScrollControlled: true, // Sonst fehlt in kleinen Fenstern der Rest.
      useSafeArea: true,
      builder: (blatt) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                tr('Wann löschen?'),
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                tr(
                  'Die Zeit läuft ab jetzt, auf allen Geräten. Später als '
                  '24 Stunden nach dem Absenden geht nie.',
                ),
              ),
            ),
            for (final f in Frist.values)
              ListTile(
                enabled: markiert.any((n) => widget.verbindung.fristPasst(n, f)),
                title: Text(
                  f == Frist.stunden24
                      ? tr('24 Stunden nach dem Absenden')
                      : tr('Nach {1}', [f.text]),
                ),
                onTap: () => Navigator.pop(blatt, f),
              ),
          ],
        ),
      ),
    );
    if (frist == null || !mounted) return;
    setState(_markiert.clear);
    final fehler = await widget.verbindung.fristAendern(
      widget.partner,
      {for (final n in markiert) n.id},
      frist,
    );
    _meldung(fehler ?? tr('Löschfrist geändert.'));
  }

  void _bildOeffnen(Nachricht nachricht) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => BildSeite(
          verbindung: widget.verbindung,
          partner: widget.partner,
          nachricht: nachricht,
        ),
      ),
    );
  }

  Future<void> _videoAnsehen(Nachricht n) async {
    if (_waehlt || Filmgeraet.laeuft) return;
    await _spieler.beenden();
    setState(() => _waehlt = true);
    final fehler = await videoAnsehen(widget.verbindung, widget.partner, n);
    if (mounted) setState(() => _waehlt = false);
    if (fehler != null) _meldung(fehler);
  }

  Future<void> _videoAbspielen(Video video) async {
    await _spieler.beenden();
    final fehler = await video.abspielen();
    if (fehler != null) _meldung(fehler);
  }

  /// Danach ist der Chat weg, darum schließt sich auch die Seite.
  Future<void> _kontaktTun(
    Future<bool> Function(BuildContext, Verbindung, String, String) aktion,
  ) async {
    final ja = await aktion(context, widget.verbindung, widget.partner, _name);
    if (ja && mounted) Navigator.pop(context);
  }

  /// Am PC sendet die Eingabetaste. Umschalt + Eingabe macht eine neue Zeile.
  KeyEventResult _taste(FocusNode _, KeyEvent taste) {
    final senden = Platform.isWindows &&
        taste is KeyDownEvent &&
        taste.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed;
    if (!senden) return KeyEventResult.ignored;
    if (_erlaubt) _senden();
    return KeyEventResult.handled;
  }

  void _gruppeOeffnen() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            GruppeSeite(verbindung: widget.verbindung, id: widget.partner),
      ),
    );
  }

  void _profil(String code) =>
      profilZeigen(context, widget.verbindung, code, gruppe: _gruppe);

  void _sicherheitOeffnen(String name) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SicherheitSeite(
          verbindung: widget.verbindung,
          partner: widget.partner,
          name: name,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // false, wenn gerade eine andere Seite oder ein Menü darüber liegt.
    final obenauf = ModalRoute.isCurrentOf(context) ?? true;
    // Zeichnet alles neu, sobald die Verbindung notifyListeners() aufruft.
    return ListenableBuilder(
      listenable: widget.verbindung,
      builder: (context, _) {
        final gruppe = _gruppe;
        final kontakt = widget.verbindung.kontakt(widget.partner);
        final geprueft = kontakt?.geprueft ?? false;
        final online = (kontakt?.online ?? false) && geprueft;
        final status = widget.verbindung.statusVon(widget.partner);
        final farbe = online ? Farben.fuer(status.lage) : null;
        final name = _name;
        final nachrichten = widget.verbindung.chat(widget.partner);
        // Was sich inzwischen gelöscht hat, ist nicht mehr markiert.
        final markiert =
            nachrichten.where((n) => _markiert.contains(n.id)).toList();
        return PopScope(
          // „Zurück“ beendet zuerst das Markieren und schließt die Smileys, wie
          // sonst die Tastatur.
          canPop: markiert.isEmpty && !(_smileys && _mitTastatur),
          onPopInvokedWithResult: (weg, _) {
            if (weg) return;
            setState(
              () => markiert.isEmpty ? _smileys = false : _markiert.clear(),
            );
          },
          child: Scaffold(
            appBar: markiert.isNotEmpty ? _markiertLeiste(markiert) : AppBar(
              titleSpacing: 0,
              title: InkWell(
                onTap: gruppe != null
                    ? _gruppeOeffnen
                    : kontakt != null
                        ? () => _profil(widget.partner)
                        : null,
                child: Row(
                  children: [
                    Profilbild(
                      name: name,
                      bild: widget.verbindung.profilbild(widget.partner),
                      punkt: farbe,
                      gruppe: gruppe != null,
                      groesse: 38,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 17),
                          ),
                          Text(
                            gruppe != null
                                ? _gruppenText(gruppe)
                                : _statusText(kontakt != null, geprueft, online, status),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.normal,
                              color: farbe ?? Farben.leise,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (gruppe != null)
                  IconButton(
                    onPressed: _gruppeOeffnen,
                    icon: const Icon(Icons.info_outline),
                    tooltip: tr('Mitglieder'),
                  ),
                if (kontakt != null && geprueft)
                  IconButton(
                    onPressed: () => widget.verbindung.anrufen(widget.partner),
                    icon: const Icon(Icons.call),
                    tooltip: tr('Anrufen'),
                  ),
                if (kontakt != null && geprueft)
                  IconButton(
                    onPressed: () => _sicherheitOeffnen(kontakt.name),
                    icon: Icon(
                      widget.verbindung.verglichen(widget.partner)
                          ? Icons.verified_user
                          : Icons.lock,
                      color: Farben.minze,
                    ),
                    tooltip: tr('Verschlüsselung'),
                  ),
                if (kontakt != null)
                  PopupMenuButton<void>(
                    tooltip: tr('Mehr'),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        onTap: () => _kontaktTun(kontaktBlockieren),
                        child: Text(tr('Blockieren')),
                      ),
                      PopupMenuItem(
                        onTap: () => _kontaktTun(kontaktLoeschen),
                        child: Text(tr('Kontakt löschen')),
                      ),
                    ],
                  ),
              ],
            ),
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: _liste(nachrichten, obenauf, markiert.isNotEmpty),
                  ),
                  _fristWahl(),
                  if (_antwortAuf case final id?) _antwortLeiste(id),
                  if (_nimmtAuf)
                    AufnahmeLeiste(
                      spieler: _spieler,
                      onSenden: _tonSenden,
                      onVerwerfen: () => setState(() => _nimmtAuf = false),
                      onFehler: _tonFehler,
                    )
                  else ...[
                    _eingabe(_erlaubt),
                    if (_smileys)
                      TextFieldTapRegion(
                        child: SmileyAuswahl(
                          feld: _textFeld,
                          sticker: StickerGitter(
                            sammlung: widget.verbindung.sticker,
                            onSenden: _stickerSenden,
                            onFehler: _meldung,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  AppBar _markiertLeiste(List<Nachricht> markiert) => AppBar(
        leading: IconButton(
          onPressed: () => setState(_markiert.clear),
          icon: const Icon(Icons.close),
          tooltip: tr('Nichts markieren'),
        ),
        title: Text(tr('{1} markiert', [markiert.length])),
        actions: [
          if (markiert.length == 1 && _erlaubt)
            IconButton(
              onPressed: () => _antworten(markiert.single),
              icon: const Icon(Icons.reply),
              color: Farben.fuchs,
              tooltip: tr('Antworten'),
            ),
          // Die Frist bestimmt nur, wer sie geschrieben hat.
          if (markiert.every((n) => n.eigene))
            IconButton(
              onPressed: () => _fristAendern(markiert),
              icon: const Icon(Icons.timer_outlined),
              color: Farben.fuchs,
              tooltip: tr('Löschfrist der markierten ändern'),
            ),
        ],
      );

  /// Wer mitliest: nur die, die der Einladung zugestimmt haben.
  String _gruppenText(Gruppe gruppe) {
    if (!widget.verbindung.verbunden) return tr('Keine Verbindung zum Server');
    final dabei = [
      for (final m in gruppe.mitglieder)
        if (m.dabei == Dabei.ja) widget.verbindung.nameIn(gruppe, m.code),
    ];
    return dabei.length > 1 ? dabei.join(', ') : tr(
      'Noch ist niemand beigetreten',
    );
  }

  String _statusText(
    bool istKontakt,
    bool geprueft,
    bool online,
    Status status,
  ) {
    if (!widget.verbindung.verbunden) return tr('Keine Verbindung zum Server');
    if (!istKontakt) return tr('Ihr seid nicht mehr verbunden');
    if (!geprueft) return tr('ACHTUNG: Schlüssel passt nicht zum Code!');
    return online || status.text.isNotEmpty
        ? status.zeile(online: online)
        : tr('offline, bekommt Nachrichten später');
  }

  Widget _liste(List<Nachricht> nachrichten, bool obenauf, bool markieren) {
    if (nachrichten.isEmpty) return _leer();
    return ListView.builder(
      // reverse: Die Liste beginnt unten, die neueste Nachricht ist
      // dadurch immer sichtbar.
      reverse: true,
      // Nichts auf Vorrat zeichnen: Was gezeichnet wird, gilt als gelesen.
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      padding: const EdgeInsets.all(12),
      itemCount: nachrichten.length,
      itemBuilder: (context, index) {
        final nachricht = nachrichten[nachrichten.length - 1 - index];
        if (nachricht.istHinweis) return _hinweis(nachricht);
        return _Angezeigt(
          key: ValueKey(nachricht.id),
          // Ein Bild gilt erst als gesehen, wenn man es öffnet, und eine
          // Aufnahme mit „nach dem Lesen“ erst, wenn man sie abspielt.
          onAngezeigt: !obenauf ||
                  nachricht.eigene ||
                  nachricht.gesehen ||
                  !(nachricht.anhang?.da ?? true) ||
                  (nachricht.nachLesen && (nachricht.anhang?.verdeckt ?? false))
              ? null
              : () => widget.verbindung.angezeigt(widget.partner, nachricht.id),
          child: _markierbar(nachricht, markieren),
        );
      },
    );
  }

  /// Lange drücken (oder Rechtsklick) markiert eine Nachricht, nach rechts
  /// wischen antwortet darauf. Solange etwas markiert ist, öffnet Antippen
  /// keine Bilder und Videos.
  Widget _markierbar(Nachricht n, bool markieren) {
    final blase = AbsorbPointer(absorbing: markieren, child: _blase(n));
    final markiert = _markiert.contains(n.id);
    return Semantics(
      selected: markiert,
      child: Wischen(
        nachRechts: _erlaubt && !markieren ? () => _antworten(n) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: markieren ? () => _markieren(n) : null,
          onLongPress: () => _markieren(n),
          onSecondaryTap: () => _markieren(n),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(color: markiert ? Colors.white24 : null),
            child: blase,
          ),
        ),
      ),
    );
  }

  /// Worauf sich eine Antwort bezieht. Löscht sich die Nachricht, ist sie auch
  /// hier weg.
  Widget _zitat(String id) {
    final n = widget.verbindung.nachricht(widget.partner, id);
    final wer = switch (n) {
      null => null,
      Nachricht(eigene: true) => tr('Du'),
      Nachricht(:final von?) => widget.verbindung.nameIn(_gruppe, von),
      _ => _name,
    };
    // Sonst könnte man hier etwas lesen, ohne dass es als gelesen gilt.
    final geheim = n != null && !n.eigene && n.nachLesen && !n.gesehen;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: Colors.black26,
        border: Border(left: BorderSide(color: Farben.fuchs, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (wer != null)
            Text(
              wer,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Farben.fuchs,
              ),
            ),
          SmileyText(
            klein: true,
            n == null
                ? tr('Diese Nachricht hat sich schon gelöscht.')
                : geheim
                    ? tr('Noch nicht gelesen')
                    : n.text.isNotEmpty
                        ? n.text
                        : switch (n.anhang) {
                            Bild() => tr('Bild'),
                            Videodatei() => tr('Video'),
                            Aufnahme() => tr('Sprachnachricht'),
                            Sticker() => tr('Sticker'),
                            Dokument(:final name) => name,
                            null => '',
                          },
          ),
        ],
      ),
    );
  }

  Widget _antwortLeiste(String id) => Container(
        // Sonst hält Flutter sie für das Eingabefeld, und die Tastatur geht zu.
        key: const ValueKey('antwort'),
        color: Farben.leiste,
        padding: const EdgeInsets.only(left: 12),
        child: Row(
          children: [
            Icon(Icons.reply, color: Farben.fuchs, semanticLabel: tr(
              'Antwort auf',
            )),
            const SizedBox(width: 8),
            Expanded(child: _zitat(id)),
            IconButton(
              onPressed: () => setState(() => _antwortAuf = null),
              icon: const Icon(Icons.close),
              tooltip: tr('Nicht antworten'),
            ),
          ],
        ),
      );

  Widget _leer() {
    final wer =
        _gruppe == null ? tr('könnt nur ihr beide') : tr('können nur die Mitglieder');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(40),
        child: Column(
          children: [
            const Fuchs(breite: 88),
            const SizedBox(height: 24),
            Text(
              tr(
                'Hier steht gerade nichts. Was ihr schreibt, {1} '
                'lesen, und es löscht sich von selbst.',
                [wer],
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Farben.leise),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hinweis(Nachricht nachricht) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        nachricht.text,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 12, color: Colors.white60),
      ),
    );
  }

  Widget _blase(Nachricht nachricht) {
    final eigene = nachricht.eigene;
    final farbe = nachricht.anhang is Sticker
        ? Colors.transparent
        : eigene
            ? Farben.eigeneBlase
            : Farben.fremdeBlase;
    return Align(
      alignment: eigene ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: farbe,
          // Die spitze Ecke zeigt zu dem, der geschrieben hat.
          borderRadius: BorderRadius.circular(18).copyWith(
            bottomRight: eigene ? const Radius.circular(4) : null,
            bottomLeft: eigene ? null : const Radius.circular(4),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (nachricht.von case final von?)
              InkWell(
                onTap: () => _profil(von),
                child: Text(
                  widget.verbindung.nameIn(_gruppe, von),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Farben.fuchs,
                  ),
                ),
              ),
            if (nachricht.antwortAuf case final id?) _zitat(id),
            ...switch (nachricht.anhang) {
              final Bild bild => [
                  nachricht.eigene
                      ? _bild(nachricht, bild)
                      : _verdecktesBild(nachricht, bild),
                ],
              final Videodatei video => [_videodatei(nachricht, video)],
              final Aufnahme ton => [_ton(nachricht, ton)],
              final Sticker sticker => [_sticker(nachricht, sticker)],
              final Dokument dokument => [_dokument(nachricht, dokument)],
              null => const [],
            },
            if (nachricht.text.isNotEmpty)
              SmileyText(
                nachricht.text,
                onLink: (link) => linkFragen(context, link),
              ),
            for (final video in Video.finden(nachricht.text)) _video(video),
            _fusszeile(nachricht),
          ],
        ),
      ),
    );
  }

  /// Erst beim Antippen wird etwas geladen. Vorher erfährt der Dienst
  /// nichts.
  Widget _video(Video video) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => _videoAbspielen(video),
          leading: const Icon(Icons.play_circle, size: 36, color: Colors.white),
          title: Text(tr('Video ansehen')),
          subtitle: Text(
            tr('{1} erfährt dabei deine IP-Adresse.', [video.dienst]),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      ),
    );
  }

  /// Ein verschicktes Video. Von anderen kommt es erst nach dem Antippen, weil
  /// es viel Datenvolumen brauchen kann.
  Widget _videodatei(Nachricht nachricht, Videodatei video) {
    final fortschritt = widget.verbindung.fortschritt(nachricht.id);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: video.da
              ? () => _videoAnsehen(nachricht)
              : fortschritt == null
                  ? () => widget.verbindung.videoHolen(widget.partner, nachricht)
                  : null,
          leading: fortschritt == null
              ? Icon(
                  video.da ? Icons.play_circle : Icons.download_for_offline,
                  size: 36,
                  color: Colors.white,
                )
              : SizedBox.square(
                  dimension: 36,
                  child: CircularProgressIndicator(
                    value: fortschritt == 0 ? null : fortschritt,
                    color: Colors.white,
                    semanticsLabel: tr('Video wird übertragen'),
                  ),
                ),
          title: Text(
            video.da
                ? tr('Video ansehen')
                : fortschritt == null
                    ? tr('Video laden')
                    : tr('Video wird geladen'),
          ),
          subtitle: Text(
            tr(
              '{1} · {2}\n'
              'Löscht sich nach dem Ansehen.',
              [dauerText(video.dauer), groesseText(video.groesse)],
            ),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      ),
    );
  }

  Widget _sticker(Nachricht nachricht, Sticker sticker) => SizedBox.square(
        dimension: 160,
        child: sticker.da
            ? BildAnzeige(
                key: ValueKey('sticker-${nachricht.id}'),
                verbindung: widget.verbindung,
                partner: widget.partner,
                nachricht: nachricht,
                bildpunkte: Sticker.kante,
              )
            : Center(
                child: CircularProgressIndicator(
                  semanticsLabel: tr('Sticker wird geladen'),
                ),
              ),
      );

  Widget _ton(Nachricht nachricht, Aufnahme ton) {
    final fortschritt = widget.verbindung.fortschritt(nachricht.id);
    return Column(
      children: [
        TonLeiste(
          spieler: _spieler,
          id: nachricht.id,
          wellenform: ton.wellenform,
          dauer: Ton.dauer(ton.groesse),
          laden: ton.da ? () => _tonLaden(nachricht) : null,
          onFehler: _tonFehler,
        ),
        if (fortschritt != null || !ton.da)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: LinearProgressIndicator(
              value: fortschritt,
              color: Colors.white,
              backgroundColor: Colors.white24,
              semanticsLabel: tr('Sprachnachricht wird übertragen'),
            ),
          ),
      ],
    );
  }

  Widget _dokument(Nachricht nachricht, Dokument dokument) {
    final fortschritt = widget.verbindung.fortschritt(nachricht.id);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: dokument.da
              ? () => _dokumentSpeichern(nachricht, dokument)
              : null,
          leading: fortschritt == null && dokument.da
              ? Icon(
                  switch (dokument.format) {
                    Dokumentart.pdf => Icons.picture_as_pdf,
                    Dokumentart.docx => Icons.description,
                    Dokumentart.xlsx => Icons.table_chart,
                  },
                  size: 36,
                  color: Colors.white,
                )
              : SizedBox.square(
                  dimension: 36,
                  child: CircularProgressIndicator(
                    value: fortschritt == 0 ? null : fortschritt,
                    color: Colors.white,
                    semanticsLabel: tr('Dokument wird übertragen'),
                  ),
                ),
          title: Text(
            dokument.name,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              '${dokument.format.text}, ${groesseText(dokument.groesse)}.',
              dokument.da ? tr('Antippen zum Speichern.') : tr('Wird geladen.'),
            ].join(' '),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      ),
    );
  }

  /// Bilder von anderen sieht man nur einmal, und erst nach dem Antippen.
  Widget _verdecktesBild(Nachricht nachricht, Bild bild) {
    final fortschritt = widget.verbindung.fortschritt(nachricht.id);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: bild.da ? () => _bildOeffnen(nachricht) : null,
          leading: bild.da
              ? const Icon(Icons.image, size: 36, color: Colors.white)
              : SizedBox.square(
                  dimension: 36,
                  child: CircularProgressIndicator(
                    value: fortschritt == 0 ? null : fortschritt,
                    color: Colors.white,
                    semanticsLabel: tr('Bild wird übertragen'),
                  ),
                ),
          title: Text(bild.da ? tr('Bild ansehen') : tr('Bild wird geladen')),
          subtitle: Text(
            tr('Geht einmal, für {1} Sekunden.', [Frist.bildzeit.inSeconds]),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      ),
    );
  }

  Widget _bild(Nachricht nachricht, Bild bild) {
    final fortschritt = widget.verbindung.fortschritt(nachricht.id);
    // Sehr lange oder breite Bilder in der Blase etwas beschneiden.
    final form = (bild.breite / bild.hoehe).clamp(0.6, 2.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: AspectRatio(
          aspectRatio: form,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black26),
              if (bild.da)
                GestureDetector(
                  onTap: () => _bildOeffnen(nachricht),
                  child: BildAnzeige(
                    key: ValueKey('bild-${nachricht.id}'),
                    verbindung: widget.verbindung,
                    partner: widget.partner,
                    nachricht: nachricht,
                    bildpunkte: 1200,
                    form: BoxFit.cover,
                  ),
                ),
              if (fortschritt != null || !bild.da)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: CircularProgressIndicator(
                      value: fortschritt == 0 ? null : fortschritt,
                      color: Colors.white,
                      semanticsLabel: tr('Bild wird übertragen'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Uhrzeit, Restzeit und bei eigenen Nachrichten der Stand.
  Widget _fusszeile(Nachricht nachricht) {
    final wartetAufLesen = nachricht.nachLesen && !nachricht.gesehen;
    final rest = wartetAufLesen
        ? switch (nachricht.anhang) {
            null || Sticker() => tr('bis zum Lesen'),
            Bild() || Videodatei() => tr('bis zum Ansehen'),
            Aufnahme() => tr('bis zum Anhören'),
            Dokument() => tr('bis zum Speichern'),
          }
        : restText(widget.verbindung.rest(nachricht));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            '${nachricht.uhrzeit} · $rest',
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ),
        if (nachricht.eigene) ...[
          const SizedBox(width: 4),
          _standSymbol(nachricht.stand),
        ],
      ],
    );
  }

  Widget _standSymbol(Stand stand) {
    final (symbol, farbe, text) = switch (stand) {
      Stand.wartet => (Icons.schedule, Colors.white70, tr(
        'Wartet auf Verbindung',
      )),
      Stand.angenommen => (Icons.check, Colors.white70, tr('Beim Server')),
      Stand.zugestellt => (Icons.done_all, Colors.white, tr('Zugestellt')),
      Stand.abgelehnt => (Icons.error, Colors.yellowAccent, tr('Nicht gesendet')),
    };
    return Icon(symbol, size: 14, color: farbe, semanticLabel: text);
  }

  /// Zeigt die Löschfrist. Antippen öffnet die Auswahl.
  Widget _fristWahl() {
    final frist = widget.verbindung.fristFuer(widget.partner);
    return PopupMenuButton<Frist>(
      tooltip: tr('Löschfrist ändern'),
      onSelected: (neu) => widget.verbindung.fristSetzen(widget.partner, neu),
      itemBuilder: (_) => [
        for (final f in Frist.values)
          CheckedPopupMenuItem(
            value: f,
            checked: f == frist,
            child: Text(tr('Nach {1}', [f.text])),
          ),
      ],
      child: Container(
        color: Farben.leiste,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.timer_outlined, size: 16, color: Farben.fuchs),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                tr('Neue Nachrichten löschen sich nach {1}', [frist.text]),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 16, color: Colors.white70),
          ],
        ),
      ),
    );
  }

  Widget _eingabe(bool erlaubt) {
    return Container(
      color: Farben.leiste,
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          // Beim Schreiben machen sie dem Text Platz.
          ValueListenableBuilder(
            valueListenable: _textFeld,
            builder: (_, feld, _) => Row(
              children: [
                if (feld.text.isEmpty) ...[
                  PopupMenuButton<VoidCallback>(
                    enabled: erlaubt && !_waehlt,
                    icon: const Icon(Icons.attach_file),
                    iconColor: Farben.fuchs,
                    tooltip: tr('Bild, Video oder Dokument senden'),
                    onSelected: (tun) => tun(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: () => _bildSenden(Bildwahl.waehlen),
                        child: Text(tr('Bild')),
                      ),
                      PopupMenuItem(
                        value: _videoSenden,
                        child: Text(tr('Video')),
                      ),
                      PopupMenuItem(
                        value: _dokumentSenden,
                        child: Text(tr('Dokument (PDF, Word, Excel)')),
                      ),
                    ],
                  ),
                  if (Bildwahl.kamera)
                    PopupMenuButton<VoidCallback>(
                      enabled: erlaubt && !_waehlt,
                      icon: const Icon(Icons.photo_camera_outlined),
                      iconColor: Farben.fuchs,
                      tooltip: tr('Foto oder Video aufnehmen'),
                      onSelected: (tun) => tun(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: () => _bildSenden(Bildwahl.aufnehmen),
                          child: Text(tr('Foto aufnehmen')),
                        ),
                        PopupMenuItem(
                          value: () => _videoSenden(aufnehmen: true),
                          child: Text(tr('Video aufnehmen')),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
          Expanded(
            child: Focus(
              canRequestFocus: false,
              onKeyEvent: _taste,
              child: TextField(
                controller: _textFeld,
                focusNode: _fokus,
                minLines: 1,
                maxLines: 4,
                maxLength: SmileyFeld.maxZeichen,
                textCapitalization: TextCapitalization.sentences,
                // Die Tastatur soll sich nichts aus dem Chat merken.
                enableIMEPersonalizedLearning: false,
                decoration: InputDecoration(
                  hintText: tr('Nachricht'),
                  counterText: '', // Zeichenzähler ausblenden
                  isDense: true,
                  suffixIcon: IconButton(
                    onPressed: _smileysUmschalten,
                    icon: Icon(
                      _smileys && _mitTastatur
                          ? Icons.keyboard_outlined
                          : Icons.emoji_emotions_outlined,
                    ),
                    tooltip: tr('Smileys'),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Ohne Text wird aus „Senden“ das Mikrofon.
          ValueListenableBuilder(
            valueListenable: _textFeld,
            builder: (context, feld, _) => feld.text.trim().isEmpty
                ? IconButton.filled(
                    onPressed: erlaubt ? _aufnehmen : null,
                    icon: const Icon(Icons.mic),
                    tooltip: tr('Sprachnachricht aufnehmen'),
                  )
                : IconButton.filled(
                    onPressed: erlaubt ? _senden : null,
                    icon: const Icon(Icons.send),
                    tooltip: tr('Senden'),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Meldet einmal, dass sein Inhalt auf dem Bildschirm erschienen ist.
class _Angezeigt extends StatefulWidget {
  final VoidCallback? onAngezeigt;
  final Widget child;

  const _Angezeigt({super.key, required this.onAngezeigt, required this.child});

  @override
  State<_Angezeigt> createState() => _AngezeigtState();
}

class _AngezeigtState extends State<_Angezeigt> {
  @override
  void initState() {
    super.initState();
    _melden();
  }

  // Kam die Nachricht im Hintergrund an, wird nach dem Zurückkommen neu
  // gezeichnet. Dann versuchen wir es noch einmal.
  @override
  void didUpdateWidget(_Angezeigt alt) {
    super.didUpdateWidget(alt);
    _melden();
  }

  void _melden() {
    final melden = widget.onAngezeigt;
    if (melden == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) melden();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
