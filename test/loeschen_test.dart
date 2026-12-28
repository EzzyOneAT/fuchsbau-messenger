// Prüft das automatische Löschen. Die Zeit wird dabei vorgespult.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/dateien.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:libsignal/libsignal.dart';

import 'bild_saeubern_test.dart' show grossesBild;
import 'krypto_hilfe.dart';

/// Zwei Geräte mit Postfach und einer gemeinsamen, verstellbaren Uhr.
class Szene {
  Szene(this.a, this.b) {
    postA = Postfach(a.krypto, uhr: () => jetzt);
    postB = Postfach(b.krypto, uhr: () => jetzt);
  }
  final Geraet a;
  final Geraet b;
  late Postfach postA;
  late Postfach postB;
  DateTime jetzt = DateTime.utc(2026, 12, 24, 12);

  static Future<Szene> neu() async {
    final (a, b) = await paar();
    return Szene(a, b);
  }

  void vor(Duration d) => jetzt = jetzt.add(d);

  Future<(Eingang, Nachricht?, String)> anB(Umschlag u) =>
      postB.vonKontakt(a.code, u.art, base64Decode(u.inhalt));
  Future<(Eingang, Nachricht?, String)> anA(Umschlag u) =>
      postA.vonKontakt(b.code, u.art, base64Decode(u.inhalt));

  /// A schreibt, B bekommt es.
  Future<Nachricht> schicken(String text) async {
    final u = await postA.anKontakt(b.code, text);
    return (await anB(u)).$2!;
  }

  List<String> get beiA => [for (final n in postA.chat(b.code)) n.text];
  List<String> get beiB => [for (final n in postB.chat(a.code)) n.text];

  /// true, wenn der Text noch irgendwo in einem der Tresore steht.
  bool imTresor(String text) => [a, b].any(
        (g) => g.tresor.kopie().values.any((w) => enthaelt(w, utf8.encode(text))),
      );
}

void main() {
  late Bericht bericht;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('loeschen');
  });

  for (final frist in Frist.values.where((f) => f != Frist.nachLesen)) {
    test('Löscht nach ${frist.text}, auf beiden Seiten', () async {
      final s = await Szene.neu();
      await s.postA.fristSetzen(s.b.code, frist);
      await s.schicken('KURZ DA');
      s.vor(frist.dauer - const Duration(seconds: 1));
      await s.postA.aufraeumen();
      await s.postB.aufraeumen();
      expect(s.beiA, ['KURZ DA']);
      expect(s.beiB, ['KURZ DA']);
      expect(s.imTresor('KURZ DA'), isTrue);

      s.vor(const Duration(seconds: 1));
      // Schon VOR dem Aufräumen wird sie nicht mehr angezeigt.
      expect(s.beiA, isEmpty);
      expect(s.beiB, isEmpty);
      expect(await s.postA.aufraeumen(), isTrue);
      expect(await s.postB.aufraeumen(), isTrue);
      expect(s.imTresor('KURZ DA'), isFalse);
      expect(s.postA.ausgang, isEmpty);
      bericht.zeile('OK  Nach ${frist.text}: auf beiden Geräten restlos weg');
    });
  }

  test('Die Frist gilt nur für neue Nachrichten und übersteht Neustarts', () async {
    final s = await Szene.neu();
    expect(s.postA.fristFuer(s.b.code), Frist.stunden24);
    await s.schicken('lang');
    await s.postA.fristSetzen(s.b.code, Frist.stunde1);
    await s.schicken('kurz');
    expect(Postfach(s.a.krypto).fristFuer(s.b.code), Frist.stunde1);
    s.vor(const Duration(hours: 2));
    expect(s.beiA, ['lang']);
    expect(s.beiB, ['lang']);
  });

  group('Nach dem Lesen', () {
    Future<(Szene, Nachricht)> gelesen() async {
      final s = await Szene.neu();
      await s.postA.fristSetzen(s.b.code, Frist.nachLesen);
      final n = await s.schicken('NUR EINMAL');
      return (s, n);
    }

    test('Ungelesen bleibt sie, nach dem Lesen läuft eine Minute', () async {
      final (s, n) = await gelesen();
      s.vor(const Duration(hours: 23));
      expect(s.beiB, ['NUR EINMAL']);
      expect(s.postB.ungelesen(s.a.code), 1);

      final bestaetigung = await s.postB.gesehen(s.a.code, {n.id});
      expect(s.postB.ungelesen(s.a.code), 0);
      expect(s.beiA, ['NUR EINMAL']);
      // Die Bestätigung löscht die Kopie beim Absender.
      expect((await s.anA(bestaetigung.single)).$1, Eingang.lesebestaetigung);
      expect(s.beiA, isEmpty);

      s.vor(const Duration(seconds: 59));
      expect(s.beiB, ['NUR EINMAL']);
      s.vor(const Duration(seconds: 1));
      expect(s.beiB, isEmpty);
      await s.postB.aufraeumen();
      expect(s.imTresor('NUR EINMAL'), isFalse);
      bericht.zeile('OK  Nach dem Lesen: auf beiden Geräten restlos weg');
    });

    test('Chat verlassen löscht sofort, aber nur Gelesenes', () async {
      final (s, n) = await gelesen();
      await s.postB.chatVerlassen(s.a.code);
      expect(s.beiB, ['NUR EINMAL']);
      await s.postB.gesehen(s.a.code, {n.id});
      await s.postB.chatVerlassen(s.a.code);
      expect(s.beiB, isEmpty);
    });

    test('Neustart nach dem Lesen verlängert nichts', () async {
      final (s, n) = await gelesen();
      await s.postB.gesehen(s.a.code, {n.id});
      s.postB = Postfach(s.b.krypto, uhr: () => s.jetzt);
      expect(s.beiB, ['NUR EINMAL']);
      s.vor(const Duration(minutes: 1));
      expect(s.beiB, isEmpty);
    });

    test('Normale Nachrichten verraten nicht, dass sie gelesen wurden', () async {
      final s = await Szene.neu();
      final n = await s.schicken('normal');
      expect(await s.postB.gesehen(s.a.code, {n.id}), isEmpty);
      bericht.zeile('OK  Ohne „nach dem Lesen“ gibt es keine Lesebestätigung');
    });

    test('Eine Lesebestätigung kann nichts anderes löschen', () async {
      final s = await Szene.neu();
      final normal = await s.schicken('bleibt');
      final antwort = (await s.anA(await s.postB.anKontakt(s.a.code, 'auch'))).$2!;
      late Umschlag falsch;
      await s.b.krypto.verschluesseln(
        [s.a.code],
        {'art': 'gelesen', 'ids': [normal.id, antwort.id, 'gibt-es-nicht', '../x']},
        speichern: (_, art, g) => falsch =
            Umschlag(0, s.a.code, 'x', art, base64Encode(g), s.jetzt),
      );
      await s.anA(falsch);
      expect(s.beiA, ['bleibt', 'auch']);
      bericht.zeile('OK  Gefälschte Lesebestätigung löscht nichts');
    });
  });

  group('Tricks gegen das Löschen', () {
    Future<(Eingang, Nachricht?, String)> roh(Szene s, Map<String, dynamic> inhalt) async {
      late (int, Uint8List) g;
      await s.a.krypto.verschluesseln([s.b.code], inhalt,
          speichern: (_, art, bytes) => g = (art, bytes));
      return s.postB.vonKontakt(s.a.code, g.$1, g.$2);
    }

    Map<String, dynamic> inhalt(Szene s, [Map<String, dynamic>? anders]) => {
          'art': 'text',
          'id': 'AAAAAAAAAAAAAAAA',
          'text': 'hi',
          'zeit': s.jetzt.millisecondsSinceEpoch,
          'frist': 3600,
          'nachLesen': false,
          ...?anders,
        };

    test('Absender verlangt 10 Jahre: höchstens 24 Stunden', () async {
      final s = await Szene.neu();
      final (_, n, _) = await roh(s, inhalt(s, {'frist': 315360000}));
      expect(n!.ablauf.difference(s.jetzt), const Duration(hours: 24));
      final zukunft = s.jetzt.add(const Duration(days: 365));
      final (_, m, _) = await roh(s, inhalt(s, {
        'id': 'BBBBBBBBBBBBBBBB',
        'zeit': zukunft.millisecondsSinceEpoch,
        'frist': 315360000,
      }));
      expect(m!.ablauf.difference(s.jetzt), const Duration(hours: 24));
      expect(m.zeit, s.jetzt);
      bericht.zeile('OK  Niemand kann mehr als 24 Stunden erzwingen');
    });

    test('Alte Nachricht wird gar nicht erst angezeigt', () async {
      final s = await Szene.neu();
      final u = await s.postA.anKontakt(s.b.code, 'zu spät');
      s.vor(const Duration(hours: 24));
      expect((await s.anB(u)).$1, Eingang.abgelaufen);
      expect(s.beiB, isEmpty);
      expect(s.b.tresor.namen('chat/'), isEmpty);
    });

    test('Kaputte Angaben werden verworfen', () async {
      final s = await Szene.neu();
      for (final falsch in <Map<String, dynamic>>[
        {'id': '../../ich/schluessel'},
        {'id': 'kurz'},
        {'id': 5},
        {'text': null},
        {'zeit': 'gestern'},
        {'frist': '24'},
      ]) {
        await expectLater(roh(s, inhalt(s, falsch)), throwsA(isA<KryptoFehler>()));
      }
      expect((await roh(s, {'art': 'neuartig'})).$1, Eingang.sonstiges);
      expect((await roh(s, inhalt(s))).$1, Eingang.nachricht);
      // Gleiche Nummer noch einmal: überschreibt nichts.
      expect((await roh(s, inhalt(s, {'text': 'ersetzt'}))).$1, Eingang.schonDa);
      expect(s.beiB, ['hi']);
      bericht.zeile('OK  Kaputte und doppelte Nummern abgelehnt');
    });

    test('Uhr zurückstellen hilft nicht: Es läuft eine zweite mit', () async {
      final s = await Szene.neu();
      await s.postA.fristSetzen(s.b.code, Frist.nachLesen);
      final n = await s.schicken('versteckt');
      // Nur noch eine halbe Sekunde übrig, dann wird die Uhr zurückgestellt.
      s.vor(const Duration(hours: 24) - const Duration(milliseconds: 500));
      await s.postB.gesehen(s.a.code, {n.id});
      s.jetzt = s.jetzt.subtract(const Duration(hours: 12));
      expect(s.beiB, ['versteckt']);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(s.beiB, isEmpty);
      bericht.zeile('OK  Uhr zurückstellen hält eine Nachricht nicht fest');
    });
  });

  group('Löschfrist nachträglich ändern', () {
    /// A ändert die Frist. Gibt die Sendung an B zurück, oder null.
    Future<Umschlag?> aendern(Szene s, List<String> ids, Frist frist) async =>
        (await s.postA.fristAendern(s.b.code, [s.b.code], ids.toSet(), frist))
            .singleOrNull;

    /// A schreibt, B bekommt es, und A weiß das auch.
    Future<Nachricht> angekommen(Szene s, String text) async {
      final n = await s.schicken(text);
      await s.postA.rueckmeldung(n.id, Stand.zugestellt);
      return n;
    }

    test('Kürzer: gilt ab jetzt, auf beiden Seiten, nur für die markierten',
        () async {
      final s = await Szene.neu();
      final eins = await angekommen(s, 'VERGESSEN');
      await angekommen(s, 'bleibt');
      s.vor(const Duration(hours: 3));
      final u = (await aendern(s, [eins.id], Frist.stunde1))!;
      expect((await s.anB(u)).$1, Eingang.frist);
      // Auch nach einem Neustart.
      s.postA = Postfach(s.a.krypto, uhr: () => s.jetzt);
      s.postB = Postfach(s.b.krypto, uhr: () => s.jetzt);
      s.vor(const Duration(minutes: 59));
      expect([s.beiA.length, s.beiB.length], [2, 2]);
      s.vor(const Duration(minutes: 1));
      expect(s.beiA, ['bleibt']);
      expect(s.beiB, ['bleibt']);
      await s.postA.aufraeumen();
      await s.postB.aufraeumen();
      expect(s.imTresor('VERGESSEN'), isFalse);
      bericht.zeile('OK  Frist nachträglich gekürzt: auf beiden Geräten weg');
    });

    test('Länger: nur Zugestelltes, und nie über 24 Stunden hinaus', () async {
      final s = await Szene.neu();
      await s.postA.fristSetzen(s.b.code, Frist.stunde1);
      final n = await s.schicken('kurz');
      Nachricht beiA() => s.postA.chat(s.b.code).single;
      expect(s.postA.fristPasst(beiA(), Frist.stunden8), isFalse);
      expect(await aendern(s, [n.id], Frist.stunden8), isNull);
      await s.postA.rueckmeldung(n.id, Stand.zugestellt);
      expect(s.postA.fristPasst(beiA(), Frist.stunden8), isTrue);
      s.vor(const Duration(minutes: 30));
      await s.anB((await aendern(s, [n.id], Frist.stunden12))!);
      s.vor(const Duration(hours: 11));
      expect(s.beiB, ['kurz']);
      await s.anB((await aendern(s, [n.id], Frist.stunden24))!);
      expect(beiA().ablauf, beiA().zeit.add(const Duration(hours: 24)));
      expect(s.postA.fristPasst(beiA(), Frist.stunden24), isFalse);
      s.vor(const Duration(hours: 12, minutes: 29));
      expect([s.beiA, s.beiB], [['kurz'], ['kurz']]);
      s.vor(const Duration(minutes: 1));
      expect([s.beiA, s.beiB], [isEmpty, isEmpty]);
      bericht.zeile('OK  Frist verlängert: höchstens 24 Stunden ab dem Absenden');
    });

    test('Noch nicht verschickt: Auch die wartende Sendung läuft früher ab',
        () async {
      final s = await Szene.neu();
      final u = await s.postA.anKontakt(s.b.code, 'wartet');
      final frist = (await aendern(s, [u.id], Frist.stunde1))!;
      s.vor(const Duration(hours: 2));
      // Kommt sie doch noch an, verschwindet sie sofort wieder.
      await s.anB(u);
      expect(s.beiB, ['wartet']);
      await s.anB(frist);
      expect(s.beiB, isEmpty);
      expect(s.b.tresor.namen('chat/'), isEmpty);
      expect([for (final u in s.postA.ausgang) u.id], [frist.id]);
      expect([for (final u in Postfach(s.a.krypto, uhr: () => s.jetzt).ausgang) u.id],
          [frist.id]);
    });

    test('Der Server soll nur kürzen, was noch bei ihm liegt', () async {
      final s = await Szene.neu();
      final n = await angekommen(s, 'da');
      final u = await s.postA.anKontakt(s.b.code, 'liegt');
      await s.postA.rueckmeldung(u.id, Stand.angenommen);
      await aendern(s, [n.id, u.id], Frist.stunden4);
      expect(s.postA.kuerzungen(s.b.code, {n.id, u.id}), [
        {'typ': 'kuerzen', 'id': u.id, 'frist': 4 * 3600 + 1},
      ]);
    });

    test('„Nach dem Lesen“: ungelesen wartet sie, gelesen ist sie gleich weg',
        () async {
      final s = await Szene.neu();
      final alt = await angekommen(s, 'schon gelesen');
      final neu = await angekommen(s, 'ungelesen');
      await s.postB.gesehen(s.a.code, {alt.id});
      await s.anB((await aendern(s, [alt.id, neu.id], Frist.nachLesen))!);
      final bestaetigung = await s.postB.nochmalGesehen(s.a.code);
      expect(s.postB.ungelesen(s.a.code), 1);
      await s.anA(bestaetigung.single);
      expect(s.beiA, ['ungelesen']);
      expect(await s.postB.nochmalGesehen(s.a.code), isEmpty);
      s.vor(Frist.nachlesezeit);
      expect(s.beiB, ['ungelesen']);

      // Und zurück: Jetzt gilt wieder eine Uhrzeit.
      await s.anB((await aendern(s, [neu.id], Frist.stunden8))!);
      expect(await s.postB.gesehen(s.a.code, {neu.id}), isEmpty);
      s.vor(const Duration(hours: 7));
      expect(s.beiB, ['ungelesen']);
    });

    test('Läuft der Countdown schon, hält ihn niemand mehr auf', () async {
      final s = await Szene.neu();
      await s.postA.fristSetzen(s.b.code, Frist.nachLesen);
      final n = await angekommen(s, 'psst');
      await s.postB.gesehen(s.a.code, {n.id});
      await s.anB((await aendern(s, [n.id], Frist.stunden12))!);
      s.vor(Frist.nachlesezeit);
      expect(s.beiB, isEmpty);
    });

    test('Ein Bild bleibt „einmal ansehen“, und Hochladendes wartet', () async {
      final s = await Szene.neu();
      final bild = grossesBild(Tresor.zufall(1000));
      final u =
          (await s.postA.bildSchreiben(s.b.code, [s.b.code], '', bild)).single;
      expect(await aendern(s, [u.id], Frist.stunde1), isNull);
      await s.anB(u);
      await s.postA.rueckmeldung(u.id, Stand.zugestellt);
      await s.anB((await aendern(s, [u.id], Frist.stunde1))!);
      expect(s.postB.chat(s.a.code).single.nachLesen, isTrue);
      s.vor(const Duration(hours: 1));
      expect(s.beiB, isEmpty);
      await s.postA.aufraeumen();
      expect(s.postA.dateien.datei(s.b.code, u.id).existsSync(), isFalse);
    });

    test('Fälschungen: fremde Nachrichten, Unsinn und 10 Jahre', () async {
      final s = await Szene.neu();
      final n = await angekommen(s, 'von A');
      final antwort = await s.postB.anKontakt(s.a.code, 'von B');
      await s.anA(antwort);
      Future<(Eingang, Nachricht?, String)> roh(
        Geraet von,
        Object? fristen,
      ) async {
        late (int, Uint8List) g;
        final an = von == s.a ? s.b : s.a;
        await von.krypto.verschluesseln(
          [an.code],
          {'art': 'frist', 'fristen': fristen, 'nachLesen': false},
          speichern: (_, art, bytes) => g = (art, bytes),
        );
        return (von == s.a ? s.postB : s.postA).vonKontakt(von.code, g.$1, g.$2);
      }

      // B will die Nachricht von A auf dessen Gerät löschen.
      await roh(s.b, {n.id: 1, 'gibt-es-nicht': 1, '../x': 1});
      s.vor(const Duration(minutes: 1));
      expect(s.beiA, ['von A', 'von B']);
      // A will die Antwort löschen, die B selbst geschrieben hat.
      await roh(s.a, {antwort.id: 1});
      expect(s.beiB, ['von A', 'von B']);
      for (final falsch in [
        null,
        'x',
        [n.id],
        {n.id: 'x'},
        {n.id: null},
        {n.id: 1.5},
      ]) {
        await expectLater(roh(s.a, falsch), throwsA(isA<KryptoFehler>()));
      }
      expect(s.beiB, ['von A', 'von B']);
      await roh(s.a, {n.id: 315360000});
      s.vor(const Duration(hours: 24));
      expect(s.beiB, isEmpty);
      // Abgelaufenes wird nicht wieder lebendig.
      await roh(s.a, {n.id: 86400});
      expect(s.beiB, isEmpty);
      bericht.zeile('OK  Nur der Absender ändert die Frist, nie über 24 Stunden');
    });
  });

  group('Bilder', () {
    test('Löschen sich nach der Frist, samt Datei', () async {
      final s = await Szene.neu();
      final bild = grossesBild(Tresor.zufall(100 * 1000));
      await s.postA.fristSetzen(s.b.code, Frist.stunde1);
      final u = (await s.postA.bildSchreiben(s.b.code, [s.b.code], 'kurz', bild)).single;
      final datei = s.postA.dateien.datei(s.b.code, u.id);
      expect(u.stuecke, 3);
      expect(datei.lengthSync(), 3 * Dateien.stueck);
      final n = s.postA.chat(s.b.code).single;
      expect(await s.postA.dateien.lesen(s.b.code, n.id, n.anhang!), bild.bytes);

      // Nach einem Neustart ist es noch da, nach der Frist nicht mehr.
      s.postA = Postfach(s.a.krypto, uhr: () => s.jetzt);
      expect(datei.existsSync(), isTrue);
      s.vor(const Duration(hours: 1));
      await s.postA.aufraeumen();
      expect(datei.existsSync(), isFalse);
      bericht.zeile('OK  Bild nach Ablauf der Frist: Datei gelöscht');
    });

    /// A schickt ein Bild, B hat es schon heruntergeladen.
    Future<(Szene, Nachricht)> bekommen(Frist frist) async {
      final s = await Szene.neu();
      await s.postA.fristSetzen(s.b.code, frist);
      final bild = grossesBild(Tresor.zufall(1000));
      final u = (await s.postA.bildSchreiben(s.b.code, [s.b.code], 'IM BILD', bild)).single;
      final n = (await s.anB(u)).$2!;
      s.postB.dateien.datei(s.a.code, n.id)
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      await s.postB.anhangIstDa(s.a.code, n.id);
      return (s, n);
    }

    test('Verschwinden bei JEDER Frist 10 Sekunden nach dem Ansehen', () async {
      for (final frist in Frist.values) {
        final (s, n) = await bekommen(frist);
        expect(n.nachLesen, isTrue);
        s.vor(const Duration(minutes: 30));
        expect(s.beiB, ['IM BILD']); // ungeöffnet passiert nichts
        final bestaetigung = await s.postB.gesehen(s.a.code, {n.id});
        await s.anA(bestaetigung.single);
        expect(s.beiA, isEmpty);
        expect(s.postA.dateien.datei(s.b.code, n.id).existsSync(), isFalse);
        s.vor(const Duration(seconds: 9));
        expect(s.beiB, ['IM BILD']);
        // Abschießen und neu starten verlängert nichts.
        s.postB = Postfach(s.b.krypto, uhr: () => s.jetzt);
        await s.postB.gesehen(s.a.code, {n.id});
        s.vor(const Duration(seconds: 1));
        expect(s.beiB, isEmpty);
        await s.postB.aufraeumen();
        expect(s.postB.dateien.datei(s.a.code, n.id).existsSync(), isFalse);
        expect(s.imTresor('IM BILD'), isFalse);
      }
      bericht.zeile('OK  Bilder: 10 Sekunden nach dem Ansehen überall weg');
    });

    test('Schließen löscht sofort, aber nur angesehene Bilder', () async {
      final (s, n) = await bekommen(Frist.stunden24);
      final text = await s.schicken('bleibt');
      await s.postB.gesehen(s.a.code, {text.id});
      await s.postB.bildGeschlossen(s.a.code, n.id); // noch nicht angesehen
      await s.postB.bildGeschlossen(s.a.code, text.id); // gar kein Bild
      expect(s.beiB, ['IM BILD', 'bleibt']);
      await s.postB.gesehen(s.a.code, {n.id});
      await s.postB.bildGeschlossen(s.a.code, n.id);
      expect(s.beiB, ['bleibt']);
      expect(s.postB.dateien.datei(s.a.code, n.id).existsSync(), isFalse);
      // Meine eigenen verschwinden nicht, nur weil ICH sie ansehe.
      final eigenes = s.postA.chat(s.b.code).first;
      await s.postA.gesehen(s.b.code, {eigenes.id});
      await s.postA.bildGeschlossen(s.b.code, eigenes.id);
      expect(s.beiA, ['IM BILD', 'bleibt']);
    });

    test('Eine ältere oder veränderte App kann das nicht abschalten', () async {
      final s = await Szene.neu();
      late (int, Uint8List) g;
      await s.a.krypto.verschluesseln([s.b.code], {
        'art': 'text',
        'id': 'A' * 16,
        'text': 'für immer?',
        'zeit': s.jetzt.millisecondsSinceEpoch,
        'frist': 86400,
        'nachLesen': false,
        'bild': {
          'schluessel': base64Encode(Uint8List(32)),
          'stuecke': 1,
          'groesse': 100,
          'breite': 10,
          'hoehe': 10,
        },
      }, speichern: (_, art, bytes) => g = (art, bytes));
      final n = (await s.postB.vonKontakt(s.a.code, g.$1, g.$2)).$2!;
      await s.postB.gesehen(s.a.code, {n.id});
      s.vor(Frist.bildzeit);
      expect(s.beiB, isEmpty);
      bericht.zeile('OK  „Einmal ansehen“ lässt sich vom Absender nicht abschalten');
    });

    test('Übrig gebliebene Dateien verschwinden beim Start', () async {
      final s = await Szene.neu();
      final bild = grossesBild(Tresor.zufall(1000));
      final u = (await s.postA.bildSchreiben(s.b.code, [s.b.code], '', bild)).single;
      final ordner = s.postA.dateien.ordner;
      File('${ordner.path}/${s.b.code}_waisenkind').writeAsStringSync('x');
      Postfach(s.a.krypto, uhr: () => s.jetzt);
      expect(ordner.listSync(), hasLength(1));
      await s.postA.kontaktVergessen(s.b.code);
      expect(s.postA.dateien.datei(s.b.code, u.id).existsSync(), isFalse);
    });

    test('Falsche Angaben zum Bild werden abgelehnt', () async {
      final s = await Szene.neu();
      final gut = {
        'schluessel': base64Encode(Uint8List(32)),
        'stuecke': 2,
        'groesse': 50000,
        'breite': 100,
        'hoehe': 100,
      };
      var nr = 0;
      Future<(Eingang, Nachricht?, String)> mit(
        Map<String, dynamic> anders, {
        Map<String, dynamic>? ton,
      }) async {
        late (int, Uint8List) g;
        await s.a.krypto.verschluesseln([s.b.code], {
          'art': 'text',
          'id': '${nr++}'.padLeft(16, 'A'),
          'text': '',
          'zeit': s.jetzt.millisecondsSinceEpoch,
          'frist': 3600,
          'nachLesen': false,
          if (ton == null) 'bild': {...gut, ...anders},
          'ton': ?ton,
        }, speichern: (_, art, bytes) => g = (art, bytes));
        return s.postB.vonKontakt(s.a.code, g.$1, g.$2);
      }

      for (final falsch in <Map<String, dynamic>>[
        {'schluessel': base64Encode(Uint8List(16))},
        {'stuecke': 0},
        {'stuecke': 1301, 'groesse': 1301 * 40960},
        {'groesse': 1},
        {'groesse': 1 << 40},
        {'groesse': -5},
        {'breite': 0},
        {'hoehe': 1 << 30},
        {'breite': '100'},
        {'da': true}, // Das kann der Absender nicht wissen.
      ]) {
        await expectLater(mit(falsch), throwsA(isA<KryptoFehler>()),
            reason: '$falsch');
      }
      expect((await mit({})).$2!.anhang, isA<Bild>());
      expect(s.beiB, hasLength(1));

      // Dasselbe für Aufnahmen.
      final ton = {
        'schluessel': base64Encode(Uint8List(32)),
        'stuecke': 1,
        'groesse': 40000,
        'wellenform': base64Encode(Uint8List(48)),
      };
      for (final falsch in <Map<String, dynamic>>[
        {'groesse': 39999}, // halber Messwert
        {'stuecke': 704, 'groesse': 28800962}, // länger als 5 Minuten
        {'wellenform': base64Encode(Uint8List(47))},
        {'wellenform': base64Encode(Uint8List(4000))},
        {'wellenform': null},
      ]) {
        await expectLater(
          mit({}, ton: {...ton, ...falsch}),
          throwsA(isA<KryptoFehler>()),
          reason: '$falsch',
        );
      }
      expect((await mit({}, ton: ton)).$2!.anhang, isA<Aufnahme>());
      bericht.zeile('OK  Falsche Angaben zu Bild und Ton abgelehnt');
    });
  });

  group('Nichts geht verloren', () {
    test('Ausgang bleibt, bis der Server annimmt, auch nach Neustart', () async {
      final s = await Szene.neu();
      final eins = await s.postA.anKontakt(s.b.code, 'eins');
      final zwei = await s.postA.anKontakt(s.b.code, 'zwei');
      expect(s.postA.chat(s.b.code).first.stand, Stand.wartet);

      s.postA = Postfach(s.a.krypto, uhr: () => s.jetzt);
      expect([for (final u in s.postA.ausgang) u.id], [eins.id, zwei.id]);
      expect(s.postA.ausgang.first.inhalt, eins.inhalt); // genau dieselbe
      expect(s.beiA, ['eins', 'zwei']);

      await s.postA.rueckmeldung(eins.id, Stand.angenommen);
      await s.postA.rueckmeldung(zwei.id, Stand.angenommen);
      expect(s.postA.ausgang, isEmpty);
      await s.postA.wartendAbgleichen({zwei.id});
      expect([for (final n in s.postA.chat(s.b.code)) n.stand],
          [Stand.zugestellt, Stand.angenommen]);
      // Eine verspätete Meldung macht „zugestellt“ nicht rückgängig.
      await s.postA.rueckmeldung(eins.id, Stand.angenommen);
      expect(s.postA.chat(s.b.code).first.stand, Stand.zugestellt);
    });

    test('Doppelt gesendet kommt nur einmal an', () async {
      final s = await Szene.neu();
      final u = await s.postA.anKontakt(s.b.code, 'einmal');
      await s.anB(u);
      await expectLater(s.anB(u), throwsA(isA<SchonVerarbeitet>()));
      final u2 = await s.postA.anKontakt(s.b.code, 'zweimal');
      await s.anB(u2);
      await expectLater(s.anB(u2), throwsA(isA<SchonVerarbeitet>()));
      expect(s.beiB, ['einmal', 'zweimal']);
      bericht.zeile('OK  Doppelt zugestellte Nachricht erscheint nur einmal');
    });

    test('Rückmeldung holt eine gelöschte Nachricht nicht zurück', () async {
      final s = await Szene.neu();
      final u = await s.postA.anKontakt(s.b.code, 'weg');
      s.vor(const Duration(hours: 24));
      await Future.wait([
        s.postA.aufraeumen(),
        s.postA.rueckmeldung(u.id, Stand.angenommen),
      ]);
      expect(s.a.tresor.namen('chat/'), isEmpty);
    });

    test('Speichern schlägt fehl: kein Fehlalarm, Nachricht kommt später', () async {
      final ordner = Directory.systemTemp.createTempSync('voll');
      addTearDown(() => ordner.deleteSync(recursive: true));
      final unter = Directory('${ordner.path}/weg')..createSync();
      final a = await Geraet.neu();
      final tresor =
          await Tresor.oeffnen(File('${unter.path}/t.bin'), Tresor.zufall(32));
      final b = await Krypto.neu(tresor);
      final schluessel = await b.schluesselNachfuellen(einmal: 0, dauer: 0);
      final geraetB = Geraet(tresor, b, schluessel!);
      await a.krypto.kontaktMerken(b.code, b.identitaet);
      await b.kontaktMerken(a.code, a.krypto.identitaet);
      await a.krypto.sitzungAufbauen(b.code, geraetB.buendel());
      final u = await Postfach(a.krypto).anKontakt(b.code, 'wichtig');
      final post = Postfach(b);

      unter.renameSync('${ordner.path}/woanders'); // Speicher „kaputt“
      await expectLater(
        post.vonKontakt(a.code, u.art, base64Decode(u.inhalt)),
        throwsA(isA<FileSystemException>()),
      );
      expect(post.chat(a.code), isEmpty);
      Directory('${ordner.path}/woanders').renameSync(unter.path);
      final (eingang, _, _) =
          await post.vonKontakt(a.code, u.art, base64Decode(u.inhalt));
      expect(eingang, Eingang.nachricht);
      bericht.zeile('OK  Speicherfehler: nichts verloren');
    });
  });

  test('Kontakt entfernen löscht Chat, Ausgang und Schlüssel', () async {
    final s = await Szene.neu();
    await s.schicken('GEHEIMNIS');
    await s.postA.kontaktVergessen(s.b.code);
    expect(s.a.tresor.kopie().keys.where((k) => k.contains(s.b.code)), isEmpty);
    expect(s.a.tresor.namen('ausgang/'), isEmpty);
    expect(s.beiA, isEmpty);
  });

  test('Geschlossener Tresor legt gelöschte Dateien nicht wieder an', () async {
    final ordner = Directory.systemTemp.createTempSync('zu');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final datei = File('${ordner.path}/t.bin');
    final tresor = await Tresor.oeffnen(datei, Tresor.zufall(32));
    Future<void> schreiben() =>
        tresor.transaktion(() async => tresor.schreiben('x', Uint8List(1)));
    await schreiben();
    final spaet = expectLater(schreiben(), throwsA(isA<TresorGeschlossen>()));
    await tresor.schliessen();
    datei.deleteSync();
    await spaet;
    await expectLater(schreiben(), throwsA(isA<TresorGeschlossen>()));
    expect(ordner.listSync(), isEmpty);
    bericht.zeile('OK  Nach „Konto löschen“ kommt nichts zurück');
  });

  test('Zu lange Nachricht gibt einen klaren Fehler', () async {
    final s = await Szene.neu();
    await expectLater(
      s.postA.anKontakt(s.b.code, '👨‍👩‍👧‍👦' * 1000),
      throwsA(isA<KryptoFehler>()),
    );
    expect(s.beiA, isEmpty);
    // Das Längste, was erlaubt ist, passt durch die Grenze am Server.
    final u = await s.postA.anKontakt(s.b.code, 'x' * 5800);
    expect(u.inhalt.length, lessThan(16000));
  });
}
