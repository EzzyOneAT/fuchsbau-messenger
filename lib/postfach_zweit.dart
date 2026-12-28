part of 'postfach.dart';

/// Alles, was nur zwischen meinen zwei Geräten hin- und hergeht. Es kommt hier
/// erst an, wenn es mit MEINEM Schlüssel verschlüsselt war.
extension ZweitesGeraet on Postfach {
  static const _gekoppelt = 'geraet/gekoppelt';
  static const _zuletzt = 'geraet/zuletzt';

  /// So lange kann nichts verloren gehen, denn der Server hebt alles 24 Stunden
  /// auf. Danach fragt ein Gerät das andere nach dem neuesten Stand.
  static const _luecke = Duration(hours: 20);

  /// Habe ich zwei Geräte? Das weiß mein erstes Gerät nur von mir selbst, weil
  /// ich dort gekoppelt habe. Dem Server glaubt es das nicht.
  bool get zuZweit => krypto.istZweites || _tresor.lesen(_gekoppelt) != null;

  /// Gekoppelt, aber die Chats sind noch nicht drüben.
  bool get frischGekoppelt => _tresor.lesen(_gekoppelt)?.first == 0;

  /// 0 = eben gekoppelt, 1 = alles ist drüben, null = kein zweites Gerät mehr.
  Future<void> gekoppeltSetzen(int? wert) => _tresor.transaktion(() async {
        _tresor.schreiben(
          _gekoppelt,
          wert == null ? null : Uint8List.fromList([wert]),
        );
        if (wert != 1) krypto.sitzungVergessen(krypto.anderesGeraet);
      });

  /// Merkt sich, dass wir gerade verbunden sind. true = wir waren so lange
  /// weg, dass uns etwas entgangen sein kann.
  Future<bool> dabeiMerken() async {
    if (!zuZweit) return false;
    final bytes = _tresor.lesen(_zuletzt);
    final alt = bytes == null
        ? _jetzt
        : DateTime.fromMillisecondsSinceEpoch(int.parse(utf8.decode(bytes)));
    final weg = _jetzt.difference(alt).abs();
    // Nicht jede Sekunde speichern.
    if (bytes == null || weg > const Duration(hours: 1)) {
      await _tresor.transaktion(() async => _tresor.schreiben(
          _zuletzt, utf8.encode('${_jetzt.millisecondsSinceEpoch}')));
    }
    return weg > _luecke;
  }

  /// Schickt etwas an mein anderes Gerät.
  Future<List<Umschlag>> anAnderes(Map<String, dynamic> inhalt) =>
      stillSchicken(krypto.code, krypto.anderesGeraet, inhalt);

  /// Die Chats der letzten 24 Stunden, für ein eben gekoppeltes Gerät.
  Future<List<Umschlag>> allesHinueber() async {
    final umschlaege = <Umschlag>[];
    final texte = <List<Object>>[];
    var platz = Abgleich.maxLaenge;

    Future<void> texteSchicken() async {
      if (texte.isEmpty) return;
      umschlaege.addAll(await anAnderes({'art': 'altes', 'liste': [...texte]}));
      texte.clear();
      platz = Abgleich.maxLaenge;
    }

    for (final ort in _chats.keys.toList()) {
      for (final n in chat(ort)) {
        final unterwegs = n.eigene &&
            (n.stand == Stand.wartet || n.stand == Stand.abgelehnt);
        final vorbei = !n.eigene && n.nachLesen && n.gesehen;
        if (n.istHinweis || unterwegs || vorbei || n.anhang?.da == false) continue;
        final eintrag = [ort, n.zuJson()];
        if (n.anhang case final anhang?) {
          // Die Datei ist schon verschlüsselt. Sie wird so, wie sie ist, noch
          // einmal hochgeladen, aber nur für mein anderes Gerät.
          umschlaege.addAll(await _verschicken(
            ort,
            [krypto.anderesGeraet],
            n.id,
            {'art': 'altes', 'liste': [eintrag]},
            n.ablauf,
            stuecke: anhang.stuecke,
          ));
          continue;
        }
        final laenge = utf8.encode(jsonEncode(eintrag)).length + 1;
        if (laenge > platz) await texteSchicken();
        texte.add(eintrag);
        platz -= laenge;
      }
    }
    await texteSchicken();
    return umschlaege;
  }

  // ---------------------------------------------------------------
  // Empfangen. Läuft in der Transaktion, in der entschlüsselt wird.
  // ---------------------------------------------------------------

  /// Gibt zurück, was danach im Arbeitsspeicher zu tun ist.
  void Function() _vomAnderen(String geraet, Map<String, dynamic> inhalt) {
    switch (inhalt['art']) {
      case 'kopie':
        final ort = inhalt['chat'] as String;
        final an = (inhalt['an'] as List).cast<String>();
        final was = inhalt['inhalt'] as Map<String, dynamic>;
        return was['art'] == 'frist'
            ? _fristUebernehmen(ort, was)
            : _einlegen(geraet, [?_kopie(ort, an, was)]);
      case 'altes':
        return _einlegen(geraet, [
          for (final eintrag in (inhalt['liste'] as List).cast<List<dynamic>>())
            (eintrag[0] as String, _altes(eintrag[1] as Map<String, dynamic>)),
        ]);
      case 'gesehen':
        return _dortGesehen(
          inhalt['chat'] as String,
          Set<String>.from(inhalt['ids'] as List),
        );
      case 'stand':
        final weg = abgleich.uebernehmen(inhalt['daten'] as Map<String, dynamic>);
        return () => aufgeloest.addAll(weg);
      case 'stand_bitte':
        return () => gebeten = true;
      default:
        return () {}; // von einer neueren Version
    }
  }

  /// Etwas, das ich gerade am anderen Gerät geschrieben habe.
  (String, Nachricht)? _kopie(
    String ort,
    List<String> an,
    Map<String, dynamic> inhalt,
  ) {
    final n = _pruefen(inhalt, null);
    if (n == null) return null;
    final inGruppe = inhalt['gruppe'] != null;
    if (_voraus.remove(n.id)) _voraus.add('${n.id}.$ort');
    final staende = {
      for (final code in an)
        code: _voraus.remove('${n.id}.$code') ? Stand.zugestellt : Stand.angenommen,
    };
    return (
      ort,
      Nachricht(
        id: n.id,
        nr: n.nr,
        eigene: true,
        text: n.text,
        zeit: n.zeit,
        ablauf: n.ablauf,
        nachLesen: n.nachLesen,
        anhang: n.anhang,
        antwortAuf: n.antwortAuf,
        empfaenger: inGruppe ? staende : null,
        stand: staende.values.contains(Stand.angenommen)
            ? Stand.angenommen
            : Stand.zugestellt,
      ),
    );
  }

  Nachricht _altes(Map<String, dynamic> json) {
    final n = Nachricht.ausJson({...json, 'nr': _naechsteNummer()});
    if (!Postfach._idMuster.hasMatch(n.id)) throw const FormatException('id');
    final spaetestens = _jetzt.add(Frist.laengste);
    return n.mit(
      ablauf: n.ablauf.isAfter(spaetestens) ? spaetestens : n.ablauf,
      anhang: n.anhang?.fehlend(),
    );
  }

  void Function() _einlegen(String geraet, List<(String, Nachricht)> liste) {
    final neue = <(String, Nachricht)>[];
    for (final (ort, roh) in liste) {
      if (ort.contains('/')) throw const FormatException('chat');
      final name = Postfach._name(ort, roh.id);
      if (_tresor.lesen(name) != null || !roh.ablauf.isAfter(_jetzt)) continue;
      // Den Anhang dazu hat mein anderes Gerät hochgeladen.
      final n = roh.anhang == null ? roh : roh.mit(quelle: geraet);
      _tresor.schreiben(name, Postfach._bytes(n.zuJson()));
      neue.add((ort, n));
    }
    return () {
      for (final (ort, n) in neue) {
        _merken(ort, n);
        // Was ich dort früher geschrieben habe, steht auch hier weiter oben.
        _chats[ort]!.sort((a, b) {
          final zeit = a.zeit.compareTo(b.zeit);
          return zeit != 0 ? zeit : a.nr.compareTo(b.nr);
        });
      }
    };
  }

  void Function() _fristUebernehmen(String ort, Map<String, dynamic> inhalt) {
    final neue = [
      for (final MapEntry(key: id, value: sekunden)
          in (inhalt['fristen'] as Map<String, dynamic>).entries)
        if (nachricht(ort, id) case final n? when n.eigene)
          n.mit(
            ablauf: n.zeit.add(Postfach._dauer(sekunden)),
            nachLesen: inhalt['nachLesen'] == true,
          ),
    ];
    for (final n in neue) {
      _tresor.schreiben(Postfach._name(ort, n.id), Postfach._bytes(n.zuJson()));
    }
    return () {
      for (final n in neue) {
        _neuerCountdown(ort, n);
      }
    };
  }

  /// Am anderen Gerät gelesen: Hier zählt es nicht mehr als neu, und der
  /// Countdown läuft auch hier. Ein Bild verschwindet sofort.
  void Function() _dortGesehen(String ort, Set<String> ids) {
    final neue = _alsGesehen(ort, ids);
    final bilder = {for (final n in neue) if (n.anhang is Bild) n.id};
    for (final n in neue) {
      _tresor.schreiben(
        Postfach._name(ort, n.id),
        bilder.contains(n.id) ? null : Postfach._bytes(n.zuJson()),
      );
    }
    return () {
      for (final n in neue) {
        _ersetzen(ort, n);
      }
      _chats[ort]?.removeWhere((n) => bilder.contains(n.id));
      for (final id in bilder) {
        _spaetestens.remove(Postfach._name(ort, id));
        dateien.loeschen(ort, id);
      }
    };
  }
}
