import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'blockierte_seite.dart';
import 'datenschutz_seite.dart';
import 'design_seite.dart';
import 'einladen_seite.dart';
import 'farben.dart';
import 'melder.dart';
import 'modelle.dart';
import 'neues_anzeige.dart';
import 'profil_seite.dart';
import 'quellcode.dart';
import 'schrift_seite.dart';
import 'server_seite.dart';
import 'sicherung_seite.dart';
import 'sperre.dart';
import 'sprache.dart';
import 'status_seite.dart';
import 'verbindung.dart';
import 'version.dart';
import 'zweites_geraet_seite.dart';

/// Konto, Server und Benachrichtigungen.
class EinstellungenSeite extends StatefulWidget {
  final Konto konto;
  final Verbindung verbindung;
  final Future<void> Function(Konto konto) onKontoGeaendert;
  final Future<void> Function() onAbmelden;

  const EinstellungenSeite({
    super.key,
    required this.konto,
    required this.verbindung,
    required this.onKontoGeaendert,
    required this.onAbmelden,
  });

  @override
  State<EinstellungenSeite> createState() => _EinstellungenSeiteState();
}

class _EinstellungenSeiteState extends State<EinstellungenSeite>
    with WidgetsBindingObserver {
  // null = gibt es auf diesem Gerät nicht (Windows)
  bool? _akkuFrei;
  bool? _dienstSichtbar;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _androidPruefen();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Nach dem Zurückkommen vom Android-Fenster den Stand neu lesen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _androidPruefen();
  }

  Future<void> _androidPruefen() async {
    final frei = await Melder.akkuFrei();
    final sichtbar = await Melder.dienstSichtbar();
    if (!mounted) return;
    setState(() {
      _akkuFrei = frei;
      _dienstSichtbar = sichtbar;
    });
  }

  void _meldung(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _benachrichtigung(bool an) async {
    final klappt = await Melder.hintergrund(an);
    if (an && !klappt) {
      _meldung(tr(
        'Bitte erlaube Benachrichtigungen in den Android-Einstellungen.',
      ));
      return;
    }
    await widget.verbindung.benachrichtigungenSetzen(an);
  }

  /// Auch zum Ausschalten muss man sich ausweisen. Sonst könnte es jeder tun,
  /// der das entsperrte Handy kurz in die Hand bekommt.
  Future<void> _sperre(bool an) async {
    switch (await Sperre.fragen()) {
      case Entsperrt.fehlt when an:
        _meldung(tr(
          'Richte zuerst eine Bildschirmsperre (PIN, Finger oder '
          'Gesicht) auf diesem Gerät ein.',
        ));
      case Entsperrt.ja || Entsperrt.fehlt:
        await widget.verbindung.sperreSetzen(an);
      case Entsperrt.nein:
        _meldung(tr('Das hat nicht geklappt. Nichts wurde geändert.'));
    }
  }

  Future<void> _sprache() async {
    final neu = await showDialog<Sprache>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(tr('Sprache')),
        children: [
          RadioGroup<Sprache>(
            groupValue: widget.verbindung.sprache,
            onChanged: (wert) => Navigator.pop(dialog, wert),
            child: Column(
              children: [
                for (final s in Sprache.values)
                  RadioListTile(value: s, title: Text(s.text)),
              ],
            ),
          ),
        ],
      ),
    );
    if (neu != null) await widget.verbindung.spracheSetzen(neu);
  }

  void _server() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ServerSeite(
          konto: widget.konto,
          onKontoGeaendert: widget.onKontoGeaendert,
        ),
      ),
    );
  }

  Future<void> _quellcode() async {
    if (await Quellcode.oeffnen()) return;
    await Clipboard.setData(const ClipboardData(text: Quellcode.adresse));
    if (mounted) _meldung(tr('Kein Browser gefunden. Die Adresse ist kopiert.'));
  }

  Future<void> _neues() async {
    final alle = await neuesLaden();
    if (mounted) await neuesZeigen(context, alle);
  }

  void _oeffnen(Widget seite) => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => seite),
      );

  Future<void> _loeschen() async {
    if (!widget.verbindung.verbunden) {
      _meldung(tr('Dafür muss die App mit dem Server verbunden sein.'));
      return;
    }
    final ja = await nachfragen(
      context,
      tr('Konto löschen?'),
      tr('Dein Code, deine Kontakte und alle Chats sind dann für immer weg.'),
      tr('Löschen'),
    );
    if (!ja || !mounted) return;
    if (!widget.verbindung.kontoLoeschen()) {
      _meldung(tr('Gerade keine Verbindung zum Server.'));
      return;
    }
    Navigator.pop(context);
    await widget.onAbmelden();
  }

  /// Nur dieses zweite Gerät. Das Konto bleibt am ersten, wie es ist.
  Future<void> _abmelden() async {
    final ja = await nachfragen(
      context,
      tr('Dieses Gerät abmelden?'),
      tr(
        'Dein Konto und die Chats werden hier gelöscht. Auf deinem ersten Gerät '
        'bleibt alles.',
      ),
      tr('Abmelden'),
    );
    if (!ja || !mounted) return;
    // Den Rest macht die App, sobald der Server es bestätigt.
    if (!widget.verbindung.geraetAbmelden()) {
      _meldung(tr('Dafür muss die App mit dem Server verbunden sein.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Einstellungen'))),
      body: Wischen(
        nachRechts: () => Navigator.pop(context),
        child: SafeArea(
          child: ListenableBuilder(
            listenable: widget.verbindung,
            builder: (context, _) => ListView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              children: [
                ListTile(
                  leading: Profilbild(
                    name: widget.verbindung.meinName,
                    bild: widget.verbindung.profilbild(widget.konto.code),
                  ),
                  title: Text(widget.verbindung.meinName),
                  subtitle: Text(widget.konto.code),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => _oeffnen(
                    ProfilSeite(konto: widget.konto, verbindung: widget.verbindung),
                  ),
                ),
                ListTile(
                  leading: Icon(
                    Icons.circle,
                    color: Farben.fuer(widget.verbindung.meinStatus.lage),
                  ),
                  title: Text(tr('Status')),
                  subtitle: Text(widget.verbindung.meinStatus.zeile(online: true)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _oeffnen(StatusSeite(verbindung: widget.verbindung)),
                ),
                if (widget.verbindung.darfEinladen)
                  ListTile(
                    leading: const Icon(Icons.person_add_alt),
                    title: Text(tr('Freund einladen')),
                    subtitle: Text(tr(
                      'Für jemanden, der noch kein Konto hat',
                    )),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _oeffnen(
                      EinladenSeite(
                        konto: widget.konto,
                        verbindung: widget.verbindung,
                      ),
                    ),
                  ),
                if (!widget.verbindung.istZweites) ...[
                  ListTile(
                    leading: const Icon(Icons.devices_outlined),
                    title: Text(tr('Zweites Gerät')),
                    subtitle: Text(widget.verbindung.anderesDa
                        ? tr('Gekoppelt')
                        : tr('Dasselbe Konto auch am PC oder Tablet')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _oeffnen(ZweitesGeraetSeite(
                      konto: widget.konto,
                      verbindung: widget.verbindung,
                    )),
                  ),
                  ListTile(
                    leading: const Icon(Icons.save_outlined),
                    title: Text(tr('Konto sichern')),
                    subtitle: Text(tr(
                      'Für ein neues Gerät oder den Notfall',
                    )),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        _oeffnen(SicherungSeite(verbindung: widget.verbindung)),
                  ),
                ],
                ListTile(
                  leading: const Icon(Icons.block),
                  title: Text(tr('Blockierte Kontakte')),
                  subtitle: Text(switch (widget.verbindung.blockierte.length) {
                    0 => tr('Niemand'),
                    final zahl => '$zahl',
                  }),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      _oeffnen(BlockierteSeite(verbindung: widget.verbindung)),
                ),
                const Divider(height: 24),
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_outlined),
                  title: Text(tr('Benachrichtigungen')),
                  subtitle: Text(
                    tr('Ohne Namen und Text. Google erfährt nichts davon.'),
                  ),
                  value: widget.verbindung.benachrichtigungen,
                  onChanged: _benachrichtigung,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint),
                  title: Text(tr('App-Sperre')),
                  subtitle: Text(
                    tr(
                      'Öffnen nur mit Gesicht, Fingerabdruck oder der PIN dieses '
                      'Geräts',
                    ),
                  ),
                  value: widget.verbindung.sperreAktiv,
                  onChanged: _sperre,
                ),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: Text(tr('Farben')),
                  subtitle: Text(widget.verbindung.design.text),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      _oeffnen(DesignSeite(verbindung: widget.verbindung)),
                ),
                ListTile(
                  leading: const Icon(Icons.format_size),
                  title: Text(tr('Schriftgröße')),
                  subtitle: Text(widget.verbindung.schrift.text),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      _oeffnen(SchriftSeite(verbindung: widget.verbindung)),
                ),
                ListTile(
                  leading: const Icon(Icons.translate),
                  title: Text(tr('Sprache')),
                  subtitle: Text(widget.verbindung.sprache.text),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _sprache,
                ),
                if (_akkuFrei == false && widget.verbindung.benachrichtigungen)
                  ListTile(
                    leading: Icon(Icons.battery_alert, color: Farben.fuchs),
                    title: Text(tr('Akkusparen bremst die App')),
                    subtitle: Text(
                      tr(
                        'Antippen und erlauben, sonst kommen Nachrichten im '
                        'Hintergrund verspätet an.',
                      ),
                    ),
                    onTap: Melder.akkuFragen,
                  ),
                if (_dienstSichtbar == true &&
                    widget.verbindung.benachrichtigungen)
                  ListTile(
                    leading: Icon(Icons.visibility_off_outlined),
                    title: Text(tr('„Fuchsbau wacht“ ausblenden')),
                    subtitle: Text(
                      tr(
                        'Antippen und dort den Schalter ausschalten. Nachrichten '
                        'kommen trotzdem weiter an.',
                      ),
                    ),
                    onTap: Melder.dienstAusblenden,
                  ),
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: Text(tr('Server')),
                  subtitle: Text(
                    '${widget.konto.adresse.host}:${widget.konto.adresse.port}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _server,
                ),
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: Text(tr('Datenschutz')),
                  subtitle: Text(tr('Was gespeichert wird und was nicht')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _oeffnen(const DatenschutzSeite()),
                ),
                ListTile(
                  leading: const Icon(Icons.code),
                  title: Text(tr('Quellcode')),
                  subtitle: Text(tr('Sieh nach, was die App wirklich tut')),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: _quellcode,
                ),
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: Text(tr('Lizenzen')),
                  subtitle: Text(tr(
                    'Wer an den benutzten Teilen mitgebaut hat',
                  )),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Fuchsbau Messenger',
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.system_update_outlined),
                  title: const Text('Version $versionsName'),
                  subtitle: Text(tr('Antippen: Was ist neu?')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _neues,
                ),
                const Divider(height: 24),
                ListTile(
                  leading: Icon(widget.verbindung.istZweites
                      ? Icons.logout
                      : Icons.delete_outline),
                  title: Text(widget.verbindung.istZweites
                      ? tr('Dieses Gerät abmelden')
                      : tr('Konto löschen')),
                  iconColor: Farben.warnung,
                  textColor: Farben.warnung,
                  onTap: widget.verbindung.istZweites ? _abmelden : _loeschen,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
