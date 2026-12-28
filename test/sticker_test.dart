// Eigene Sticker: Sammlung am Gerät, Umwandeln, Verschicken und Fälschungen.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';
import 'package:fuchsbau_messenger/dateien.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/modelle.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:fuchsbau_messenger/sicherung.dart';
import 'package:fuchsbau_messenger/sticker_auswahl.dart';
import 'package:fuchsbau_messenger/stickersammlung.dart';
import 'package:libsignal/libsignal.dart';

import 'bild_saeubern_test.dart' show bildpunkte, grossesBild;
import 'krypto_hilfe.dart';

final fuchs = File('assets/smileys/fuchs.png').readAsBytesSync();

void main() {
  late Bericht bericht;
  late Geraet a, b;
  late Postfach pa, pb;
  late DateTime jetzt;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('sticker');
  });
  setUp(() async {
    (a, b) = await paar();
    jetzt = DateTime.utc(2026, 12, 28, 12);
    pa = Postfach(a.krypto, uhr: () => jetzt);
    pb = Postfach(b.krypto, uhr: () => jetzt);
    addTearDown(() {
      for (final g in [a, b]) {
        final o = g.tresor.dateiOrdner;
        if (o.existsSync()) o.deleteSync(recursive: true);
      }
    });
  });

  test('Sammlung: verschlüsselt, übersteht Neustarts, löscht restlos', () async {
    await pa.sticker.hinzufuegen(fuchs);
    await pa.sticker.hinzufuegen(File('assets/smileys/taube_doof.png').readAsBytesSync());
    final neu = Postfach(a.krypto, uhr: () => jetzt);
    expect(neu.sticker.alle, hasLength(2));
    final [erster, zweiter] = neu.sticker.alle;
    expect((await neu.sticker.lesen(erster)).bytes, bildSaeubern(fuchs).bytes);

    final dateien = a.tresor.dateiOrdner.listSync().whereType<File>().toList();
    expect(dateien, hasLength(2));
    for (final d in dateien) {
      expect(enthaelt(d.readAsBytesSync(), ascii.encode('IHDR')), isFalse);
    }
    await neu.sticker.loeschen(erster);
    expect(neu.sticker.alle, [zweiter]);
    expect(a.tresor.dateiOrdner.listSync(), hasLength(1));
    await expectLater(neu.sticker.lesen(erster), throwsA(isA<DateiFehler>()));
    bericht.zeile('OK  Eigene Sticker liegen verschlüsselt und löschen sich ganz');
  });

  test('Nicht mehr als 60, und nur kleine PNG', () async {
    for (final falsch in [
      Uint8List.fromList([1, 2, 3]),
      File('test/daten/hochkant.jpg').readAsBytesSync(),
      File('test/daten/einfach.webp').readAsBytesSync(),
      grossesBild(Tresor.zufall(100)).bytes, // 4000 x 3000
      File('assets/bilder/hintergrund_handy.png').readAsBytesSync(),
    ]) {
      await expectLater(
        pa.sticker.hinzufuegen(falsch),
        throwsA(isA<BildFehler>()),
      );
    }
    expect(pa.sticker.alle, isEmpty);
    for (var i = 0; i < Stickersammlung.hoechstens; i++) {
      await pa.sticker.hinzufuegen(fuchs);
    }
    await expectLater(pa.sticker.hinzufuegen(fuchs), throwsA(isA<BildFehler>()));
    expect(a.tresor.dateiOrdner.listSync(), hasLength(60));
  });

  test('Umwandeln: klein, ohne versteckte Daten, durchsichtig bleibt so', () async {
    for (final name in ['hochkant.jpg', 'progressiv.jpg', 'bild.png', 'bild.webp']) {
      final roh = bildSaeubern(File('test/daten/$name').readAsBytesSync());
      final png = await stickerPacken(roh);
      final s = Stickersammlung.pruefen(png);
      expect((s.breite, s.hoehe), (roh.breite, roh.hoehe), reason: name);
      expect(enthaelt(png, utf8.encode('GEHEIM')), isFalse);
    }
    final gross = bildSaeubern(
      File('assets/bilder/hintergrund_handy.png').readAsBytesSync(),
    );
    final klein = Stickersammlung.pruefen(await stickerPacken(gross));
    expect(klein.hoehe, Sticker.kante);
    expect(klein.breite / klein.hoehe, closeTo(gross.breite / gross.hoehe, 0.01));
    final (_, _, punkte) = await bildpunkte(await stickerPacken(bildSaeubern(fuchs)));
    expect(punkte[3], 0); // die Ecke oben links
    // Der Aufbau stimmt, aber der Inhalt ist Müll.
    await expectLater(
      stickerPacken(grossesBild(Tresor.zufall(100))),
      throwsA(isA<BildFehler>()),
    );
  });

  test('Verschicken: gleich zu sehen, aber mit der Frist des Chats', () async {
    await pa.fristSetzen(b.code, Frist.nachLesen);
    final bild = Stickersammlung.pruefen(fuchs);
    final u = (await pa.stickerSchreiben(b.code, [b.code], bild)).single;
    expect(u.stuecke, 1);
    final n = (await pb.vonKontakt(a.code, u.art, base64Decode(u.inhalt))).$2!;
    expect(n.anhang, isA<Sticker>());
    expect((n.text, n.nachLesen, n.anhang!.da), ('', true, false));
    expect(pa.chat(b.code).single.text, '');
    // Gelesen: eine Minute, nicht zehn Sekunden wie bei einem Bild.
    await pb.gesehen(a.code, {n.id});
    expect(pb.rest(pb.chat(a.code).single), Frist.nachlesezeit);
    // Auch nach einem Neustart ist es noch ein Sticker.
    expect(Postfach(a.krypto, uhr: () => jetzt).chat(b.code).single.anhang,
        isA<Sticker>());
    jetzt = jetzt.add(const Duration(hours: 24));
    await pa.aufraeumen();
    expect(a.tresor.dateiOrdner.listSync(), isEmpty);
  });

  test('Gefälschte Sticker werden abgelehnt', () async {
    final gut = {
      'schluessel': base64Encode(Uint8List(32)),
      'stuecke': 1,
      'groesse': 20000,
      'breite': 384,
      'hoehe': 384,
    };
    var nr = 0;
    Future<(Eingang, Nachricht?, String)> mit(Map<String, dynamic> anders) async {
      final u = (await pa.stillSchicken(b.code, b.code, {
        'art': 'text',
        'id': '${nr++}'.padLeft(16, 'A'),
        'text': 'Schau hinter den Sticker',
        'zeit': jetzt.millisecondsSinceEpoch,
        'frist': 3600,
        'nachLesen': false,
        'sticker': {...gut, ...anders},
      })).single;
      return pb.vonKontakt(a.code, u.art, base64Decode(u.inhalt));
    }

    for (final falsch in <Map<String, dynamic>>[
      {'breite': 385},
      {'hoehe': 30000},
      {'breite': 0},
      {'hoehe': -1},
      {'breite': '100'},
      {'stuecke': 18, 'groesse': 700001},
      {'stuecke': 1300, 'groesse': 1300 * 40960},
      {'schluessel': base64Encode(Uint8List(16))},
      {'da': true},
    ]) {
      await expectLater(mit(falsch), throwsA(isA<KryptoFehler>()), reason: '$falsch');
    }
    expect((await mit({})).$2!.text, ''); // den Text sieht nur eine alte Version
    // Die Angaben waren brav, in der Datei steckt aber etwas anderes.
    for (final falsch in [
      File('test/daten/hochkant.jpg').readAsBytesSync(),
      grossesBild(Tresor.zufall(100)).bytes,
      Uint8List.fromList([...fuchs, ...Uint8List(Sticker.hoechstens)]),
      Uint8List(500),
    ]) {
      expect(() => Stickersammlung.pruefen(falsch), throwsA(isA<BildFehler>()));
    }
    bericht.zeile('OK  Gefälschte Sticker (zu groß, falsches Format) abgelehnt');
  });

  test('„Konto sichern“ nimmt Sticker nicht mit', () async {
    await pa.sticker.hinzufuegen(fuchs);
    final konto = Konto(
      name: 'Fabian',
      code: a.code,
      geheim: 'x',
      adresse: Uri.parse('wss://chat.example.org:8765'),
      serverCode: 'SRV-7K2M-9QXD-4TRW-H6PA',
      fingerabdruck: 'abc',
    );
    // Die Dateien dazu wären am neuen Gerät nicht da.
    expect(
      Sicherung.erstellen(konto, a.tresor).fuerNeuesGeraet.keys,
      isNot(contains(startsWith('sticker/'))),
    );
  });
}
