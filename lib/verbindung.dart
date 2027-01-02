import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'anruf.dart';
import 'anrufgeraet.dart';
import 'bild_saeubern.dart';
import 'code.dart';
import 'dateien.dart';
import 'dokument.dart';
import 'farben.dart';
import 'frist.dart';
import 'gruppe.dart';
import 'gruppenpflege.dart';
import 'krypto/krypto.dart';
import 'krypto/tresor.dart';
import 'koppelung.dart';
import 'leitung.dart';
import 'link.dart';
import 'modelle.dart';
import 'mp4.dart';
import 'nachricht.dart';
import 'postfach.dart';
import 'schrift.dart';
import 'sicherung.dart';
import 'sprache.dart';
import 'status.dart';
import 'stickersammlung.dart';
import 'uebertragung.dart';
import 'updater.dart';
import 'verteiler.dart';

/// Hält die Verbindung zum Server und merkt sich Kontakte und Chats.
///
/// „ChangeNotifier“ heißt: Mit notifyListeners() sagt diese Klasse der
/// Oberfläche „Es hat sich etwas geändert, zeichne dich neu“.
class Verbindung extends ChangeNotifier {
  /// [uhr] benutzen nur die Tests, um die Zeit vorzuspulen.
  Verbindung({this._uhr, this._anrufGeraet});
  final DateTime Function()? _uhr;
  final AnrufGeraet? _anrufGeraet;

  /// Diese Nummer schickt der Server, wenn dasselbe Konto
  /// woanders angemeldet wurde.
  static const _woandersAngemeldet = 4000;

  static const _benachrichtigungAus = 'einstellung/benachrichtigung_aus';
  static const _sperreAn = 'einstellung/sperre_an';
  static const _neuesGesehen = 'einstellung/neues_gesehen';
  static const _schrift = 'einstellung/schrift';
  static const _design = 'einstellung/design';
  static const _sprache = 'einstellung/sprache';
  static const _updateGesehen = 'einstellung/update_gesehen';

  Konto? _konto;
  Krypto? _krypto;
  Postfach? _postfach;
  Uebertragung? _uebertragung;
  Gruppenpflege? _pflege;
  WebSocket? _socket;

  // Zählt hoch, sobald neu gestartet oder gestoppt wird. Eine alte Schleife
  // erkennt daran, dass sie nicht mehr gebraucht wird.
  int _lauf = 0;
  Completer<void> _wecker = Completer<void>();

  bool verbunden = false;

  /// true, wenn dieses Konto neue Freunde auf den Server einladen darf.
  bool darfEinladen = false;

  /// true, wenn der Server das Konto nicht (mehr) kennt.
  bool kontoUnbekannt = false;

  /// true, wenn sich gerade ein FREMDER Server als unserer ausgibt.
  bool fremderServer = false;

  /// true bei alten Konten: Der Server-Code muss erst eingetragen werden.
  bool get serverCodeFehlt => _konto?.fingerabdruck.isEmpty ?? false;

  /// true, wenn die App nicht mehr von selbst neu verbindet.
  bool angehalten = false;

  /// Speichert das Konto, wenn der Server einen neuen Namen meldet.
  Future<void> Function(Konto konto)? kontoSpeichern;

  /// Dieses (zweite) Gerät gehört nicht mehr zum Konto: alles löschen.
  Future<void> Function()? abgemeldet;

  List<Kontakt> kontakte = []; // ohne blockierte
  Set<String> _alleKontakte = {}; // Codes, auch von blockierten
  List<Kontakt> anfragen = []; // von anderen an mich
  List<String> gesendet = []; // Codes, die ich angefragt habe

  // Von Kontakten und Mitgliedern meiner Gruppen, laut Server:
  Set<String> _zweite = {}; // Die haben ein zweites Gerät ...
  Set<String> _versteht = {}; // ... und deren App kennt zweite Geräte.

  /// Ist mein anderes Gerät angemeldet? Es muss dafür nicht online sein.
  bool anderesDa = false;

  String? _offenerChat;

  // false, solange die App im Hintergrund ist. Dann gilt nichts als gelesen.
  bool _imVordergrund = true;

  // Eben angezeigt, aber noch nicht als gesehen gespeichert: Code -> Nummern
  final Map<String, Set<String>> _gesehen = {};
  Timer? _gesehenTimer;

  // Räumt jede Sekunde Abgelaufenes weg.
  Timer? _putzTimer;
  bool _putzt = false;
  int _sekunden = 0;

  // Warten auf eine Antwort vom Server: Art des Pakets -> Antwort
  final _antworten = <String, Completer<Map<String, dynamic>?>>{};

  // Warten auf Schlüsselbündel vom Server: Code -> Antwort
  final Map<String, Completer<Map<String, dynamic>>> _buendel = {};

  // Sorgt dafür, dass Nachrichten der Reihe nach verschlüsselt werden.
  Future<void> _sendeKette = Future<void>.value();

  late final updater = Updater(_senden, notifyListeners, _meldungen.add);

  /// So lange warten wir auf eine Antwort vom Server.
  @visibleForTesting
  var geduld = const Duration(seconds: 8);

  // Kurze Meldungen vom Server, z. B. „Diesen Code gibt es nicht.“
  final _meldungen = StreamController<String>.broadcast();
  Stream<String> get meldungen => _meldungen.stream;

  // ---------------------------------------------------------------
  // Konto anlegen
  // ---------------------------------------------------------------

  /// Legt am Server ein neues Konto an und gibt es zurück.
  static Future<Konto> registrieren(
    Uri adresse,
    String serverCode,
    String einladung,
    String name,
    Krypto krypto,
  ) =>
      _kontoHolen(adresse, serverCode, krypto.code, name, {
        'typ': 'registrieren',
        'einladung': einladung,
        'name': name,
        'identitaet': base64Encode(krypto.identitaet),
        'reg_id': krypto.regId,
      });

  /// Zieht mit einer Sicherung auf dieses Gerät um. Das alte ist danach
  /// abgemeldet.
  static Future<Konto> umziehen(Sicherung s) => _kontoHolen(
        s.konto.adresse,
        s.konto.serverCode,
        s.konto.code,
        s.konto.name,
        {'typ': 'umziehen', 'code': s.konto.code, 'sicherung': s.umzug},
      );

  static Future<Konto> _kontoHolen(
    Uri adresse,
    String serverCode,
    String code,
    String name,
    Map<String, dynamic> bitte,
  ) async {
    // Zuerst: Ist das wirklich unser Server?
    final fingerabdruck = await Leitung.pruefen(adresse, serverCode);
    final geheim = base64UrlEncode(Tresor.zufall(32));

    final socket = await Leitung.oeffnen(adresse, fingerabdruck);
    try {
      socket.add(jsonEncode({...bitte, 'geheim': geheim}));
      final roh = await socket.first.timeout(const Duration(seconds: 8));
      final paket = jsonDecode(roh as String) as Map<String, dynamic>;
      if (paket['typ'] != 'konto') {
        throw VerbindungsFehler(paket['text'] as String);
      }
      if (paket['code'] != code) {
        throw const VerbindungsFehler('Der Server rechnet den Code falsch.');
      }
      return Konto(
        // Nach einem Umzug weiß der Server den neuesten.
        name: paket['name'] as String? ?? name,
        code: code,
        geheim: geheim,
        adresse: adresse,
        serverCode: serverCode,
        fingerabdruck: fingerabdruck,
      );
    } on VerbindungsFehler {
      rethrow;
    } catch (_) {
      throw const VerbindungsFehler('Der Server antwortet nicht richtig.');
    } finally {
      unawaited(socket.close());
    }
  }

  // ---------------------------------------------------------------
  // Verbinden und verbunden bleiben
  // ---------------------------------------------------------------

  void starten(Konto konto, Krypto krypto) {
    stoppen();
    _konto = konto;
    if (_krypto != krypto) {
      _krypto = krypto;
      final postfach = _postfach = Postfach(krypto, uhr: _uhr);
      _uebertragung = Uebertragung(postfach, _senden);
      _pflege = Gruppenpflege(
        postfach,
        senden: _senden,
        schicken: (an, gruppe, inhalt) => unawaited(_still(an,
            (postfach) => postfach.stillSchicken(gruppe, an, inhalt))),
        melden: _meldungen.add,
        warten: () => _sendeKette,
      );
      postfach.abgleich.faellig = _standSchicken;
      postfach.anruf = anrufe.empfangen;
    }
    _putzTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _putzen());
    kontoUnbekannt = false;
    fremderServer = false;
    // Ohne Server-Code wird gar nicht erst verbunden.
    angehalten = serverCodeFehlt;
    unawaited(_schleife(_lauf));
  }

  void stoppen() {
    _lauf++;
    final socket = _socket;
    _socket = null;
    _getrennt();
    _aufwecken();
    unawaited(socket?.close());
    notifyListeners();
  }

  void _getrennt() {
    verbunden = false;
    _uebertragung?.zuruecksetzen();
    _pflege?.zuruecksetzen();
    _postfach?.blockliste.zuruecksetzen();
    updater.zuruecksetzen();
    for (final wartet in _antworten.values) {
      wartet.complete(null);
    }
    _antworten.clear();
    _buendelAbbrechen();
  }

  /// Für immer aufhören (App zu oder Konto gelöscht).
  void beenden() {
    _putzTimer?.cancel();
    _putzTimer = null;
    _gesehenTimer?.cancel();
    _gesehenTimer = null;
    anrufe.abbrechen();
    stoppen();
  }

  /// Nach „Konto löschen“: alles vergessen.
  void allesVergessen() {
    _konto = null;
    _krypto = null;
    _postfach = null;
    _uebertragung = null;
    _pflege = null;
    kontakte = [];
    _alleKontakte = {};
    anfragen = [];
    gesendet = [];
    _zweite = {};
    _versteht = {};
    anderesDa = false;
    darfEinladen = false;
    _gesehen.clear();
    beenden();
  }

  /// Sofort neu versuchen, statt auf die nächste Runde zu warten.
  void neuVersuchen() {
    final konto = _konto;
    final krypto = _krypto;
    if (konto == null || krypto == null || verbunden || serverCodeFehlt) return;
    if (angehalten) {
      starten(konto, krypto);
    } else {
      _aufwecken();
    }
  }

  void _aufwecken() {
    if (!_wecker.isCompleted) _wecker.complete();
  }

  /// Verbindet immer wieder neu, bis stoppen() aufgerufen wird.
  Future<void> _schleife(int lauf) async {
    while (lauf == _lauf && !angehalten) {
      await _eineVerbindung(lauf);
      if (lauf != _lauf || angehalten) return;
      // 4 Sekunden warten oder bis uns jemand aufweckt.
      _wecker = Completer<void>();
      await Future.any([
        Future<void>.delayed(const Duration(seconds: 4)),
        _wecker.future,
      ]);
    }
  }

  /// Verbindet einmal und wartet, bis die Verbindung endet.
  Future<void> _eineVerbindung(int lauf) async {
    final konto = _konto;
    final krypto = _krypto;
    if (konto == null || krypto == null) return;

    final WebSocket socket;
    try {
      socket = await Leitung.oeffnen(konto.adresse, konto.fingerabdruck);
    } on VerbindungsFehler catch (fehler) {
      if (lauf != _lauf) return;
      fremderServer = fehler is FremderServer;
      notifyListeners();
      return; // Die Schleife versucht es gleich noch einmal.
    }
    if (lauf != _lauf) {
      unawaited(socket.close());
      return;
    }

    fremderServer = false;
    _socket = socket;
    _senden({
      'typ': 'anmelden',
      'code': krypto.geraet,
      'geheim': konto.geheim,
      'zweite': true, // Diese App kennt zweite Geräte.
    });
    try {
      // Läuft so lange, bis die Verbindung geschlossen wird.
      await for (final roh in socket) {
        if (lauf != _lauf) return;
        // Der Reihe nach: Erst ist diese Nachricht fertig, dann die nächste.
        await _empfangen(roh);
      }
    } on Exception catch (fehler) {
      debugPrint('Verbindung abgebrochen: ${fehler.runtimeType}');
    }
    if (lauf != _lauf) return;

    if (socket.closeCode == _woandersAngemeldet) angehalten = true;
    _socket = null;
    _getrennt();
    kontakte = [
      for (final k in kontakte)
        Kontakt(code: k.code, name: k.name, geprueft: k.geprueft),
    ];
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Pakete vom Server
  // ---------------------------------------------------------------

  Future<void> _empfangen(dynamic roh) async {
    final krypto = _krypto;
    final postfach = _postfach;
    final uebertragung = _uebertragung;
    final pflege = _pflege;
    if (krypto == null ||
        postfach == null ||
        uebertragung == null ||
        pflege == null) {
      return;
    }
    try {
      final paket = jsonDecode(roh as String) as Map<String, dynamic>;
      switch (paket['typ']) {
        case 'willkommen':
          verbunden = true;
          darfEinladen = paket['chef'] == true;
          await _nameUebernehmen(paket['name'] as String);
        case 'name':
          await _nameUebernehmen(paket['name'] as String);
          _antworten.remove('name')?.complete(paket);
        case 'einladung' || 'sicherung_ok' || 'gekoppelt' || 'anruf_karte':
          _antworten.remove(paket['typ'])?.complete(paket);
        case 'liste':
          await _listeUebernehmen(paket, krypto, postfach, pflege);
        case 'vorrat':
          final neue = await krypto.schluesselNachfuellen(
            einmal: paket['einmal'] as int,
            dauer: paket['dauer'] as int,
          );
          if (neue != null) _senden(neue);
        case 'buendel':
          _buendel.remove(paket['code'])?.complete(paket);
        case 'nachricht':
          await _nachrichtEmpfangen(
            paket,
            krypto,
            postfach,
            uebertragung,
            pflege,
          );
        case 'wartend':
          // Direkt nach dem Anmelden: Was hat der Server noch nicht?
          for (final umschlag in postfach.ausgang) {
            uebertragung.abschicken(umschlag);
          }
          await postfach.wartendAbgleichen(
            Set<String>.from(paket['ids'] as List),
          );
          await uebertragung.fehlendeHolen();
        case 'angenommen':
          await postfach.rueckmeldung(paket['id'] as String, Stand.angenommen);
        case 'zugestellt':
          await postfach.rueckmeldung(paket['id'] as String, Stand.zugestellt);
        case 'abgelehnt':
          await _abgelehnt(postfach, paket['id'] as String, paket['text']);
        case 'datei_ok':
          uebertragung.bestaetigt(paket['id'] as String, paket['ab'] as int);
        case 'datei_abgelehnt':
          for (final u in uebertragung.hochladenBeenden(paket['id'] as String)) {
            await _abgelehnt(postfach, u.id, paket['text']);
          }
        case 'datei_stueck':
          await uebertragung.stueck(
            paket['von'] as String,
            paket['id'] as String,
            paket['nr'] as int,
            base64Decode(paket['daten'] as String),
          );
        case 'datei_weg':
          await uebertragung.nichtDa(
            paket['von'] as String,
            paket['id'] as String,
          );
        case 'update':
          await updater.angebot(paket);
          await _updateMerken();
        case 'update_stueck':
          await updater.stueck(
            paket['nr'] as int,
            base64Decode(paket['daten'] as String),
          );
        case 'update_weg':
          updater.weg();
        case 'abgemeldet':
          await _abgemeldet(krypto);
        case 'geraet_weg':
          anderesDa = false;
          await postfach.gekoppeltSetzen(null);
          _meldungen.add(tr('Dein zweites Gerät ist abgemeldet.'));
        case 'fehler':
          if (paket['art'] == 'konto') {
            if (krypto.istZweites) return await _abgemeldet(krypto);
            kontoUnbekannt = true;
            angehalten = true;
          }
          _antworten.remove(paket['art'])?.complete(paket);
          _meldungen.add(tr(paket['text'] as String));
      }
      notifyListeners();
    } catch (fehler) {
      // Ein kaputtes Paket soll die App nicht abstürzen lassen.
      debugPrint('Unverständliches Paket: ${fehler.runtimeType}');
    }
  }

  /// Nur ein zweites Gerät lässt sich vom Server abmelden. Auf dem ersten ist
  /// das einzige Exemplar von allem.
  Future<void> _abgemeldet(Krypto krypto) async {
    if (!krypto.istZweites) return;
    angehalten = true;
    await abgemeldet?.call();
  }

  /// Nur melden, wenn wirklich niemand die Nachricht bekommen hat.
  Future<void> _abgelehnt(Postfach postfach, String id, Object? grund) async {
    final n = await postfach.rueckmeldung(id, Stand.abgelehnt);
    if (n?.stand == Stand.abgelehnt) {
      _meldungen.add(tr('Nicht gesendet: {1}', [tr(grund as String? ?? '')]));
    }
  }

  Future<void> _listeUebernehmen(
    Map<String, dynamic> paket,
    Krypto krypto,
    Postfach postfach,
    Gruppenpflege pflege,
  ) async {
    final blockliste = postfach.blockliste;
    final neu = <Kontakt>[];
    for (final eintrag in paket['kontakte'] as List) {
      final daten = eintrag as Map<String, dynamic>;
      final roh = Kontakt.ausJson(daten);
      // Gehört der Schlüssel vom Server wirklich zu diesem Code?
      final geprueft = await krypto.kontaktMerken(
        roh.code,
        base64Decode(daten['identitaet'] as String),
      );
      neu.add(Kontakt(
        code: roh.code,
        name: roh.name,
        online: roh.online,
        geprueft: geprueft,
      ));
    }
    _alleKontakte = {for (final k in neu) k.code};
    final fehlt = await blockliste.abgleichen(
      Set<String>.from(paket['blockiert'] as List? ?? const []),
      {for (final k in neu) k.code: k.name},
    );
    for (final code in fehlt) {
      _senden({'typ': 'blockieren', 'code': code, 'an': true});
    }
    kontakte = neu.where((k) => !blockliste.hat(k.code)).toList();
    anfragen = _kontaktListe(paket['anfragen'])
        .where((k) => !blockliste.hat(k.code))
        .toList();
    gesendet = List<String>.from(paket['gesendet'] as List);

    for (final k in kontakte) {
      if (k.geprueft) await postfach.nameMerken(k.code, k.name);
    }
    await _geraeteMerken(paket, krypto);
    await pflege.liste(paket['gruppen'] as List);
    await pflege.umbenennen({
      krypto.code: Gruppe.saubererName(meinName, 20),
      for (final k in kontakte)
        if (k.geprueft) k.code: Gruppe.saubererName(k.name, 20),
    });
    // Schlüssel und Chats von entfernten Kontakten gleich mitlöschen.
    for (final code in krypto.gemerkteKontakte) {
      if (!_alleKontakte.contains(code) && !gesendet.contains(code)) {
        await postfach.kontaktVergessen(code);
      }
    }
    await _nachUmzug(krypto.tresor);
    _verteilen();
    // Vorher schon alle Sitzungen beginnen: Eine Lesebestätigung wartet nicht
    // erst auf Schlüssel vom Server.
    for (final code in {if (krypto.istZweites) ..._versteht, ..._zweite}) {
      if (krypto.sitzungDa(code) &&
          (!_zweite.contains(code) || krypto.sitzungDa(zweitesVon(code)))) {
        continue;
      }
      unawaited(_still(code, (_) async => const []));
    }
    if (postfach.frischGekoppelt) unawaited(_allesHinueber());
    _standSchicken();
  }

  /// Wer hat zwei Geräte? Lügt der Server, kommt am zweiten nur nichts an:
  /// Eigene Schlüssel kann er dort nicht unterschieben, weil sie mit der
  /// Identität des Kontakts unterschrieben sein müssen.
  Future<void> _geraeteMerken(Map<String, dynamic> paket, Krypto krypto) async {
    final alle = [
      ...(paket['kontakte'] as List).cast<Map<String, dynamic>>(),
      for (final g in (paket['gruppen'] as List).cast<Map<String, dynamic>>())
        ...(g['mitglieder'] as List).cast<Map<String, dynamic>>(),
    ];
    Set<String> mit(String was) => {
          for (final e in alle)
            if (e[was] == true && !binIch(e['code'] as String)) e['code'] as String,
        };
    _versteht = mit('versteht');
    _zweite = mit('zweites');
    anderesDa = krypto.istZweites || paket['zweites'] == true;
    final weg = [
      for (final e in alle)
        if (e['zweites'] != true && !binIch(e['code'] as String))
          zweitesVon(e['code'] as String),
    ].where(krypto.sitzungDa).toList();
    if (weg.isEmpty) return;
    await krypto.tresor.transaktion(() async => weg.forEach(krypto.sitzungVergessen));
  }

  /// Auf einem neuen Gerät gibt es noch keine Sitzungen. Die anderen würden
  /// sonst mit der alten weiterschreiben, die hier niemand lesen kann.
  Future<void> _nachUmzug(Tresor tresor) async {
    if (tresor.lesen(Sicherung.umgezogen) == null) return;
    await tresor.transaktion(
      () async => tresor.schreiben(Sicherung.umgezogen, null),
    );
    for (final k in kontakte) {
      if (k.geprueft) {
        unawaited(_still(k.code, (postfach) => postfach.neustart(k.code)));
      }
    }
  }

  Future<void> _nachrichtEmpfangen(
    Map<String, dynamic> paket,
    Krypto krypto,
    Postfach postfach,
    Uebertragung uebertragung,
    Gruppenpflege pflege,
  ) async {
    final geraet = paket['von'] as String;
    final von = kontoVon(geraet);
    if (geraet != von && geraet != zweitesVon(von)) return;
    // Ohne gekoppeltes Gerät schreibe ich mir nicht selbst.
    final eigenes = binIch(von) && postfach.zuZweit;
    final inhalt = paket['inhalt'] as String;
    final art = paket['art'] as int;
    final istKontakt = kontakt(von) != null;
    // Hinweise zu Fremden aus einer Gruppe erscheinen in der Gruppe.
    final ort = eigenes || istKontakt ? von : postfach.gruppen.gemeinsame(von)?.id;
    if (ort == null) return;
    try {
      final (eingang, neu, chat) = await postfach.empfangen(
        geraet,
        art,
        base64Decode(inhalt),
        istKontakt: istKontakt,
      );
      switch (eingang) {
        case Eingang.nachricht:
          await uebertragung.vonSelbstHolen(chat, neu!);
        case Eingang.abgelaufen:
          postfach.hinweis(
            chat,
            tr(
              'Eine Nachricht war schon abgelaufen. '
              'Stimmt die Uhrzeit auf beiden Geräten?',
            ),
          );
        case Eingang.gruppe:
          await pflege.abgleichen();
        case Eingang.eigenes || Eingang.stand:
          for (final id in postfach.aufgeloest.toList()) {
            await postfach.gruppeVergessen(id);
          }
          postfach.aufgeloest.clear();
          if (postfach.gebeten) {
            postfach.gebeten = false;
            unawaited(_anAnderes(_alles));
          }
          await uebertragung.fehlendeHolen();
          if (eingang == Eingang.stand) await pflege.abgleichen();
        case Eingang.gruppenBitte:
          pflege.gebeten(von, chat);
        case Eingang.frist:
          _abschicken(await postfach.nochmalGesehen(chat));
        case Eingang.profilbild || Eingang.status:
          // Damit er weiß, dass er es nicht noch einmal schicken muss.
          final was = eingang == Eingang.status
              ? postfach.status
              : postfach.profilbilder;
          unawaited(_still(von, (postfach) =>
              postfach.stillSchicken(von, von, was.bestaetigung(von))));
        case Eingang.schonDa:
          // Der Server muss sie nicht länger aufheben.
          for (final (von, id) in postfach.unnoetig) {
            _senden({'typ': 'datei_fertig', 'von': von, 'id': id});
          }
          postfach.unnoetig.clear();
        case Eingang.lesebestaetigung ||
              Eingang.unerlaubt ||
              Eingang.sonstiges:
          break;
      }
    } on SchonVerarbeitet {
      // Kam schon einmal an, nur unsere Bestätigung ging verloren.
    } on FormatException {
      postfach.hinweis(ort, tr(
        'Eine Nachricht war ungültig und wurde verworfen.',
      ));
    } on KryptoFehler catch (fehler) {
      postfach.hinweis(ort, fehler.text);
      // Haben wir gar keine Sitzung (mehr), beginnen wir eine neue. Nicht
      // darauf warten: Die Schlüssel dafür kommen über dieselbe Verbindung.
      if (!await krypto.hatSitzung(geraet)) {
        unawaited(_still(geraet, (postfach) => postfach.neustart(geraet)));
      }
    }
    // Erst jetzt darf der Server sie löschen. Ging das Speichern schief,
    // kommen wir hier nicht an, und er schickt sie später noch einmal.
    _senden({'typ': 'erhalten', 'nr': paket['nr']});
  }

  List<Kontakt> _kontaktListe(dynamic liste) => [
        for (final eintrag in liste as List)
          Kontakt.ausJson(eintrag as Map<String, dynamic>),
      ];

  /// Verbindung weg: Auf Schlüsselbündel müssen wir nicht mehr warten.
  void _buendelAbbrechen() {
    for (final wartet in _buendel.values) {
      wartet.complete({'ok': false});
    }
    _buendel.clear();
  }

  // ---------------------------------------------------------------
  // Löschen und Lesen
  // ---------------------------------------------------------------

  Future<void> _putzen() async {
    final postfach = _postfach;
    if (postfach == null || _putzt) return;
    _putzt = true;
    try {
      final weg = await postfach.aufraeumen();
      if (verbunden && await postfach.dabeiMerken()) {
        unawaited(_anAnderes((p) => p.anAnderes({'art': 'stand_bitte'})));
      }
      // Auch die Restzeiten im offenen Chat erneuern: alle 20 Sekunden, in der
      // letzten Minute einer Nachricht jede Sekunde.
      _sekunden = (_sekunden + 1) % 20;
      final offen = _offenerChat;
      final neu = offen != null &&
          (_sekunden == 0 ||
              chat(offen).any((n) => rest(n) < const Duration(minutes: 1)));
      if (weg || neu) notifyListeners();
    } catch (fehler) {
      debugPrint('Aufräumen: ${fehler.runtimeType}');
    } finally {
      _putzt = false;
    }
  }

  void vordergrundSetzen(bool wert) {
    if (_imVordergrund == wert) return;
    _imVordergrund = wert;
    // Neu zeichnen: Was jetzt sichtbar ist, wird dabei als gelesen gemeldet.
    if (wert) {
      anrufe.verpasste = 0;
      unawaited(_updateMerken());
      notifyListeners();
    }
  }

  /// Die Oberfläche meldet: Diese Nachricht steht gerade auf dem Bildschirm.
  void angezeigt(String code, String id) {
    if (!_imVordergrund || code != _offenerChat) return;
    _gesehen.putIfAbsent(code, () => {}).add(id);
    // Kurz sammeln, damit nicht jede einzeln gespeichert wird.
    _gesehenTimer ??= Timer(const Duration(milliseconds: 300), () {
      _gesehenTimer = null;
      unawaited(_gesehenSpeichern());
    });
  }

  Future<void> _gesehenSpeichern() async {
    final postfach = _postfach;
    final sammlung = {..._gesehen};
    _gesehen.clear();
    if (postfach == null || sammlung.isEmpty) return;
    for (final MapEntry(key: code, value: ids) in sammlung.entries) {
      try {
        _abschicken(await postfach.gesehen(code, ids));
      } catch (fehler) {
        debugPrint('Gelesen: ${fehler.runtimeType}');
      }
    }
    notifyListeners();
  }

  void _abschicken(List<Umschlag> umschlaege) {
    // Ohne Verbindung bleiben sie im Ausgang und gehen beim nächsten Mal raus.
    if (verbunden) umschlaege.forEach(_uebertragung!.abschicken);
  }

  // ---------------------------------------------------------------
  // Was die Oberfläche braucht
  // ---------------------------------------------------------------

  List<Nachricht> chat(String code) => _postfach?.chat(code) ?? const [];

  int ungelesen(String code) => _postfach?.ungelesen(code) ?? 0;

  /// Die Chats, in denen gerade etwas steht: zuerst die mit Ungelesenem, dann
  /// nach der Zeit. Dafür wird nichts extra gespeichert. Löscht sich die letzte
  /// Nachricht, steht der Chat wieder an seinem gewöhnlichen Platz.
  List<String> get aktuelleChats {
    final zeiten = <String, DateTime>{};
    for (final code in [
      for (final g in gruppen) g.id,
      for (final k in kontakte) k.code,
    ]) {
      for (final n in chat(code).where((n) => n.vonJemandem)) {
        final bisher = zeiten[code];
        if (bisher == null || n.zeit.isAfter(bisher)) zeiten[code] = n.zeit;
      }
    }
    final neu = {
      for (final code in zeiten.keys)
        if (ungelesen(code) > 0) code,
    };
    return zeiten.keys.toList()
      ..sort((a, b) => neu.contains(a) == neu.contains(b)
          ? zeiten[b]!.compareTo(zeiten[a]!)
          : neu.contains(a)
              ? -1
              : 1);
  }

  int get ungelesenGesamt => [
        for (final k in kontakte) ungelesen(k.code),
        for (final g in gruppen) ungelesen(g.id),
      ].fold(0, (summe, zahl) => summe + zahl);

  bool get imVordergrund => _imVordergrund;

  /// Soll sich die App im Hintergrund melden? Anfangs ja.
  bool get benachrichtigungen => !_gesetzt(_benachrichtigungAus);
  Future<void> benachrichtigungenSetzen(bool wert) =>
      _setzen(_benachrichtigungAus, !wert);

  /// Soll die App beim Öffnen nach Gesicht, Finger oder PIN fragen?
  bool get sperreAktiv => _gesetzt(_sperreAn);
  Future<void> sperreSetzen(bool wert) => _setzen(_sperreAn, wert);

  /// Nur für dieses Gerät. Ohne Konto gilt die normale Größe.
  Schrift get schrift =>
      Schrift.values.asNameMap()[_lesen(_schrift)] ?? Schrift.normal;
  Future<void> schriftSetzen(Schrift wert) => _schreiben(_schrift, wert.name);

  Farbschema get design =>
      Farbschema.values.asNameMap()[_lesen(_design)] ?? Farbschema.fuchsbau;
  Future<void> designSetzen(Farbschema wert) => _schreiben(_design, wert.name);

  Sprache get sprache =>
      Sprache.values.asNameMap()[_lesen(_sprache)] ?? Sprache.automatisch;
  Future<void> spracheSetzen(Sprache wert) => _schreiben(_sprache, wert.name);

  /// Bis zu welcher Version kennt der Nutzer die Neuigkeiten?
  String? get neuesGesehen => _lesen(_neuesGesehen);

  Future<void> neuesGesehenSetzen(String version) =>
      _schreiben(_neuesGesehen, version);

  String? _lesen(String name) {
    final bytes = _krypto?.tresor.lesen(name);
    return bytes == null ? null : utf8.decode(bytes);
  }

  /// Gibt es eine neue Version, und die App war seither noch nie vorne?
  bool get updateUngesehen {
    final neu = updater.neu;
    return neu != null && _lesen(_updateGesehen) != '${neu.nummer}';
  }

  /// Vorne steht es oben auf der Hauptseite. Dann braucht es keine Meldung mehr.
  Future<void> _updateMerken() async {
    if (_imVordergrund && updateUngesehen) {
      await _schreiben(_updateGesehen, '${updater.neu!.nummer}');
    }
  }

  bool _gesetzt(String name) => _krypto?.tresor.lesen(name) != null;

  Future<void> _setzen(String name, bool wert) =>
      _schreiben(name, wert ? 'ja' : null);

  Future<void> _schreiben(String name, String? wert) async {
    final tresor = _krypto?.tresor;
    if (tresor == null) return;
    await tresor.transaktion(() async {
      tresor.schreiben(name, wert == null ? null : utf8.encode(wert));
    });
    notifyListeners();
  }

  Duration rest(Nachricht n) => _postfach?.rest(n) ?? Duration.zero;

  /// Wie weit ein Anhang übertragen ist (0 bis 1), oder null.
  double? fortschritt(String id) => _uebertragung?.fortschritt(id);

  Nachricht? nachricht(String code, String id) =>
      _postfach?.nachricht(code, id);

  /// Entschlüsselt ein Bild zum Anzeigen. Es wird nirgends gespeichert.
  /// Wirft [DateiFehler] oder [BildFehler], wenn etwas nicht stimmt.
  Future<Uint8List> bildLesen(String code, Nachricht n) async {
    final roh = await anhangLesen(code, n);
    // Auch Bilder von anderen prüfen, bevor das Handy sie auspackt.
    return (n.anhang is Sticker ? Stickersammlung.pruefen : bildSaeubern)(roh)
        .bytes;
  }

  /// Gleich wird ein Bild gezeigt: Ab jetzt läuft die Zeit, und der Absender
  /// löscht seine Kopie. false heißt: Das ließ sich nicht speichern. Dann darf
  /// es auch nicht gezeigt werden.
  Future<bool> bildAngesehen(String code, String id) async {
    final postfach = _postfach;
    if (postfach == null) return false;
    try {
      _abschicken(await postfach.gesehen(code, {id}));
    } catch (fehler) {
      debugPrint('Bild ansehen: ${fehler.runtimeType}');
    }
    notifyListeners();
    return postfach.nachricht(code, id)?.gesehen ?? false;
  }

  Future<void> bildGeschlossen(String code, String id) async {
    try {
      await _postfach?.bildGeschlossen(code, id);
      notifyListeners();
    } catch (fehler) {
      debugPrint('Bild schließen: ${fehler.runtimeType}');
    }
  }

  /// Entschlüsselt einen Anhang in den Arbeitsspeicher.
  Future<Uint8List> anhangLesen(String code, Nachricht n) async {
    final postfach = _postfach;
    final anhang = n.anhang;
    if (postfach == null || anhang == null) throw const DateiFehler();
    return postfach.dateien.lesen(code, n.id, anhang);
  }

  /// Entschlüsselt ein Dokument zum Speichern. Der Absender könnte eine
  /// veränderte App haben, darum wird es hier noch einmal geprüft. Wirft
  /// [DateiFehler] oder [DokumentFehler].
  Future<SauberesDokument> dokumentLesen(String code, Nachricht n) async =>
      SauberesDokument.pruefen(
        await anhangLesen(code, n),
        (n.anhang! as Dokument).name,
      );

  /// Holt ein Video, das noch am Server liegt. Ohne Verbindung geht es los,
  /// sobald sie wieder da ist.
  Future<void> videoHolen(String code, Nachricht n) async {
    await _uebertragung?.videoHolen(code, n);
    notifyListeners();
  }

  /// Prüft ein Video und macht es zum Abspielen bereit. Der Absender könnte
  /// eine veränderte App haben, darum baut mp4.dart es auch hier neu auf. Wirft
  /// [DateiFehler] oder [FilmFehler].
  Future<SauberesVideo> videoOeffnen(String code, Nachricht n) async {
    final postfach = _postfach;
    final anhang = n.anhang;
    if (postfach == null || anhang == null) throw const DateiFehler();
    final quelle = postfach.dateien.oeffnen(code, n.id, anhang);
    try {
      return await (await Film.lesen(quelle)).saeubern();
    } catch (_) {
      await quelle.schliessen();
      rethrow;
    }
  }

  Frist fristFuer(String code) =>
      _postfach?.fristFuer(code) ?? Frist.stunden24;

  /// Gilt für neue Nachrichten, die ich ab jetzt schreibe.
  Future<void> fristSetzen(String code, Frist frist) async {
    await _postfach?.fristSetzen(code, frist);
    notifyListeners();
  }

  bool fristPasst(Nachricht n, Frist frist) =>
      _postfach?.fristPasst(n, frist) ?? false;

  /// Ändert die Löschfrist von Nachrichten, die ich schon geschickt habe. Gibt
  /// null zurück, wenn es geklappt hat, sonst einen Fehlertext.
  Future<String?> fristAendern(String chat, Set<String> ids, Frist frist) =>
      _verschicken(chat, (postfach, an) async {
        final umschlaege = await postfach.fristAendern(chat, an, ids, frist);
        if (verbunden) postfach.kuerzungen(chat, ids).forEach(_senden);
        return umschlaege;
      });

  Kontakt? kontakt(String code) {
    for (final k in kontakte) {
      if (k.code == code) return k;
    }
    return null;
  }

  /// Das Profilbild von mir oder einem Kontakt, oder null.
  Uint8List? profilbild(String code) =>
      _postfach?.profilbilder.von(binIch(code) ? Verteiler.ich : code);

  Status statusVon(String code) =>
      _postfach?.status.lesen(code) ?? const Status();

  Status get meinStatus => statusVon(Verteiler.ich);

  /// null entfernt mein Bild, auch bei allen Kontakten.
  Future<void> profilbildSetzen(Uint8List? bild) =>
      _teilen((postfach) => postfach.profilbilder, bild);

  Future<void> statusSetzen(Status neu) =>
      _teilen((postfach) => postfach.status, Statusliste.packen(neu));

  Future<void> _teilen(
    Verteiler Function(Postfach postfach) was,
    Uint8List? wert,
  ) async {
    final postfach = _postfach;
    if (postfach == null) return;
    await was(postfach).setzen(wert, [
      for (final k in kontakte)
        if (k.geprueft) k.code,
    ]);
    _verteilen();
    notifyListeners();
  }

  /// Schickt Bild und Status an alle Kontakte, die sie noch nicht haben.
  void _verteilen() {
    for (final k in kontakte) {
      if (!k.geprueft) continue;
      for (final was in _postfach?.geteilt ?? const <Verteiler>[]) {
        if (!was.faellig(k.code)) continue;
        unawaited(_still(k.code, (postfach) => postfach.verteilen(was, k.code)));
      }
    }
  }

  void chatGeoeffnet(String code) => _offenerChat = code;

  Future<void> chatGeschlossen() async {
    final code = _offenerChat;
    _offenerChat = null;
    final postfach = _postfach;
    if (code == null || postfach == null) return;
    try {
      await _gesehenSpeichern();
      await postfach.chatVerlassen(code);
      notifyListeners();
    } catch (fehler) {
      debugPrint('Chat schließen: ${fehler.runtimeType}');
    }
  }

  /// Holt eine Einladung für jemanden, der noch kein Konto hat. null, wenn der
  /// Server keine geschickt hat.
  Future<String?> einladen() async {
    final paket = await _fragen({'typ': 'einladen'}, 'einladung');
    return paket == null ? null : einladungLesen(paket['code'] as String);
  }

  /// Schickt ein Paket und wartet auf die Antwort. Bei null hat es nicht
  /// geklappt. Der Grund kommt dann immer als Meldung.
  Future<Map<String, dynamic>?> _fragen(
    Map<String, dynamic> paket,
    String antwort,
  ) async {
    if (!verbunden || !_senden(paket)) {
      _meldungen.add(tr('Gerade keine Verbindung zum Server.'));
      return null;
    }
    _antworten.remove(antwort)?.complete(null);
    final wartet = _antworten[antwort] = Completer<Map<String, dynamic>?>();
    final da = await wartet.future.timeout(geduld, onTimeout: () => null);
    if (da == null) {
      _meldungen.add(tr(
        'Der Server hat darauf nicht geantwortet. Vielleicht läuft '
        'dort noch eine ältere Version.',
      ));
    }
    return da?['typ'] == 'fehler' ? null : da; // den Grund nennt er selbst
  }

  String get meinName => _konto?.name ?? '';

  /// Bei false kommt der Grund als Meldung.
  Future<bool> nameAendern(String name) async =>
      await _fragen({'typ': 'name', 'name': name}, 'name') != null;

  /// Auch nach einem Umzug kennt der Server den neuesten Namen.
  Future<void> _nameUebernehmen(String name) async {
    final konto = _konto;
    if (konto == null || konto.name == name || name.trim().isEmpty) return;
    final neu = _konto = konto.mitName(name);
    await kontoSpeichern?.call(neu);
  }

  /// Alles für eine Datei, mit der man auf ein anderes Gerät ziehen kann.
  Sicherung? sicherungErstellen() {
    final konto = _konto;
    final krypto = _krypto;
    return konto == null || krypto == null
        ? null
        : Sicherung.erstellen(konto, krypto.tresor);
  }

  /// Sagt dem Server, dass ab jetzt nur noch diese Sicherung gilt.
  Future<bool> sicherungGilt(Sicherung sicherung) async =>
      await _fragen(
        {'typ': 'sicherung', 'geheim': sicherung.umzug},
        'sicherung_ok',
      ) !=
      null;

  // ---------------------------------------------------------------
  // Blockieren
  // ---------------------------------------------------------------

  List<({String code, String name})> get blockierte =>
      _postfach?.blockliste.alle ?? const [];

  bool istBlockiert(String code) => _postfach?.blockliste.hat(code) ?? false;

  /// Auch true, wenn er blockiert ist.
  bool istKontakt(String code) => _alleKontakte.contains(code);

  /// Jemand aus einer Gruppe, dem ich eine Kontaktanfrage schicken könnte.
  bool istFremd(String code) =>
      !binIch(code) &&
      kontakt(code) == null &&
      !istKontakt(code) &&
      !gesendet.contains(code);

  /// Gilt sofort, auch ohne Verbindung. Der Server erfährt es dann später.
  Future<void> blockieren(String code, String name) async {
    if (anrufe.laufend?.partner == code) anrufe.auflegen();
    await _postfach?.blockliste.eintragen(code, name);
    kontakte = kontakte.where((k) => k.code != code).toList();
    anfragen = anfragen.where((k) => k.code != code).toList();
    _senden({'typ': 'blockieren', 'code': code, 'an': true});
    notifyListeners();
  }

  /// false, wenn wir gerade nicht verbunden sind.
  bool freigeben(String code) {
    if (!verbunden) return false;
    _postfach?.blockliste.freigeben(code);
    // Zuerst erfährt es mein anderes Gerät. Sonst würde es ihn beim nächsten
    // Abgleich mit dem Server gleich wieder blockieren.
    unawaited(_anAnderes((p) => p.anAnderes({
          'art': 'stand',
          'daten': {'blockiert/$code': null},
        })).then((_) => _senden({'typ': 'blockieren', 'code': code, 'an': false})));
    return true;
  }

  // Wen ich selbst anfrage oder annehme, der darf auch mein Profilbild
  // und meinen Status sehen.

  bool anfrageSenden(String code) {
    unawaited(_postfach?.profilbilder.erlauben(code));
    return _senden({'typ': 'anfrage', 'code': code});
  }

  void annehmen(String code) {
    unawaited(_postfach?.profilbilder.erlauben(code));
    _senden({'typ': 'annehmen', 'code': code});
  }

  /// Eine Anfrage ablehnen oder die eigene zurückziehen.
  void ablehnen(String code) {
    unawaited(_postfach?.profilbilder.erlauben(code, ja: false));
    _senden({'typ': 'ablehnen', 'code': code});
  }

  void entfernen(String code) => _senden({'typ': 'entfernen', 'code': code});

  /// Verschlüsselt und verschickt. Gibt null zurück, wenn alles geklappt hat,
  /// sonst einen Fehlertext. Es wird NIE etwas unverschlüsselt gesendet.
  /// [chat] ist der Code eines Kontakts oder die Nummer einer Gruppe,
  /// [antwortAuf] die Nummer der Nachricht, auf die man antwortet.
  Future<String?> nachrichtSenden(
    String chat,
    String text, {
    String? antwortAuf,
  }) =>
      _verschicken(
        chat,
        (postfach, an) async => postfach.schreiben(
          chat,
          an,
          await _linksSaeubern(text),
          antwortAuf: antwortAuf,
        ),
      );

  /// Verschickt ein Bild in Originalqualität, aber ohne versteckte Daten.
  Future<String?> bildSenden(
    String chat,
    String text,
    SauberesBild bild, {
    String? antwortAuf,
  }) =>
      _verschicken(
        chat,
        (postfach, an) async => postfach.bildSchreiben(
          chat,
          an,
          await _linksSaeubern(text),
          bild,
          antwortAuf: antwortAuf,
        ),
      );

  /// Verschickt ein gesäubertes Video. [fortschritt] läuft beim Verschlüsseln.
  Future<String?> videoSenden(
    String chat,
    String text,
    SauberesVideo video, {
    String? antwortAuf,
    void Function(double wert)? fortschritt,
  }) =>
      _verschicken(
        chat,
        (postfach, an) async => postfach.videoSchreiben(
          chat,
          an,
          await _linksSaeubern(text),
          video,
          antwortAuf: antwortAuf,
          fortschritt: fortschritt,
        ),
      );

  /// Benutzen nur die Tests, um TikTok und die anderen nachzuspielen.
  @visibleForTesting
  Future<String> Function(String text) aufloesen = kurzlinksAufloesen;

  Future<String> _linksSaeubern(String text) async {
    if (kurzlinkVon(text) == null) return text;
    final sauber = await aufloesen(text);
    if (kurzlinkVon(sauber) case final dienst?) {
      _meldungen.add(tr(
        '{1} hat nicht geantwortet. Der Link wurde so '
        'verschickt, wie er war.',
        [dienst],
      ));
    }
    return sauber;
  }

  // ---------------------------------------------------------------
  // Sticker
  // ---------------------------------------------------------------

  /// Die eigenen, oder null ohne Konto.
  Stickersammlung? get sticker => _postfach?.sticker;

  Future<String?> stickerSenden(String chat, String id, {String? antwortAuf}) =>
      _verschicken(
        chat,
        (postfach, an) async => postfach.stickerSchreiben(
          chat,
          an,
          await postfach.sticker.lesen(id),
          antwortAuf: antwortAuf,
        ),
      );

  Future<String?> tonSenden(String chat, Uint8List ton, {String? antwortAuf}) =>
      _verschicken(
        chat,
        (postfach, an) =>
            postfach.tonSchreiben(chat, an, ton, antwortAuf: antwortAuf),
      );

  Future<String?> dokumentSenden(
    String chat,
    SauberesDokument dokument, {
    String? antwortAuf,
  }) =>
      _verschicken(
        chat,
        (postfach, an) => postfach.dokumentSchreiben(
          chat,
          an,
          dokument,
          antwortAuf: antwortAuf,
        ),
      );

  Future<String?> _verschicken(
    String chat,
    Future<List<Umschlag>> Function(Postfach postfach, List<String> an) schreiben,
  ) =>
      _einreihen(() async {
        final postfach = _postfach;
        if (postfach == null) return tr('Es gibt kein Konto.');
        try {
          final gruppe = postfach.gruppen[chat];
          final an = <String>[];
          final fehlt = <String>[];
          for (final code in gruppe?.empfaenger(postfach.krypto.code) ?? [chat]) {
            try {
              await _sitzungenSichern(code, postfach.krypto);
              an.add(code);
            } on KryptoFehler {
              // In einer Gruppe soll einer nicht alle anderen aufhalten.
              if (gruppe == null || !verbunden) rethrow;
              fehlt.add(nameIn(gruppe, code));
            }
          }
          if (an.isEmpty) {
            return tr('Gerade ist niemand da, der das lesen könnte.');
          }
          if (postfach.zuZweit && anderesDa) {
            await _moeglichst(postfach.krypto.anderesGeraet, postfach.krypto);
          }
          _abschicken(await schreiben(postfach, an));
          if (fehlt.isNotEmpty) {
            _meldungen.add(tr('Nicht gesendet an: {1}', [fehlt.join(', ')]));
          }
          notifyListeners();
          return null;
        } on KryptoFehler catch (fehler) {
          return fehler.text;
        } catch (fehler) {
          debugPrint('Senden: ${fehler.runtimeType}');
          return tr('Senden fehlgeschlagen.');
        }
      });

  /// Verschickt etwas, das in keinem Chat steht. Klappt es nicht, wird es
  /// später von selbst nachgeholt.
  Future<void> _still(
    String an,
    Future<List<Umschlag>> Function(Postfach postfach) schreiben,
  ) =>
      _einreihen(() async {
        final postfach = _postfach;
        if (postfach == null) return;
        try {
          await _sitzungenSichern(an, postfach.krypto);
          _abschicken(await schreiben(postfach));
        } catch (fehler) {
          debugPrint('Still: ${fehler.runtimeType}');
        }
      });

  /// Immer nur eine Sendung auf einmal, in der richtigen Reihenfolge.
  Future<T> _einreihen<T>(Future<T> Function() aufgabe) {
    final ergebnis = _sendeKette.then((_) => aufgabe());
    _sendeKette = ergebnis.then<void>((_) {}, onError: (Object _) {});
    return ergebnis;
  }

  Future<void> _sitzungenSichern(String an, Krypto krypto) async {
    // Alte Apps wissen mit Post von einem zweiten Gerät nichts anzufangen.
    if (verbunden &&
        krypto.istZweites &&
        !binIch(kontoVon(an)) &&
        !_versteht.contains(kontoVon(an))) {
      throw const KryptoFehler('Dafür braucht dein Kontakt erst die neueste '
          'Version der App. Schreib so lange von deinem ersten Gerät aus.');
    }
    await _sitzungSichern(an, krypto);
    if (_zweite.contains(an)) await _moeglichst(zweitesVon(an), krypto);
  }

  /// Für ein zweites Gerät. Klappt es nicht, geht die Nachricht trotzdem an alle
  /// anderen.
  Future<void> _moeglichst(String geraet, Krypto krypto) async {
    try {
      await _sitzungSichern(geraet, krypto);
    } on KryptoFehler catch (fehler) {
      debugPrint('Zweites Gerät: ${fehler.text}');
      if (verbunden) {
        await krypto.tresor
            .transaktion(() async => krypto.sitzungVergessen(geraet));
      }
    }
  }

  Future<void> _sitzungSichern(String an, Krypto krypto) async {
    if (await krypto.hatSitzung(an)) return;
    if (!verbunden) {
      throw const KryptoFehler('Gerade keine Verbindung zum Server.');
    }
    await krypto.sitzungAufbauen(an, await _buendelHolen(an));
  }

  Future<Map<String, dynamic>> _buendelHolen(String code) async {
    final wartet = _buendel[code] = Completer<Map<String, dynamic>>();
    _senden({'typ': 'buendel', 'code': code});
    final antwort = await wartet.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => {'ok': false},
    );
    if (antwort['ok'] != true) {
      throw const KryptoFehler('Der Server hat keine Schlüssel geschickt.');
    }
    return antwort;
  }

  // ---------------------------------------------------------------
  // Anrufe
  // ---------------------------------------------------------------

  late final anrufe = Anrufe(
    geraet: _anrufGeraet,
    schicken: (an, inhalt, gilt) => unawaited(_still(an,
        (postfach) => postfach.stillSchicken(an, an, inhalt, gilt))),
    oeffnen: _anrufLeitung,
    meinGeraet: () => _krypto?.geraet ?? '',
    melden: _meldungen.add,
    darfKlingeln: () =>
        meinStatus.lage != Lage.nichtStoeren &&
        (_imVordergrund || benachrichtigungen),
    vorne: () => _imVordergrund,
  );

  Future<void> anrufen(String code) async {
    if (verbunden) return anrufe.anrufen(code);
    _meldungen.add(tr('Gerade keine Verbindung zum Server.'));
  }

  /// Eine zweite Verbindung nur für den Ton. Der Server lässt sie mit einer
  /// Einmal-Karte herein, auf der nicht steht, wem sie gehört.
  Future<WebSocket?> _anrufLeitung(String raum, int seite) async {
    final konto = _konto;
    if (konto == null || !verbunden) return null;
    final karte = await _fragen({'typ': 'anruf_karte'}, 'anruf_karte');
    if (karte == null) return null;
    try {
      return await Leitung.oeffnen(konto.adresse, konto.fingerabdruck,
          gleichGross: true)
        ..add(jsonEncode({
          'typ': 'gespraech',
          'id': raum,
          'seite': seite,
          'karte': karte['karte'],
        }));
    } on VerbindungsFehler {
      return null;
    }
  }

  // ---------------------------------------------------------------
  // Gruppen
  // ---------------------------------------------------------------

  List<Gruppe> get _alleGruppen => _postfach?.gruppen.alle ?? const [];

  List<Gruppe> get gruppen =>
      _alleGruppen.where((g) => g.beigetreten).toList();

  /// Gruppen, zu denen ich eingeladen bin.
  List<Gruppe> get einladungen =>
      _alleGruppen.where((g) => !g.beigetreten).toList();

  Gruppe? gruppe(String id) => _postfach?.gruppen[id];

  bool binIch(String code) => code == _konto?.code;

  /// Ein „~“ davor heißt: nicht in meinen Kontakten. Den Namen hat dann nur
  /// der Chef der Gruppe genannt. So kann sich niemand als Freund ausgeben.
  String nameIn(Gruppe? g, String code) {
    if (binIch(code)) return tr('Du');
    final dort = g?.mitglied(code)?.name ?? tr('Ehemals dabei');
    return kontakt(code)?.name ?? '~$dort';
  }

  Future<String?> gruppeAnlegen(String name, List<Kontakt> mitglieder) =>
      _gruppeTun((pflege) => pflege.anlegen(name, _konto!.name, _alsMitglieder(mitglieder)));

  Future<String?> gruppeAendern(
    String id, {
    String? name,
    List<Kontakt> dazu = const [],
    Set<String> weg = const {},
  }) =>
      _gruppeTun((pflege) => pflege.aendern(id,
          name: name, dazu: _alsMitglieder(dazu), weg: weg));

  Future<String?> gruppeBeitreten(String id) =>
      _gruppeTun((pflege) => pflege.beitreten(id));

  /// Austreten, ablehnen oder (als Chef) auflösen.
  Future<String?> gruppeVerlassen(String id) =>
      _gruppeTun((pflege) => pflege.verlassen(id));

  static List<Mitglied> _alsMitglieder(List<Kontakt> kontakte) =>
      [for (final k in kontakte) Mitglied(k.code, k.name)];

  /// Gibt null zurück, wenn es geklappt hat, sonst einen Fehlertext.
  Future<String?> _gruppeTun(Future<void> Function(Gruppenpflege pflege) tun) async {
    final pflege = _pflege;
    if (pflege == null || !verbunden) {
      return tr('Gerade keine Verbindung zum Server.');
    }
    await tun(pflege);
    notifyListeners();
    return null;
  }

  String? sicherheitsnummer(String code) => _krypto?.sicherheitsnummer(code);

  bool verglichen(String code) => _krypto?.verglichen(code) ?? false;

  Future<void> verglichenSetzen(String code, bool wert) async {
    await _krypto?.verglichenSetzen(code, wert);
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Mein anderes Gerät
  // ---------------------------------------------------------------

  /// Habe ich selbst ein zweites Gerät gekoppelt?
  bool get zuZweit => _postfach?.zuZweit ?? false;

  /// Ist das hier das zweite Gerät zu einem Konto?
  bool get istZweites => _krypto?.istZweites ?? false;

  /// Gibt dem Gerät, das dieses Passwort anzeigt, mein Konto. Bei false kommt
  /// der Grund als Meldung.
  Future<bool> koppeln(String passwort) async {
    final konto = _konto;
    final krypto = _krypto;
    final postfach = _postfach;
    if (konto == null || krypto == null || postfach == null) return false;
    final geheim = base64UrlEncode(Tresor.zufall(32));
    final neu = krypto.fuerZweites();
    // Vorher merken: Das neue Gerät könnte schneller da sein als die Antwort.
    await postfach.gekoppeltSetzen(0);
    final da = await _fragen({
      'typ': 'geraet_koppeln',
      'id': Koppelung.kennung(passwort),
      'geheim': geheim,
      'reg_id': neu.regId,
      'inhalt': Koppelung(konto.mitGeheim(geheim), neu.eintraege)
          .verschliessen(passwort),
    }, 'gekoppelt');
    if (da == null && !anderesDa) await postfach.gekoppeltSetzen(null);
    return da != null;
  }

  /// Meldet das zweite Gerät ab. Das geht von beiden aus.
  bool geraetAbmelden() => verbunden && _senden({'typ': 'geraet_abmelden'});

  Future<void> _anAnderes(
    Future<List<Umschlag>> Function(Postfach postfach) schreiben,
  ) async {
    final postfach = _postfach;
    // Verbunden, aber es hat sich noch nie gemeldet: Dann gibt es dort keine
    // Schlüssel, und beim ersten Mal bekommt es sowieso alles.
    if (postfach == null || !postfach.zuZweit || verbunden && !anderesDa) return;
    await _still(postfach.krypto.anderesGeraet, schreiben);
  }

  static Future<List<Umschlag>> _alles(Postfach postfach) async => [
        for (final teil in postfach.abgleich.alles())
          ...await postfach.anAnderes(teil),
      ];

  Future<void> _allesHinueber() => _anAnderes((postfach) async {
        // Kam inzwischen noch eine Liste, ist es schon erledigt.
        if (!anderesDa || !postfach.frischGekoppelt) return const [];
        final umschlaege = [
          ...await _alles(postfach),
          ...await postfach.allesHinueber(),
        ];
        await postfach.gekoppeltSetzen(1);
        return umschlaege;
      });

  /// Schickt weiter, was sich an Einstellungen und Gruppen geändert hat.
  void _standSchicken() => unawaited(_anAnderes((postfach) async {
        final teile = postfach.abgleich.offenes();
        final umschlaege = <Umschlag>[];
        try {
          for (final teil in teile) {
            umschlaege.addAll(await postfach.anAnderes(teil));
          }
        } catch (_) {
          postfach.abgleich.nochmal(teile);
          rethrow;
        }
        return umschlaege;
      }));

  bool kontoLoeschen() => verbunden && _senden({'typ': 'konto_loeschen'});

  /// Damit spielen die Tests eine veränderte App nach.
  @visibleForTesting
  bool schickenRoh(Map<String, dynamic> paket) => _senden(paket);

  /// Gibt false zurück, wenn wir gerade nicht verbunden sind.
  bool _senden(Map<String, dynamic> paket) {
    final socket = _socket;
    if (socket == null) return false;
    socket.add(jsonEncode(paket));
    return true;
  }
}
