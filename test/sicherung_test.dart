// Die Sicherungsdatei: Was steht drin, was nicht, und hält sie dicht?
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/modelle.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:fuchsbau_messenger/verteiler.dart';
import 'package:fuchsbau_messenger/sicherung.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

void main() {
  late Bericht bericht;
  late Geraet a, b;
  late Konto konto;
  const passwort = '7K2M-9QXD-4TRW-H6PA-BCDE-FGHJ';
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('sicherung');
  });
  setUp(() async {
    (a, b) = await paar();
    konto = Konto(
      name: 'Fabian',
      code: a.code,
      geheim: 'ZUGANGSGEHEIMNIS',
      adresse: Uri.parse('wss://chat.example.org:8765'),
      serverCode: 'SRV-7K2M-9QXD-4TRW-H6PA',
      fingerabdruck: 'abc',
    );
  });

  test('Kommt heil wieder heraus, ohne Chats, Sitzungen und Zugang', () async {
    final post = Postfach(a.krypto);
    await post.anKontakt(b.code, 'GEHEIMER CHAT');
    await post.profilbilder.erlauben(b.code);
    await a.krypto.verglichenSetzen(b.code, true);
    final s = Sicherung.erstellen(konto, a.tresor);
    final zurueck = Sicherung.oeffnen(s.verschliessen(passwort), passwort);
    expect(zurueck.umzug, s.umzug);
    expect(zurueck.konto.zuJson(), {...konto.zuJson(), 'geheim': ''});

    final daten = zurueck.fuerNeuesGeraet;
    final arten = {for (final name in daten.keys) name.split('/').first};
    expect(arten, {
      ...{'ich', 'kontakt', 'verglichen', 'umzug'},
      ...{'profilbild_an', 'status_an'},
    });
    for (final wert in daten.values) {
      expect(enthaelt(wert, utf8.encode('GEHEIM')), isFalse);
    }
    final neu = Krypto.laden(Tresor.imSpeicher(daten))!;
    expect(neu.code, a.code);
    expect(neu.identitaet, a.krypto.identitaet);
    expect(neu.verglichen(b.code), isTrue);
    expect(await neu.hatSitzung(b.code), isFalse);
    // Das eigene Bild bekommen alle noch einmal, auch wenn es keins mehr gibt.
    expect(Postfach(neu).profilbilder.faellig(b.code), isTrue);
    expect(Postfach(neu).profilbilder.von(Verteiler.ich), isNull);
    expect(Postfach(neu).status.faellig(b.code), isTrue);
  });

  test('Ohne das Passwort erfährt man nichts, und jede Änderung fällt auf', () {
    final s = Sicherung.erstellen(konto, a.tresor);
    final datei = s.verschliessen(passwort);
    for (final wort in ['Fabian', 'example', a.code, 'daten', s.umzug]) {
      expect(enthaelt(datei, utf8.encode(wort)), isFalse, reason: wort);
    }
    // Zweimal dasselbe sieht jedes Mal anders aus.
    final noch = s.verschliessen(passwort);
    expect(enthaelt(noch, datei.sublist(25, 60)), isFalse);

    void falsch(Uint8List d, String p) =>
        expect(() => Sicherung.oeffnen(d, p), throwsA(isA<SicherungsFehler>()));
    falsch(datei, '7K2M-9QXD-4TRW-H6PA-BCDE-FGHK');
    falsch(datei, '');
    falsch(datei, 'geheim123');
    for (var i = 0; i < datei.length; i += i < 80 ? 1 : 997) {
      falsch(veraendert(datei, i, i % 8), passwort);
    }
    for (final laenge in [0, 1, 20, 21, 48, 49, 65, datei.length - 1]) {
      falsch(datei.sublist(0, laenge), passwort);
    }
    falsch(Uint8List.fromList([...datei, 0]), passwort);
    falsch(Tresor.zufall(5000), passwort);
    bericht.zeile('OK  Sicherung: falsches Passwort und Veränderungen erkannt');
  });

  test('Eine untergeschobene Datei schmuggelt nichts in den Tresor', () {
    // Der Angreifer kennt hier sogar das Passwort.
    final salz = Uint8List(16), nonce = Uint8List(12);
    final kopf = utf8.encode('FUCHSBAU-SICHERUNG-1\n');
    Uint8List bauen(Object? inhalt) => Uint8List.fromList([
          ...kopf,
          ...salz,
          ...nonce,
          ...Aes256GcmSiv(
            key: Uint8List.fromList(
              Hmac(sha256, salz).convert(utf8.encode(passwort)).bytes,
            ),
          ).encrypt(
            nonce: nonce,
            plaintext: utf8.encode(jsonEncode(inhalt)),
            associatedData: kopf,
          ),
        ]);
    final gut = {
      'konto': konto.zuJson()..remove('geheim'),
      'umzug': 'x',
      'daten': {
        for (final name in ['chat/x/y', 'sitzung/x/1', 'ausgang/1', '../boese', 'ich', 'ichx/a', 'ich/code'])
          name: 'QUJD',
      },
    };
    final s = Sicherung.oeffnen(bauen(gut), passwort);
    expect(s.fuerNeuesGeraet.keys, {'ich', 'ich/code', 'umzug/neu'});
    for (final kaputt in [
      null,
      [],
      {...gut, 'konto': null},
      {...gut, 'umzug': 5},
      {...gut, 'daten': {'ich/code': 5}},
      {...gut, 'daten': {'ich/code': '***'}},
    ]) {
      expect(() => Sicherung.oeffnen(bauen(kaputt), passwort),
          throwsA(isA<SicherungsFehler>()));
    }
  });

  test('Passwort: zufällig, und beim Abtippen verzeihend', () {
    final viele = {for (var i = 0; i < 500; i++) Sicherung.neuesPasswort()};
    expect(viele, hasLength(500));
    for (final p in viele) {
      expect(Sicherung.passwortLesen(p), p);
    }
    // Jedes Zeichen kommt ungefähr gleich oft vor.
    final zahl = <String, int>{};
    for (final z in viele.join().replaceAll('-', '').split('')) {
      zahl[z] = (zahl[z] ?? 0) + 1;
    }
    expect(zahl, hasLength(31));
    expect(zahl.values, everyElement(inInclusiveRange(250, 550)));
    expect(Sicherung.passwortLesen(' 7k2m 9qxd4trw\nh6pa-bcde fghj '), passwort);
    for (final falsch in ['', '7K2M', '${passwort}A', passwort.replaceFirst('7', '0')]) {
      expect(Sicherung.passwortLesen(falsch), isNull);
    }
  });
}
