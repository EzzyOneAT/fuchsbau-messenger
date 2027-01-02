import 'dart:convert';
import 'dart:typed_data';

import 'abgleich.dart';
import 'bild_saeubern.dart';
import 'blockliste.dart';
import 'code.dart';
import 'dateien.dart';
import 'dokument.dart';
import 'frist.dart';
import 'gruppe.dart';
import 'gruppen.dart';
import 'krypto/krypto.dart';
import 'krypto/tresor.dart';
import 'link.dart';
import 'mp4.dart';
import 'nachricht.dart';
import 'profilbilder.dart';
import 'quelle.dart';
import 'sprache.dart';
import 'status.dart';
import 'stickersammlung.dart';
import 'verteiler.dart';
import 'ton.dart';

part 'postfach_zweit.dart';

/// Eine fertig verschlüsselte Sendung. Sie bleibt im Tresor, bis der Server
/// sie angenommen hat. Reißt die Verbindung ab, wird genau dieselbe noch
/// einmal geschickt.
///
/// In einer Gruppe bekommt jedes Mitglied einen eigenen Umschlag, und wer zwei
/// Geräte hat, zwei. Seine Nummer ist dann „Nachricht.Empfänger“.
class Umschlag {
  final int nr;
  final String an; // ein Gerät
  final String chat; // Code des Kontakts oder Nummer der Gruppe
  final String id;
  final int art;
  final String inhalt; // Geheimtext in Base64
  final DateTime ablauf;

  /// Gehört ein Anhang dazu? Dann muss er mit so vielen Stücken VOR dieser
  /// Sendung am Server sein. 0 = kein Anhang.
  final int stuecke;

  const Umschlag(this.nr, this.an, this.id, this.art, this.inhalt, this.ablauf,
      {this.stuecke = 0, String? chat})
      : chat = chat ?? an;

  String get nachricht => id.split('.').first;

  Umschlag mitAblauf(DateTime ablauf) =>
      Umschlag(nr, an, id, art, inhalt, ablauf, stuecke: stuecke, chat: chat);

  Map<String, dynamic> zuJson() => {
        'an': an,
        'chat': chat,
        'id': id,
        'art': art,
        'inhalt': inhalt,
        'ablauf': ablauf.millisecondsSinceEpoch,
        'stuecke': stuecke,
      };

  static Umschlag ausJson(int nr, Map<String, dynamic> d) => Umschlag(
        nr,
        d['an'] as String,
        d['id'] as String,
        d['art'] as int,
        d['inhalt'] as String,
        DateTime.fromMillisecondsSinceEpoch(d['ablauf'] as int, isUtc: true),
        stuecke: d['stuecke'] as int? ?? 0,
        chat: d['chat'] as String?,
      );
}

/// Was in einer empfangenen Sendung steckte.
enum Eingang {
  nachricht,
  lesebestaetigung,
  frist, // Der Absender hat die Löschfrist seiner Nachrichten geändert.
  abgelaufen,
  schonDa,
  gruppe, // neue Mitgliederliste
  gruppenBitte, // jemand braucht meine Mitgliederliste
  profilbild, // Der Absender hat ein neues Profilbild (oder keins mehr).
  status, // Der Absender hat einen neuen Status.
  unerlaubt, // Der Absender darf dort nicht schreiben.
  eigenes, // von meinem anderen Gerät
  stand, // von dort: Einstellungen, Gruppen und Ähnliches
  sonstiges,
}

/// Bewahrt die Chats verschlüsselt im Tresor auf und löscht sie pünktlich.
///
/// Entschlüsseln und Speichern passieren in EINER Transaktion. Dadurch geht
/// keine Nachricht verloren, und keine wird doppelt angezeigt.
class Postfach {
  Postfach(this.krypto, {DateTime Function()? uhr})
      : _uhr = uhr ?? DateTime.now,
        _tresor = krypto.tresor,
        gruppen = Gruppen(krypto.tresor, krypto.code),
        dateien = Dateien(krypto.tresor.dateiOrdner) {
    for (final name in _tresor.namen('chat/')) {
      final teile = name.split('/');
      final n = Nachricht.ausJson(_json(name));
      _chats.putIfAbsent(teile[1], () => []).add(n);
      _countdown(teile[1], n);
    }
    _chats.values.forEach(_ordnen);
    for (final name in _tresor.namen('ausgang/')) {
      final nr = int.parse(name.split('/')[1]);
      _ausgang[nr] = Umschlag.ausJson(nr, _json(name));
    }
    // Reste von abgestürzten Vorgängen wegräumen.
    dateien.aufraeumen({
      for (final MapEntry(key: code, value: liste) in _chats.entries)
        for (final n in liste)
          if (n.anhang != null) '${code}_${n.id}',
      ...sticker.dateinamen,
    });
  }

  final Krypto krypto;
  final Dateien dateien;
  final Gruppen gruppen;
  late final profilbilder = Profilbilder(_tresor, () => _jetzt);
  late final status = Statusliste(_tresor, () => _jetzt);
  late final sticker = Stickersammlung(_tresor, dateien);

  /// Alles, was die Kontakte von mir haben sollen.
  late final List<Verteiler> geteilt = [profilbilder, status];
  late final blockliste = Blockliste(_tresor);
  late final Abgleich abgleich =
      Abgleich(_tresor, geteilt, blockliste, zuZweit: () => zuZweit);

  // Das hat mein anderes Gerät geschickt, und die Verbindung kümmert sich darum.
  final aufgeloest = <String>[]; // Gruppen, die es nicht mehr gibt
  bool gebeten = false; // Es möchte den ganzen Stand haben.
  final unnoetig = <(String, String)>[]; // Bilder, die ich dort schon gesehen habe

  // Schon zugestellt, aber die Kopie von meinem anderen Gerät ist noch nicht da.
  final _voraus = <String>{};

  final Tresor _tresor;
  final DateTime Function() _uhr;

  final _chats = <String, List<Nachricht>>{};
  final _ausgang = <int, Umschlag>{};

  // Zweite Uhr, die niemand verstellen kann. Es gilt, was zuerst abläuft.
  static final _stoppuhr = Stopwatch()..start();
  final _spaetestens = <String, Duration>{};

  static const _maxProChat = 1000;
  static final _idMuster = RegExp(r'^[A-Za-z0-9_-]{16}$');

  DateTime get _jetzt => _uhr().toUtc();

  Map<String, dynamic> _json(String name) =>
      jsonDecode(utf8.decode(_tresor.lesen(name)!)) as Map<String, dynamic>;

  static Uint8List _bytes(Object json) => utf8.encode(jsonEncode(json));

  static String _name(String code, String id) => 'chat/$code/$id';

  static String _neueId() => base64Url.encode(Tresor.zufall(12));

  int _naechsteNummer() {
    final alt = _tresor.lesen('postfach/nummer');
    final neu = (alt == null ? 0 : int.parse(utf8.decode(alt))) + 1;
    _tresor.schreiben('postfach/nummer', utf8.encode('$neu'));
    return neu;
  }

  // ---------------------------------------------------------------
  // Lesen
  // ---------------------------------------------------------------

  /// Der Chat ohne abgelaufene Nachrichten, auch wenn sie im Tresor noch
  /// nicht weggeräumt sind.
  List<Nachricht> chat(String code) => [
        for (final n in _chats[code] ?? const <Nachricht>[])
          if (!_abgelaufen(code, n)) n,
      ];

  int ungelesen(String code) => chat(code)
      .where((n) => !n.eigene && !n.gesehen && !n.istHinweis)
      .length;

  Duration rest(Nachricht n) => n.ablauf.difference(_jetzt);

  /// Alles, was der Server noch nicht bestätigt hat, in der Reihenfolge.
  List<Umschlag> get ausgang =>
      (_ausgang.values.toList()..sort((a, b) => a.nr.compareTo(b.nr)))
          .where((u) => u.ablauf.isAfter(_jetzt))
          .toList();

  /// Das Paket für den Server. Er erfährt nur die Restzeit.
  Map<String, dynamic> paket(Umschlag u) {
    final sekunden = u.ablauf.difference(_jetzt).inSeconds;
    return {
      'typ': 'nachricht',
      'an': u.an,
      'id': u.id,
      'art': u.art,
      'inhalt': u.inhalt,
      'frist': sekunden < 1 ? 1 : sekunden,
    };
  }

  /// Alle Geräte, die den Anhang dieser Sendung bekommen.
  List<String> empfaenger(Umschlag u) => [
        for (final v in _ausgang.values)
          if (v.nachricht == u.nachricht) v.an,
      ];

  /// An welche Geräte eine Sendung geht. Ein „/“ meint nur dieses eine.
  List<String> _geraete(String an) => [
        an,
        if (kontoVon(an) == an && krypto.sitzungDa(zweitesVon(an))) zweitesVon(an),
      ];

  Frist fristFuer(String code) {
    final wert = _tresor.lesen('frist/$code');
    if (wert == null) return Frist.stunden24;
    return Frist.values.asNameMap()[utf8.decode(wert)] ?? Frist.stunden24;
  }

  Future<void> fristSetzen(String code, Frist frist) => _tresor.transaktion(
        () async => _tresor.schreiben('frist/$code', utf8.encode(frist.name)),
      );

  // ---------------------------------------------------------------
  // Schreiben
  // ---------------------------------------------------------------

  // [an] sind die Empfänger. Bei einem Kontakt ist das nur er selbst, bei
  // einer Gruppe jedes Mitglied. Jeder bekommt einen eigenen Umschlag.

  /// Verschlüsselt einen Text, legt ihn in den Chat und in den Ausgang.
  /// [antwortAuf] ist die Nummer der Nachricht, auf die er antwortet.
  Future<List<Umschlag>> schreiben(
    String chat,
    List<String> an,
    String text, {
    String? antwortAuf,
  }) =>
      _schreiben(chat, an, text, _neueId(), null, antwortAuf);

  /// Dasselbe mit Bild.
  Future<List<Umschlag>> bildSchreiben(
    String chat,
    List<String> an,
    String text,
    SauberesBild bild, {
    String? antwortAuf,
  }) =>
      _anhangSchreiben(
        chat,
        an,
        text,
        BytesQuelle(bild.bytes),
        antwortAuf,
        (schluessel, stuecke) => Bild(
          schluessel: schluessel,
          stuecke: stuecke,
          groesse: bild.bytes.length,
          da: true,
          breite: bild.breite,
          hoehe: bild.hoehe,
        ),
      );

  /// Verschickt ein gesäubertes Video.
  Future<List<Umschlag>> videoSchreiben(
    String chat,
    List<String> an,
    String text,
    SauberesVideo video, {
    String? antwortAuf,
    void Function(double wert)? fortschritt,
  }) =>
      _anhangSchreiben(
        chat,
        an,
        text,
        video,
        antwortAuf,
        (schluessel, stuecke) => Videodatei(
          schluessel: schluessel,
          stuecke: stuecke,
          groesse: video.laenge,
          da: true,
          breite: video.breite,
          hoehe: video.hoehe,
          dauer: video.dauer,
        ),
        fortschritt,
      );

  /// Verschickt eine Aufnahme.
  Future<List<Umschlag>> tonSchreiben(
    String chat,
    List<String> an,
    Uint8List ton, {
    String? antwortAuf,
  }) =>
      _anhangSchreiben(
        chat,
        an,
        '',
        BytesQuelle(ton),
        antwortAuf,
        (schluessel, stuecke) => Aufnahme(
          schluessel: schluessel,
          stuecke: stuecke,
          groesse: ton.length,
          da: true,
          wellenform: Ton.wellenform(ton),
        ),
      );

  /// Verschickt einen Sticker aus der eigenen Sammlung.
  Future<List<Umschlag>> stickerSchreiben(
    String chat,
    List<String> an,
    SauberesBild bild, {
    String? antwortAuf,
  }) =>
      _anhangSchreiben(
        chat,
        an,
        '',
        BytesQuelle(bild.bytes),
        antwortAuf,
        (schluessel, stuecke) => Sticker(
          schluessel: schluessel,
          stuecke: stuecke,
          groesse: bild.bytes.length,
          da: true,
          breite: bild.breite,
          hoehe: bild.hoehe,
        ),
      );

  /// Verschickt ein geprüftes Dokument.
  Future<List<Umschlag>> dokumentSchreiben(
    String chat,
    List<String> an,
    SauberesDokument dokument, {
    String? antwortAuf,
  }) =>
      _anhangSchreiben(
        chat,
        an,
        '',
        BytesQuelle(dokument.bytes),
        antwortAuf,
        (schluessel, stuecke) => Dokument(
          schluessel: schluessel,
          stuecke: stuecke,
          groesse: dokument.bytes.length,
          da: true,
          name: dokument.name,
          format: dokument.art,
        ),
      );

  /// Der Inhalt bekommt eine eigene verschlüsselte Datei. Der Schlüssel dafür
  /// steht nur in der (verschlüsselten) Nachricht.
  Future<List<Umschlag>> _anhangSchreiben(
    String chat,
    List<String> an,
    String text,
    Quelle inhalt,
    String? antwortAuf,
    Anhang Function(Uint8List schluessel, int stuecke) bauen, [
    void Function(double wert)? fortschritt,
  ]) async {
    final id = _neueId();
    try {
      final abgelegt =
          await dateien.ablegenAus(chat, id, inhalt, fortschritt);
      return await _schreiben(
        chat,
        an,
        text,
        id,
        bauen(abgelegt.schluessel, abgelegt.stuecke),
        antwortAuf,
      );
    } catch (_) {
      dateien.loeschen(chat, id);
      rethrow;
    }
  }

  Future<List<Umschlag>> _schreiben(
    String chat,
    List<String> an,
    String eingabe,
    String id,
    Anhang? anhang,
    String? antwortAuf,
  ) async {
    final text = linksKuerzen(eingabe);
    final inGruppe = gruppen[chat] != null;
    // Wichtig: Was für eine Gruppe gedacht war, darf nie als normale Nachricht
    // bei jemandem landen, nur weil es die Gruppe gerade nicht mehr gibt.
    if (!inGruppe && (an.length != 1 || an.single != chat)) {
      throw const KryptoFehler('Diese Gruppe gibt es nicht mehr.');
    }
    final frist = fristFuer(chat);
    final jetzt = _jetzt;
    final ablauf = jetzt.add(frist.dauer);
    final nachLesen = frist == Frist.nachLesen ||
        anhang is Bild ||
        anhang is Videodatei;
    return _verschicken(
      chat,
      an,
      id,
      {
        'art': 'text',
        'id': id,
        'gruppe': ?(inGruppe ? chat : null),
        'text': anhang?.ersatz ?? text,
        // Alte Versionen zeigen den Ersatz, neue den Text zum Video.
        'dazu': ?(anhang is Videodatei && text.isNotEmpty ? text : null),
        'zeit': jetzt.millisecondsSinceEpoch,
        'frist': frist.dauer.inSeconds,
        'nachLesen': nachLesen,
        ...?anhang?.inNachricht(da: false),
        'antwort': ?antwortAuf,
      },
      ablauf,
      fuerChat: (nr) => Nachricht(
        id: id,
        nr: nr,
        eigene: true,
        text: text,
        zeit: jetzt,
        ablauf: ablauf,
        nachLesen: nachLesen,
        anhang: anhang,
        antwortAuf: antwortAuf,
        empfaenger:
            inGruppe ? {for (final code in an) code: Stand.wartet} : null,
      ),
      stuecke: anhang?.stuecke ?? 0,
      kopie: true,
    );
  }

  /// Wie eine eigene Nachricht mit einer anderen Löschfrist aussieht. Sie zählt
  /// ab jetzt, aber nie über 24 Stunden nach dem Absenden hinaus. Was noch
  /// nicht zugestellt ist, kann nur früher verschwinden, denn der Server hebt
  /// es nicht länger auf.
  Nachricht _mitFrist(Nachricht n, Frist frist) {
    // Der Anhang lädt noch hoch, und die Nachricht kommt erst danach. Die neue
    // Frist würde sie überholen.
    if (n.anhang != null && n.stand == Stand.wartet) return n;
    var ablauf = _jetzt.add(frist.dauer);
    for (final grenze in [
      n.zeit.add(Frist.laengste),
      if (n.stand != Stand.zugestellt) n.ablauf,
    ]) {
      if (ablauf.isAfter(grenze)) ablauf = grenze;
    }
    return n.mit(ablauf: ablauf, nachLesen: frist == Frist.nachLesen);
  }

  /// Würde diese Frist an der Nachricht etwas ändern?
  bool fristPasst(Nachricht n, Frist frist) {
    final neu = _mitFrist(n, frist);
    return neu.ablauf != n.ablauf || neu.nachLesen != n.nachLesen;
  }

  /// Ändert die Löschfrist eigener Nachrichten, hier und bei allen Empfängern.
  Future<List<Umschlag>> fristAendern(
    String chat,
    List<String> an,
    Set<String> ids,
    Frist frist,
  ) async {
    final neu = {
      for (final n in this.chat(chat))
        if (ids.contains(n.id) && n.eigene && fristPasst(n, frist))
          n.id: _mitFrist(n, frist),
    };
    if (neu.isEmpty) return const [];
    // Erst beim Speichern nachsehen: Inzwischen könnte eine gelöscht oder
    // zugestellt worden sein.
    List<Nachricht> nachrichten() => [
          for (final n in this.chat(chat))
            if (neu[n.id] case final x?)
              n.mit(ablauf: x.ablauf, nachLesen: x.nachLesen),
        ];
    List<Umschlag> wartende() => [
          for (final u in _ausgang.values)
            if (u.chat == chat)
              if (neu[u.nachricht] case final x?) u.mitAblauf(x.ablauf),
        ];
    final umschlaege = await _verschicken(
      chat,
      an,
      _neueId(),
      {
        'art': 'frist',
        'gruppe': ?(gruppen[chat] == null ? null : chat),
        // Ab dem Absenden, wie in der Nachricht selbst.
        'fristen': {
          for (final n in neu.values)
            n.id: n.ablauf.difference(n.zeit).inSeconds,
        },
        'nachLesen': frist == Frist.nachLesen,
      },
      _jetzt.add(Frist.laengste),
      kopie: true,
      mitspeichern: () {
        for (final n in nachrichten()) {
          _tresor.schreiben(_name(chat, n.id), _bytes(n.zuJson()));
        }
        for (final u in wartende()) {
          _tresor.schreiben('ausgang/${u.nr}', _bytes(u.zuJson()));
        }
      },
    );
    for (final u in wartende()) {
      _ausgang[u.nr] = u;
    }
    for (final n in nachrichten()) {
      _neuerCountdown(chat, n);
    }
    return umschlaege;
  }

  /// Bittet den Server, das noch nicht Abgeholte auch früher zu löschen.
  List<Map<String, dynamic>> kuerzungen(String chat, Set<String> ids) => [
        for (final n in this.chat(chat))
          if (n.eigene && ids.contains(n.id))
            for (final MapEntry(key: id, value: stand) in n.sendungen.entries)
              if (stand == Stand.angenommen)
                {'typ': 'kuerzen', 'id': id, 'frist': rest(n).inSeconds + 1},
      ];

  /// Leere Sendung, die nur eine neue Sitzung beginnt. Nötig, wenn der
  /// andere noch eine alte Sitzung benutzt, die wir nicht mehr haben.
  /// Nebenbei erfährt er, welches Profilbild und welchen Status wir von ihm
  /// haben. Nach einem Umzug ist es vielleicht veraltet, und er schickt es neu.
  Future<List<Umschlag>> neustart(String geraet) {
    final code = kontoVon(geraet);
    // Meinem anderen Gerät fehlt dann vielleicht noch mehr.
    if (code == krypto.code) return anAnderes({'art': 'stand_bitte'});
    return stillSchicken(code, geraet, {
      ...profilbilder.bestaetigung(code),
      'status': status.summe(code),
    });
  }

  /// Etwas, das in keinem Chat erscheint, zum Beispiel eine Mitgliederliste.
  Future<List<Umschlag>> stillSchicken(
    String chat,
    String an,
    Map<String, dynamic> inhalt, [
    Duration gilt = Frist.laengste,
  ]) =>
      _verschicken(chat, [an], _neueId(), inhalt, _jetzt.add(gilt));

  /// Schickt mein Profilbild oder meinen Status an einen Kontakt, wenn er es
  /// noch nicht hat.
  Future<List<Umschlag>> verteilen(Verteiler was, String an) async {
    if (!was.faellig(an)) return const [];
    final wert = was.von(Verteiler.ich);
    return _verschicken(
      an,
      [an],
      _neueId(),
      was.sendung(wert),
      _jetzt.add(Frist.laengste),
      mitspeichern: () => was.geschickt(an, wert),
    );
  }

  Future<List<Umschlag>> _verschicken(
    String chat,
    List<String> an,
    String id,
    Map<String, dynamic> inhalt,
    DateTime ablauf, {
    Nachricht Function(int nr)? fuerChat,
    void Function()? mitspeichern,
    int stuecke = 0,
    bool kopie = false, // Mein anderes Gerät soll es auch haben.
  }) async {
    final umschlaege = <Umschlag>[];
    Nachricht? nachricht;
    final ich = krypto.anderesGeraet;
    final geraete = [
      for (final code in an) ..._geraete(code),
      // Meines zuletzt: Dann hat der Server alle anderen schon.
      if (kopie && zuZweit && krypto.sitzungDa(ich)) ich,
    ];
    final fuerMich =
        kopie ? {'art': 'kopie', 'chat': chat, 'an': an, 'inhalt': inhalt} : null;
    await krypto.verschluesseln(geraete, inhalt, fuerMich: fuerMich,
        speichern: (code, art, geheim) {
      final u = Umschlag(
        _naechsteNummer(),
        code,
        code == chat ? id : '$id.$code',
        art,
        base64Encode(geheim),
        ablauf,
        stuecke: stuecke,
        chat: chat,
      );
      _tresor.schreiben('ausgang/${u.nr}', _bytes(u.zuJson()));
      umschlaege.add(u);
      mitspeichern?.call();
      if (nachricht != null || fuerChat == null) return;
      final n = nachricht = fuerChat(u.nr);
      _tresor.schreiben(_name(chat, id), _bytes(n.zuJson()));
    });
    // Erst jetzt ist alles sicher gespeichert.
    for (final u in umschlaege) {
      _ausgang[u.nr] = u;
    }
    if (nachricht case final n?) _merken(chat, n);
    return umschlaege;
  }

  /// Rückmeldung vom Server zu einer eigenen Sendung. Gibt die Nachricht
  /// zurück, wenn sich dadurch an ihr etwas geändert hat.
  Future<Nachricht?> rueckmeldung(String id, Stand stand) async {
    final nummern = [
      for (final u in _ausgang.values)
        if (u.id == id) u.nr,
    ];
    final teile = id.split('.');
    final geraet = teile.elementAtOrNull(1);
    final (chat, alt) = _finden(teile.first) ?? (null, null);
    final Nachricht? neu;
    if (geraet != null && kontoVon(geraet) == krypto.code) {
      neu = null; // nur die Kopie für mich selbst
    } else if (geraet != null &&
        kontoVon(geraet) != geraet &&
        stand != Stand.zugestellt) {
      neu = null; // Was der Server angenommen hat, sagt das erste Gerät.
    } else {
      final konto = geraet == null ? null : kontoVon(geraet);
      neu = alt?.mitStandBei(alt.empfaenger == null ? null : konto, stand);
      if (alt == null && nummern.isEmpty && zuZweit && stand == Stand.zugestellt) {
        if (_voraus.length > 500) _voraus.clear();
        _voraus.add([teile.first, ?konto].join('.'));
      }
    }
    if (nummern.isEmpty && neu == null) return null;
    await _tresor.transaktion(() async {
      for (final nr in nummern) {
        _tresor.schreiben('ausgang/$nr', null);
      }
      // Könnte inzwischen gelöscht sein. Dann nicht wieder anlegen!
      if (neu != null && _tresor.lesen(_name(chat!, neu.id)) != null) {
        _tresor.schreiben(_name(chat, neu.id), _bytes(neu.zuJson()));
      }
    });
    nummern.forEach(_ausgang.remove);
    if (neu != null) _ersetzen(chat!, neu);
    return neu;
  }

  /// Der Server sagt, welche meiner Nachrichten noch bei ihm warten.
  /// Alle anderen, die er schon hatte, sind also angekommen.
  Future<void> wartendAbgleichen(Set<String> wartend) async {
    final angenommen = [
      for (final liste in _chats.values)
        for (final n in liste)
          if (n.eigene)
            for (final MapEntry(key: id, value: stand) in n.sendungen.entries)
              if (stand == Stand.angenommen) id,
    ];
    for (final id in angenommen) {
      if (!wartend.contains(id)) await rueckmeldung(id, Stand.zugestellt);
    }
  }

  // ---------------------------------------------------------------
  // Empfangen
  // ---------------------------------------------------------------

  /// Entschlüsselt, prüft und speichert. Wirft [KryptoFehler], wenn die
  /// Sendung ungültig ist, und [SchonVerarbeitet], wenn sie doppelt kommt.
  /// Der letzte Wert sagt, in welchen Chat oder zu welcher Gruppe sie gehört.
  /// [geraet] ist das Gerät, von dem sie kommt.
  Future<(Eingang, Nachricht?, String)> empfangen(
    String geraet,
    int art,
    Uint8List bytes, {
    required bool istKontakt,
  }) async {
    final von = kontoVon(geraet);
    final weg = <String>[];
    final geaendert = <Nachricht>[];
    final nochmal = <String>{};
    void Function()? danach;
    final (eingang, neu, chat) =
        await krypto.entschluesseln(geraet, art, bytes, (inhalt) {
      if (von == krypto.code) {
        danach = _vomAnderen(geraet, inhalt);
        return (
          inhalt['art'] == 'stand' ? Eingang.stand : Eingang.eigenes,
          null,
          von,
        );
      }
      final gruppe = inhalt['gruppe'];
      switch (inhalt['art']) {
        case 'gruppe':
          final alt = gruppen[gruppe as String];
          if (!gruppen.empfangen(von, inhalt, istKontakt: istKontakt)) {
            return (Eingang.unerlaubt, null, von);
          }
          final hinweis = alt?.beigetreten ?? false
              ? _gruppeUmbenannt(alt!, gruppen[alt.id]!)
              : null;
          return (Eingang.gruppe, hinweis, alt?.id ?? von);
        case 'gruppe_bitte':
          return (Eingang.gruppenBitte, null, gruppe as String);
      }
      final chat = gruppen.ort(von, gruppe, istKontakt: istKontakt);
      if (chat == null) return (Eingang.unerlaubt, null, von);
      switch (inhalt['art']) {
        case 'text':
          var neu = _pruefen(inhalt, chat == von ? null : von);
          if (neu == null) return (Eingang.abgelaufen, null, chat);
          if (neu.anhang != null && geraet != von) neu = neu.mit(quelle: geraet);
          neu = _vorabGelesen(chat, neu);
          if (neu == null) return (Eingang.schonDa, null, chat);
          final name = _name(chat, neu.id);
          // Nummer schon vergeben? Dann nichts überschreiben.
          if (_tresor.lesen(name) != null) return (Eingang.schonDa, null, chat);
          _tresor.schreiben(name, _bytes(neu.zuJson()));
          return (Eingang.nachricht, neu, chat);
        case 'gelesen':
          // Der andere hat gelesen: auch hier löschen, in einer Gruppe erst,
          // wenn alle gelesen haben. Das gilt nur für meine eigenen
          // Nachrichten an IHN mit „nach dem Lesen“.
          for (final id in (inhalt['ids'] as List).cast<String>()) {
            final n = _chats[chat]?.where((n) => n.id == id).firstOrNull;
            if (n == null || !n.eigene || !n.nachLesen) continue;
            final rest = {...?n.empfaenger};
            if (n.empfaenger != null && rest.remove(von) == null) continue;
            if (rest.values.every((stand) => stand == Stand.abgelehnt)) {
              _tresor.schreiben(_name(chat, id), null);
              weg.add(id);
            } else {
              final neu = n.mit(empfaenger: rest);
              _tresor.schreiben(_name(chat, id), _bytes(neu.zuJson()));
              geaendert.add(neu);
            }
          }
          return (Eingang.lesebestaetigung, null, chat);
        case 'frist':
          final fristen = inhalt['fristen'] as Map<String, dynamic>;
          for (final MapEntry(key: id, value: sekunden) in fristen.entries) {
            final n = nachricht(chat, id);
            // Nur, wer sie geschrieben hat. Nach dem Lesen läuft der Countdown
            // schon, daran ändert niemand mehr etwas.
            if (n == null || n.eigene || n.istHinweis) continue;
            if ((n.von ?? chat) != von || n.nachLesen && n.gesehen) continue;
            final nachLesen = inhalt['nachLesen'] == true;
            final neu = n.mit(
              ablauf: n.zeit.add(_dauer(sekunden)),
              nachLesen: nachLesen,
              gesehen: n.gesehen && !nachLesen,
            );
            if (neu.ablauf.isAfter(_jetzt)) {
              _tresor.schreiben(_name(chat, id), _bytes(neu.zuJson()));
              geaendert.add(neu);
              if (n.gesehen && nachLesen) nochmal.add(id);
            } else {
              _tresor.schreiben(_name(chat, id), null);
              weg.add(id);
            }
          }
          return (Eingang.frist, null, chat);
        // Nur von einem Kontakt direkt, nie über eine Gruppe.
        case 'profilbild' when chat == von:
          profilbilder.empfangen(von, inhalt);
          return (Eingang.profilbild, null, chat);
        case 'profilbild_ok' when chat == von:
          profilbilder.bestaetigt(von, inhalt['summe'] as String);
          if (inhalt['status'] case final String summe) {
            status.bestaetigt(von, summe);
          }
          return (Eingang.sonstiges, null, chat);
        case 'status' when chat == von:
          status.empfangen(von, inhalt);
          return (Eingang.status, null, chat);
        case 'status_ok' when chat == von:
          status.bestaetigt(von, inhalt['summe'] as String);
          return (Eingang.sonstiges, null, chat);
        case 'anruf' when chat == von:
          danach = () => anruf?.call(geraet, inhalt);
          return (Eingang.sonstiges, _verpassterAnruf(von, inhalt), chat);
        default:
          return (Eingang.sonstiges, null, chat);
      }
    });
    danach?.call();
    _chats[chat]?.removeWhere((n) => weg.contains(n.id));
    for (final id in weg) {
      dateien.loeschen(chat, id);
    }
    for (final n in geaendert) {
      eingang == Eingang.frist ? _neuerCountdown(chat, n) : _ersetzen(chat, n);
    }
    _nochmal.addAll(nochmal);
    if (neu != null) {
      _merken(chat, neu);
      final liste = _chats[chat]!;
      if (liste.length > _maxProChat) await _loeschen(chat, [liste.first]);
    }
    return (eingang, neu, chat);
  }

  /// Prüft, was der Absender über seinen Anhang behauptet.
  static Anhang? _anhangPruefen(Map<String, dynamic> inhalt) {
    final a = Anhang.ausNachricht(inhalt);
    if (a == null) return null;
    final passt = a.schluessel.length == 32 &&
        a.stuecke >= 1 &&
        a.stuecke <=
            (a is Videodatei ? Dateien.maxStuecke : Dateien.maxOhneVideo) &&
        a.groesse > (a.stuecke - 1) * Dateien.inhaltProStueck &&
        a.groesse <= a.stuecke * Dateien.inhaltProStueck &&
        !a.da && // Das kann der Absender nicht wissen.
        switch (a) {
          Bild() => a.breite >= 1 &&
              a.breite <= 30000 &&
              a.hoehe >= 1 &&
              a.hoehe <= 30000,
          Videodatei() => a.breite >= 1 &&
              a.breite <= 30000 &&
              a.hoehe >= 1 &&
              a.hoehe <= 30000 &&
              !a.dauer.isNegative &&
              a.dauer <= Film.laengstens,
          Aufnahme() => a.groesse.isEven &&
              Ton.dauer(a.groesse) <= Ton.laengstens &&
              a.wellenform.length == Ton.balken,
          Sticker() => a.groesse <= Sticker.hoechstens &&
              a.breite >= 1 &&
              a.breite <= Sticker.kante &&
              a.hoehe >= 1 &&
              a.hoehe <= Sticker.kante,
          Dokument() => a.groesse <= SauberesDokument.hoechstens &&
              a.name == SauberesDokument.dateiname(a.name, a.format),
        };
    if (!passt) throw const FormatException('anhang');
    return a;
  }

  /// Nie länger als 24 Stunden, egal was der Absender behauptet.
  static Duration _dauer(Object? sekunden) =>
      Duration(seconds: (sekunden as int).clamp(1, Frist.laengste.inSeconds));

  /// Prüft die Angaben des Absenders. null = schon abgelaufen.
  Nachricht? _pruefen(Map<String, dynamic> inhalt, String? von) {
    final id = inhalt['id'] as String;
    if (!_idMuster.hasMatch(id)) throw const FormatException('id');
    final jetzt = _jetzt;
    final gesendet = DateTime.fromMillisecondsSinceEpoch(
      inhalt['zeit'] as int,
      isUtc: true,
    );
    // Geht die Uhr des Absenders vor, zählt unsere.
    final zeit = gesendet.isAfter(jetzt) ? jetzt : gesendet;
    final ablauf = zeit.add(_dauer(inhalt['frist']));
    if (!ablauf.isAfter(jetzt)) return null;
    final text = inhalt['text'] as String;
    final anhang = _anhangPruefen(inhalt);
    final antwort = inhalt['antwort'] as String?;
    if (antwort != null && !_idMuster.hasMatch(antwort)) {
      throw const FormatException('antwort');
    }
    return Nachricht(
      id: id,
      nr: _naechsteNummer(),
      eigene: false,
      text: anhang?.ersatz == null ? text : inhalt['dazu'] as String? ?? '',
      zeit: zeit,
      ablauf: ablauf,
      nachLesen: inhalt['nachLesen'] == true,
      anhang: anhang,
      antwortAuf: antwort,
      von: von,
    );
  }

  /// Alle Anhänge, die noch (weiter) heruntergeladen werden müssen.
  List<(String, Nachricht)> get fehlendeAnhaenge => [
        for (final code in _chats.keys)
          for (final n in chat(code))
            if (n.anhang != null && !n.anhang!.da) (code, n),
      ];

  /// null, wenn sie gelöscht oder abgelaufen ist.
  Nachricht? nachricht(String code, String id) =>
      chat(code).where((n) => n.id == id).firstOrNull;

  /// Der Anhang ist vollständig heruntergeladen und geprüft.
  Future<void> anhangIstDa(String code, String id) async {
    await _tresor.transaktion(() async {
      final n = nachricht(code, id);
      if (n?.anhang == null || _tresor.lesen(_name(code, id)) == null) return;
      final neu = n!.mit(anhang: n.anhang!.alsDa());
      _tresor.schreiben(_name(code, id), _bytes(neu.zuJson()));
    });
    final n = nachricht(code, id);
    if (n?.anhang != null) _ersetzen(code, n!.mit(anhang: n.anhang!.alsDa()));
  }

  /// Der Anhang ist nicht zu bekommen: Nachricht weg, dafür ein Hinweis.
  Future<void> anhangVerwerfen(String code, String id, String grund) async {
    final n = nachricht(code, id);
    if (n == null) return;
    await _loeschen(code, [n]);
    hinweis(code, grund);
  }

  /// Merkt sich, dass Nachrichten angezeigt wurden. Bei „nach dem Lesen“
  /// startet der Countdown, und der Absender bekommt eine (ebenfalls
  /// verschlüsselte) Bestätigung, damit er seine Kopie löscht.
  Future<List<Umschlag>> gesehen(String chat, Set<String> ids) async {
    final neue = _alsGesehen(chat, ids);
    if (neue.isEmpty) return const [];
    await _tresor.transaktion(() async {
      for (final n in neue) {
        final name = _name(chat, n.id);
        if (_tresor.lesen(name) != null) _tresor.schreiben(name, _bytes(n.zuJson()));
      }
    });
    for (final n in neue) {
      _ersetzen(chat, n);
    }
    final bestaetigen = <String, List<String>>{};
    for (final n in neue) {
      if (n.nachLesen) bestaetigen.putIfAbsent(n.von ?? chat, () => []).add(n.id);
    }
    return [
      for (final MapEntry(key: an, value: ids) in bestaetigen.entries)
        ...await stillSchicken(chat, an, {
          'art': 'gelesen',
          'gruppe': ?(an == chat ? null : chat),
          // Mehr als 100 auf einmal passen nicht in eine Sendung. Der Rest
          // verschwindet beim Absender dann spätestens nach 24 Stunden.
          'ids': ids.take(100).toList(),
        }),
      if (zuZweit && krypto.sitzungDa(krypto.anderesGeraet))
        ...await anAnderes({
          'art': 'gesehen',
          'chat': chat,
          'zeit': _jetzt.millisecondsSinceEpoch,
          'ids': [for (final n in neue.take(300)) n.id],
        }),
    ];
  }

  /// So sehen diese Nachrichten aus, wenn sie als gelesen gelten.
  List<Nachricht> _alsGesehen(String chat, Set<String> ids, [DateTime? wann]) => [
        for (final n in this.chat(chat))
          if (ids.contains(n.id) && !n.eigene && !n.gesehen && !n.istHinweis)
            _gelesen(n, wann ?? _jetzt),
      ];

  static Nachricht _gelesen(Nachricht n, DateTime wann) {
    DateTime bis() {
      final ende = wann.add(switch (n.anhang) {
        null || Sticker() || Dokument() => Frist.nachlesezeit,
        Bild() => Frist.bildzeit,
        final Videodatei v => Frist.videozeit + v.dauer,
        // Eine Aufnahme muss man auch zu Ende hören können.
        final Aufnahme a => Frist.nachlesezeit + Ton.dauer(a.groesse),
      });
      return ende.isBefore(n.ablauf) ? ende : n.ablauf;
    }

    return n.mit(gesehen: true, ablauf: n.nachLesen ? bis() : n.ablauf);
  }

  // Schon gelesen, und jetzt will der Absender „nach dem Lesen“.
  final _nochmal = <String>{};

  /// Die gelten als eben gelesen: Der Countdown läuft, und der Absender bekommt
  /// die Bestätigung.
  Future<List<Umschlag>> nochmalGesehen(String chat) {
    final ids = {..._nochmal};
    _nochmal.clear();
    return gesehen(chat, ids);
  }

  /// Zeigt eine Zeile, die nur im Arbeitsspeicher steht.
  void hinweis(String code, String text) {
    final liste = _chats.putIfAbsent(code, () => []);
    // Denselben Hinweis nicht hundertmal untereinander zeigen.
    final letzte = liste.lastOrNull;
    if (letzte != null && letzte.istHinweis && letzte.text == text) return;
    _merken(code, _hinweis(liste.lastOrNull?.nr ?? 0, text));
  }

  Nachricht _hinweis(int nr, String text) {
    final jetzt = _jetzt;
    return Nachricht(
      id: _neueId(),
      nr: nr,
      eigene: false,
      text: text,
      zeit: jetzt,
      ablauf: jetzt.add(Frist.laengste),
      istHinweis: true,
    );
  }

  /// Heißt ein Kontakt plötzlich anders, steht das 24 Stunden lang im Chat,
  /// auch nach einem Neustart. So kann sich niemand unbemerkt als jemand
  /// anderer ausgeben.
  Future<void> nameMerken(String code, String name) async {
    final bytes = _tresor.lesen('name/$code');
    final alt = bytes == null ? null : utf8.decode(bytes);
    if (alt == name) return;
    final hinweis = await _tresor.transaktion(() async {
      _tresor.schreiben('name/$code', utf8.encode(name));
      if (alt == null) return null;
      return _hinweisSpeichern(code, tr('{1} heißt jetzt {2}.', [alt, name]));
    });
    if (hinweis != null) _merken(code, hinweis);
  }

  /// Ändert (als Chef) eine Gruppe. null, wenn es sie nicht mehr gibt.
  Future<Gruppe?> gruppeAendern(String id, Gruppe Function(Gruppe alt) wie) async {
    Nachricht? hinweis;
    final neu = await gruppen.aendern(id, (alt) {
      final neu = wie(alt);
      hinweis = _gruppeUmbenannt(alt, neu);
      return neu;
    });
    if (hinweis != null) _merken(id, hinweis!);
    return neu;
  }

  // Die folgenden zwei nur in einer Transaktion des Tresors.

  /// Bekommt alles, was Kontakte zu einem Anruf schicken: Gerät, Inhalt.
  void Function(String geraet, Map<String, dynamic> inhalt)? anruf;

  Nachricht? _verpassterAnruf(String von, Map<String, dynamic> inhalt) {
    final wann = inhalt['verpasst'];
    if (inhalt['was'] != 'ende' || wann is! int) return null;
    // Stimmt die Uhr dort nicht, gilt meine.
    final jetzt = _jetzt.toLocal();
    final her = Duration(milliseconds: jetzt.millisecondsSinceEpoch - wann);
    final um =
        her.isNegative || her > Frist.laengste ? jetzt : jetzt.subtract(her);
    String zwei(int zahl) => '$zahl'.padLeft(2, '0');
    return _hinweisSpeichern(
      von,
      tr('{1} um {2}:{3} Uhr', [tr(Nachricht.verpasst), zwei(um.hour), zwei(um.minute)]),
    );
  }

  Nachricht? _gruppeUmbenannt(Gruppe alt, Gruppe neu) => alt.name == neu.name
      ? null
      : _hinweisSpeichern(alt.id, tr('„{1}“ heißt jetzt „{2}“.', [alt.name, neu.name]));

  Nachricht _hinweisSpeichern(String chat, String text) {
    final h = _hinweis(_naechsteNummer(), text);
    _tresor.schreiben(_name(chat, h.id), _bytes(h.zuJson()));
    return h;
  }

  // ---------------------------------------------------------------
  // Löschen
  // ---------------------------------------------------------------

  /// Löscht alles Abgelaufene endgültig. true, wenn etwas weg ist.
  Future<bool> aufraeumen() async {
    var geaendert = false;
    for (final code in _chats.keys.toList()) {
      final alt = [
        for (final n in _chats[code] ?? const <Nachricht>[])
          if (_abgelaufen(code, n)) n,
      ];
      if (alt.isEmpty) continue;
      await _loeschen(code, alt);
      geaendert = true;
    }
    final post = [
      for (final u in _ausgang.values)
        if (!u.ablauf.isAfter(_jetzt)) u.nr,
    ];
    if (post.isNotEmpty) {
      await _tresor.transaktion(() async {
        for (final nr in post) {
          _tresor.schreiben('ausgang/$nr', null);
        }
      });
      post.forEach(_ausgang.remove);
    }
    await _vorabAufraeumen();
    return geaendert;
  }

  /// Chat verlassen: Gelesenes mit „nach dem Lesen“ sofort löschen.
  Future<void> chatVerlassen(String code) => _loeschen(code, [
        for (final n in _chats[code] ?? const <Nachricht>[])
          if (!n.eigene && n.nachLesen && n.gesehen) n,
      ]);

  /// Ein Bild wieder geschlossen: sofort löschen, nicht erst nach Ablauf.
  Future<void> bildGeschlossen(String code, String id) => _loeschen(code, [
        for (final n in _chats[code] ?? const <Nachricht>[])
          if (n.id == id && !n.eigene && n.gesehen && n.anhang is Bild) n,
      ]);

  Future<void> kontaktVergessen(String code) async {
    await _chatVergessen(code, [
      'name/$code',
      for (final was in geteilt) ...was.eintraege(code),
    ]);
    // In einer gemeinsamen Gruppe brauchen wir seinen Schlüssel noch.
    if (gruppen.gemeinsame(code) == null) await krypto.kontaktVergessen(code);
  }

  Future<void> gruppeVergessen(String id) => _chatVergessen(id, ['gruppe/$id']);

  /// Löscht einen Chat und alles, was dazu noch im Ausgang liegt.
  Future<void> _chatVergessen(String chat, List<String> eintraege) async {
    final post = [
      for (final u in _ausgang.values)
        if (u.chat == chat) u.nr,
    ];
    final namen = [
      ..._tresor.namen('chat/$chat/'),
      ..._tresor.namen('gelesen/$chat/'),
      for (final nr in post) 'ausgang/$nr',
      for (final name in ['frist/$chat', ...eintraege])
        if (_tresor.lesen(name) != null) name,
    ];
    await _tresor.transaktion(() async {
      for (final name in namen) {
        _tresor.schreiben(name, null);
      }
    });
    for (final n in _chats.remove(chat) ?? const <Nachricht>[]) {
      _spaetestens.remove(_name(chat, n.id));
      if (n.anhang != null) dateien.loeschen(chat, n.id);
    }
    post.forEach(_ausgang.remove);
  }

  Future<void> _loeschen(String code, List<Nachricht> weg) async {
    if (weg.isEmpty) return;
    await _tresor.transaktion(() async {
      for (final n in weg) {
        _tresor.schreiben(_name(code, n.id), null);
      }
    });
    final ids = {for (final n in weg) n.id};
    _chats[code]?.removeWhere((n) => ids.contains(n.id));
    for (final n in weg) {
      _spaetestens.remove(_name(code, n.id));
      if (n.anhang != null) dateien.loeschen(code, n.id);
    }
  }

  // ---------------------------------------------------------------
  // Liste im Arbeitsspeicher
  // ---------------------------------------------------------------

  void _merken(String code, Nachricht n) {
    final liste = _chats.putIfAbsent(code, () => [])..add(n);
    if (zuZweit) _ordnen(liste);
    _countdown(code, n);
  }

  /// Normal zählt, was zuerst da war. Mit zwei Geräten geht das nicht: War
  /// eines länger aus, kommt erst alles von mir und dann alles von den anderen.
  /// Darum zählt dort, wann es geschrieben wurde.
  void _ordnen(List<Nachricht> liste) {
    final nachZeit = zuZweit;
    liste.sort((a, b) {
      final zeit = nachZeit ? a.zeit.compareTo(b.zeit) : 0;
      return zeit != 0 ? zeit : a.nr.compareTo(b.nr);
    });
  }

  void _ersetzen(String code, Nachricht n) {
    final liste = _chats[code];
    final stelle = liste?.indexWhere((alt) => alt.id == n.id) ?? -1;
    if (stelle < 0) return; // inzwischen gelöscht
    liste![stelle] = n;
    _countdown(code, n);
  }

  /// Nur hier darf es auch länger werden: Der Absender hat die Frist geändert.
  void _neuerCountdown(String code, Nachricht n) {
    _spaetestens.remove(_name(code, n.id));
    _ersetzen(code, n);
  }

  void _countdown(String code, Nachricht n) {
    var rest = n.ablauf.difference(_jetzt);
    if (rest > Frist.laengste) rest = Frist.laengste;
    final neu = _stoppuhr.elapsed + rest;
    final name = _name(code, n.id);
    final alt = _spaetestens[name];
    // Von selbst darf ein Countdown nur kürzer werden, nie länger.
    if (alt == null || neu < alt) _spaetestens[name] = neu;
  }

  bool _abgelaufen(String code, Nachricht n) =>
      !n.ablauf.isAfter(_jetzt) ||
      _stoppuhr.elapsed >= (_spaetestens[_name(code, n.id)] ?? Duration.zero);

  (String, Nachricht)? _finden(String id) {
    for (final e in _chats.entries) {
      for (final n in e.value) {
        if (n.id == id) return (e.key, n);
      }
    }
    return null;
  }
}
