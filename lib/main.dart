import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'filmgeraet.dart';
import 'geraetesprache.dart';
import 'kontakte_seite.dart';
import 'koppelung.dart';
import 'krypto/krypto.dart';
import 'melder.dart';
import 'modelle.dart';
import 'neues_anzeige.dart';
import 'schrift.dart';
import 'sicherung.dart';
import 'speicher.dart';
import 'sperre.dart';
import 'sprache.dart';
import 'start_seite.dart';
import 'status.dart';
import 'verbindung.dart';

void main() {
  // Muss vor allen Plugins (z. B. dem sicheren Speicher) aufgerufen werden.
  final bindung = WidgetsFlutterBinding.ensureInitialized();
  spracheAnwenden(Sprache.automatisch);
  final sperre = Sperre();
  // Vor runApp: So erfährt die Sperre alles als Erste.
  bindung.addObserver(sperre);
  runApp(MessengerApp(sperre: sperre));
}

class MessengerApp extends StatelessWidget {
  final Sperre sperre;
  final _schrift = ValueNotifier(Schrift.normal);
  final _farben = ValueNotifier(Farben.schema);
  MessengerApp({super.key, required this.sperre});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _farben,
      builder: (_, _, _) => MaterialApp(
        title: 'Fuchsbau Messenger',
        debugShowCheckedModeBanner: false,
        theme: fuchsbauDesign(),
        builder: (_, app) => SchriftSchicht(
          schrift: _schrift,
          child: SperreSchicht(sperre: sperre, child: app!),
        ),
        home: Weiche(sperre: sperre, schrift: _schrift, farben: _farben),
      ),
    );
  }
}

/// Entscheidet beim Start: Gibt es schon ein Konto?
/// Ja → Kontaktliste. Nein → Startseite zum Anlegen.
class Weiche extends StatefulWidget {
  final Sperre sperre;
  final ValueNotifier<Schrift> schrift;
  final ValueNotifier<Farbschema> farben;
  const Weiche({
    super.key,
    required this.sperre,
    required this.schrift,
    required this.farben,
  });

  @override
  State<Weiche> createState() => _WeicheState();
}

class _WeicheState extends State<Weiche> with WidgetsBindingObserver {
  final _verbindung = Verbindung();
  final _melder = Melder();
  Konto? _konto;
  Krypto? _krypto;
  bool _laedt = true;
  bool _defekt = false;
  bool _abgemeldet = false; // von meinem anderen Gerät aus
  bool _vorne = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _verbindung
      ..kontoSpeichern = _kontoMerken
      ..abgemeldet = _wurdeAbgemeldet
      ..addListener(_melden)
      ..addListener(_aussehen);
    widget.sperre
      ..aktiv = (() => _verbindung.sperreAktiv)
      ..addListener(_sichtbarkeit);
    _laden();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _verbindung
      ..removeListener(_melden)
      ..removeListener(_aussehen);
    widget.sperre.removeListener(_sichtbarkeit);
    _verbindung.beenden();
    super.dispose();
  }

  // Android trennt Apps im Hintergrund oft vom Netz.
  // Beim Zurückkommen verbinden wir darum sofort neu.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _vorne = state == AppLifecycleState.resumed;
    _sichtbarkeit();
    if (state == AppLifecycleState.resumed && !_verbindung.angehalten) {
      _verbindung.neuVersuchen();
    }
  }

  /// Solange die App gesperrt ist, gilt nichts als gelesen.
  void _sichtbarkeit() {
    // Am PC steht das Video in einem eigenen Fenster, also nicht hinter der Sperre.
    if (widget.sperre.gesperrt) unawaited(Filmgeraet.schliessen());
    _verbindung.vordergrundSetzen(_vorne && !widget.sperre.gesperrt);
    _melden();
  }

  /// Bei jeder Änderung: Gibt es im Hintergrund etwas zu melden?
  void _melden() => _melder.pruefen(
        nachrichten: _verbindung.ungelesenGesamt,
        anfragen: _verbindung.anfragen.length,
        einladungen: _verbindung.einladungen.length,
        anrufe: _verbindung.anrufe.verpasste,
        update: _verbindung.updateUngesehen,
        vordergrund: _verbindung.imVordergrund,
        erlaubt: _verbindung.benachrichtigungen &&
            _verbindung.meinStatus.lage != Lage.nichtStoeren,
      );

  @override
  void didChangeLocales(List<Locale>? _) => _aussehen();

  void _aussehen() {
    spracheAnwenden(_verbindung.sprache);
    widget.schrift.value = _verbindung.schrift;
    if (farbenWechseln(_verbindung.design)) widget.farben.value = Farben.schema;
  }

  /// Android fragt beim ersten Mal, ob die App Meldungen zeigen darf.
  Future<void> _hintergrundStarten() async {
    if (!_verbindung.benachrichtigungen) return;
    if (!await Melder.hintergrund(true)) {
      await _verbindung.benachrichtigungenSetzen(false);
    }
  }

  Future<void> _laden() async {
    ({Konto konto, Krypto krypto})? gespeichert;
    var defekt = false;
    try {
      gespeichert = await Speicher.laden();
    } catch (fehler) {
      debugPrint('Speicher nicht lesbar: ${fehler.runtimeType}');
      defekt = true;
    }
    if (!mounted) return;
    if (gespeichert != null) {
      _verbindung.starten(gespeichert.konto, gespeichert.krypto);
      _aussehen();
      widget.sperre.sperren();
      unawaited(_hintergrundStarten());
    }
    setState(() {
      _konto = gespeichert?.konto;
      _krypto = gespeichert?.krypto;
      _defekt = defekt;
      _laedt = false;
    });
  }

  /// Schlüssel erzeugen, am Server anmelden, speichern, verbinden.
  Future<void> _anlegen(
    Uri adresse,
    String serverCode,
    String einladung,
    String name,
  ) async {
    final krypto = await Speicher.neueSchluessel();
    final konto = await Verbindung.registrieren(
        adresse, serverCode, einladung, name, krypto);
    await _anfangen(konto, krypto);
  }

  /// Ein neues Gerät: Konto und Schlüssel kommen aus der Sicherung.
  Future<void> _zurueckholen(Uint8List datei, String passwort) async {
    final sicherung = Sicherung.oeffnen(datei, passwort);
    // Klappt danach etwas nicht, geht dieselbe Datei noch einmal.
    final konto = await Verbindung.umziehen(sicherung);
    await _anfangen(konto, await Speicher.uebernehmen(sicherung.fuerNeuesGeraet));
  }

  /// Ab jetzt sind es zwei Geräte mit demselben Konto.
  Future<void> _koppeln(Koppelung koppelung) async => _anfangen(
        koppelung.konto,
        await Speicher.uebernehmen(koppelung.eintraege),
      );

  Future<void> _anfangen(Konto konto, Krypto krypto) async {
    await Speicher.kontoSpeichern(konto);
    final neues = await neuesLaden();
    if (!mounted) return;
    _verbindung.starten(konto, krypto);
    unawaited(_hintergrundStarten());
    // Für jemanden, der gerade anfängt, ist sowieso alles neu.
    await _verbindung.neuesGesehenSetzen(neues.first.version);
    if (!mounted) return;
    setState(() {
      _konto = konto;
      _krypto = krypto;
    });
  }

  Future<void> _kontoMerken(Konto konto) async {
    await Speicher.kontoSpeichern(konto);
    if (mounted) setState(() => _konto = konto);
  }

  Future<void> _kontoGeaendert(Konto konto) async {
    final krypto = _krypto;
    if (krypto == null) return;
    await _kontoMerken(konto);
    if (mounted) _verbindung.starten(konto, krypto);
  }

  Future<void> _wurdeAbgemeldet() async {
    // Auch offene Chats und Einstellungen schließen.
    if (mounted) Navigator.popUntil(context, (seite) => seite.isFirst);
    await _abmelden();
    if (mounted) setState(() => _abgemeldet = true);
  }

  Future<void> _abmelden() async {
    _verbindung.allesVergessen();
    _aussehen();
    unawaited(Melder.hintergrund(false));
    await Speicher.allesLoeschen();
    if (!mounted) return;
    setState(() {
      _konto = null;
      _krypto = null;
      _defekt = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_laedt) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_defekt) return _defektSeite();
    final konto = _konto;
    if (konto == null) {
      return StartSeite(
        onAnlegen: _anlegen,
        onZurueckholen: _zurueckholen,
        onKoppeln: _koppeln,
        abgemeldet: _abgemeldet,
      );
    }
    return KontakteSeite(
      konto: konto,
      verbindung: _verbindung,
      onKontoGeaendert: _kontoGeaendert,
      onAbmelden: _abmelden,
    );
  }

  /// Die Schlüssel sind nicht lesbar. Wir löschen nichts von selbst.
  Widget _defektSeite() {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr(
                  'Deine gespeicherten Schlüssel sind beschädigt oder wurden '
                  'verändert. Starte die App noch einmal. Hilft das nicht, '
                  'brauchst du ein neues Konto.',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _abmelden,
                child: Text(tr('Alles löschen und neu anfangen')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
