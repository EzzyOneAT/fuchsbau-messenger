// Hier greifen wir unsere eigene Verschlüsselung an.
// Jeder Test ist bestanden, wenn der Angriff SCHEITERT.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/krypto/code_bindung.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

// Doppelte Nachrichten melden „schon verarbeitet“, alles andere einen Fehler.
final abgewehrt = throwsA(anyOf(isA<KryptoFehler>(), isA<SchonVerarbeitet>()));

void main() {
  late Bericht bericht;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('krypto');
  });

  group('Grundlagen', () {
    test('Hin und her schreiben klappt, auch Emojis und lange Texte', () async {
      final (a, b) = await paar();
      await schicken(a, b, 'Hallo 🦊 äöüß');
      await schicken(b, a, 'x' * 1000);
      await schicken(a, b, '🦊' * 500);
      for (var i = 0; i < 20; i++) {
        await (i.isEven ? schicken(a, b, 'Nr. $i') : schicken(b, a, 'Nr. $i'));
      }
      bericht.zeile('OK  Normales Schreiben (23 Nachrichten)');
    });

    test('Ohne Einmal-Schlüssel klappt es auch', () async {
      final (a, b) = await paar(mitEinmal: false);
      await schicken(a, b, 'Hallo');
      await schicken(b, a, 'Hallo zurück');
    });

    test('Beide beginnen gleichzeitig eine Sitzung', () async {
      final (a, b) = await paar();
      await b.krypto.sitzungAufbauen(a.code, a.buendel());
      final g1 = await a.krypto.textVerschluesseln(b.code, 'von A');
      final g2 = await b.krypto.textVerschluesseln(a.code, 'von B');
      expect(await b.krypto.textEntschluesseln(a.code, g1.art, g1.bytes), 'von A');
      expect(await a.krypto.textEntschluesseln(b.code, g2.art, g2.bytes), 'von B');
      await schicken(a, b, 'geht');
      await schicken(b, a, 'weiter');
    });

    test('Verlorene und vertauschte Nachrichten stören nicht', () async {
      final (a, b) = await paar();
      await schicken(a, b, 'Start');
      await schicken(b, a, 'ok');
      final eins = await a.krypto.textVerschluesseln(b.code, 'eins');
      await a.krypto.textVerschluesseln(b.code, 'geht verloren');
      final drei = await a.krypto.textVerschluesseln(b.code, 'drei');
      expect(await b.krypto.textEntschluesseln(a.code, drei.art, drei.bytes), 'drei');
      expect(await b.krypto.textEntschluesseln(a.code, eins.art, eins.bytes), 'eins');
    });

    test('FUX-Code: App und Server rechnen gleich', () {
      // Die Vergleichswerte stammen aus messenger_server.py.
      final p1 = Uint8List.fromList([5, for (var i = 0; i < 32; i++) i]);
      final p2 = Uint8List.fromList([5, ...List.filled(32, 255)]);
      expect(codeAusSchluesselSofort(p1), 'FUX-7TQH-34K5-AJRB-6Y92');
      expect(codeAusSchluesselSofort(p2), 'FUX-3N5C-VWB2-P733-UX88');
    });

    test('Sicherheitsnummer ist auf beiden Geräten gleich', () async {
      final (a, b) = await paar();
      final nummer = a.krypto.sicherheitsnummer(b.code)!;
      expect(nummer, matches(RegExp(r'^\d{60}$')));
      expect(b.krypto.sicherheitsnummer(a.code), nummer);
      final (c, d) = await paar();
      expect(c.krypto.sicherheitsnummer(d.code), isNot(nummer));
    });
  });

  group('Angriff: mitlesen', () {
    test('Der Klartext steht nirgends im Geheimtext', () async {
      final (a, b) = await paar();
      const text = 'STRENG-GEHEIM-12345';
      for (var i = 0; i < 5; i++) {
        final g = await schicken(a, b, text);
        expect(enthaelt(g.bytes, utf8.encode(text)), isFalse);
        expect(enthaelt(g.bytes, utf8.encode('GEHEIM')), isFalse);
      }
      bericht.zeile('OK  Klartext taucht im Geheimtext nicht auf');
    });

    test('Zweimal derselbe Text sieht komplett anders aus', () async {
      final (a, b) = await paar();
      await schicken(a, b, 'Start');
      await schicken(b, a, 'Start');
      final g1 = await schicken(a, b, 'gleich');
      final g2 = await schicken(a, b, 'gleich');
      // Der Kopf (Schlüssel, Zähler) ähnelt sich, der Inhalt darf es nicht:
      // Kein 16-Byte-Block des verschlüsselten Inhalts kommt zweimal vor.
      final inhalt = g1.bytes.sublist(g1.bytes.length - 8 - 256, g1.bytes.length - 8);
      for (var i = 0; i + 16 <= inhalt.length; i += 16) {
        expect(enthaelt(g2.bytes, inhalt.sublist(i, i + 16)), isFalse);
      }
      bericht.zeile('OK  Gleicher Text ergibt jedes Mal anderen Geheimtext');
    });

    test('Die Länge verrät kurze Texte nicht', () async {
      final (a, b) = await paar();
      await schicken(a, b, 'Start');
      await schicken(b, a, 'Start');
      final ja = await schicken(a, b, 'ja');
      final nein = await schicken(a, b, 'nein, auf gar keinen Fall!');
      expect((ja.bytes.length - nein.bytes.length).abs(), lessThan(4));
      expect(Krypto.entpolstern(Krypto.polstern([1, 0, 0])), [1, 0, 0]);
      expect(Krypto.entpolstern(Krypto.polstern([])), isEmpty);
      expect(Krypto.polstern(List.filled(255, 7)).length, 256);
      expect(Krypto.polstern(List.filled(256, 7)).length, 512);
      bericht.zeile('OK  „ja“ und „nein, auf gar keinen Fall!“ sind gleich lang');
    });

    test('Ein Fremder kann eine abgefangene Nachricht nicht öffnen', () async {
      final (a, b) = await paar();
      final (c, _) = await paar();
      final g = await a.krypto.textVerschluesseln(b.code, 'nur für B');
      await c.krypto.kontaktMerken(a.code, a.krypto.identitaet);
      await expectLater(
        c.krypto.textEntschluesseln(a.code, g.art, g.bytes),
        abgewehrt,
      );
      bericht.zeile('OK  Fremdes Gerät kann abgefangene Nachricht nicht öffnen');
    });
  });

  group('Angriff: fälschen', () {
    test('Kein veränderter Text kommt durch', () async {
      final (a, b) = await paar();
      final erste = await a.krypto.textVerschluesseln(b.code, 'erste');

      // Teil 1: die erste Nachricht einer Sitzung. Die eigentliche Nachricht
      // steckt hier in einem Umschlag, der nur beim Sitzungsaufbau hilft.
      // Signal schützt den Umschlag selbst nicht mit einer Prüfsumme. Darum
      // darf eine Veränderung DORT durchgehen, aber nur, wenn der Text
      // unverändert ist und die Nachricht nicht zweimal ankommt.
      var umschlag = 0;
      for (var i = 0; i < erste.bytes.length; i++) {
        // Jeder Versuch bekommt eine frische Kopie von B.
        final opfer = Krypto.laden(Tresor.imSpeicher(b.tresor.kopie()))!;
        try {
          final k = await opfer.textEntschluesseln(
              a.code, erste.art, veraendert(erste.bytes, i, i % 8));
          expect(k, 'erste', reason: 'Byte $i hat den Text verändert!');
          await expectLater(
            opfer.textEntschluesseln(a.code, erste.art, erste.bytes),
            abgewehrt,
            reason: 'Byte $i: kam zweimal an',
          );
          umschlag++;
        } on SchonVerarbeitet {
          // Als alt erkannt und ignoriert.
        } on KryptoFehler {
          // Abgelehnt. So soll es sein.
        }
      }
      bericht.zeile('OK  ${erste.bytes.length} veränderte Erstnachrichten: '
          '0-mal falscher Text, 0-mal doppelt ($umschlag-mal nur der Umschlag)');
      expect(umschlag, lessThan(10));

      // Teil 2: alle weiteren Nachrichten. Hier ist jedes Bit geschützt.
      expect(await b.krypto.textEntschluesseln(a.code, erste.art, erste.bytes), 'erste');
      await schicken(b, a, 'ok');
      final normal = await a.krypto.textVerschluesseln(b.code, 'normal');
      expect(normal.art, 2);
      var versuche = 0;
      final durch = <String>[];
      for (var i = 0; i < normal.bytes.length; i++) {
        for (var bit = 0; bit < 8; bit++) {
          versuche++;
          try {
            await b.krypto.textEntschluesseln(
                a.code, normal.art, veraendert(normal.bytes, i, bit));
            durch.add('Byte $i Bit $bit');
          } on SchonVerarbeitet {
            // Als alt erkannt und ignoriert.
          } on KryptoFehler {
            // Abgelehnt.
          }
        }
      }
      bericht.zeile('${durch.isEmpty ? 'OK' : '!!'}  $versuche Fälschungen normaler '
          'Nachrichten, durchgekommen: ${durch.length} $durch');
      expect(durch, isEmpty);
      // Die echte Nachricht kommt danach trotzdem noch an.
      expect(await b.krypto.textEntschluesseln(a.code, normal.art, normal.bytes), 'normal');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('Zufallsmüll und abgeschnittene Nachrichten werden abgelehnt', () async {
      final (a, b) = await paar();
      await schicken(a, b, 'Start');
      await schicken(b, a, 'Start');
      final g = await a.krypto.textVerschluesseln(b.code, 'echt');
      for (var i = 0; i < g.bytes.length; i += 7) {
        await expectLater(
          b.krypto.textEntschluesseln(a.code, g.art, g.bytes.sublist(0, i)),
          abgewehrt,
        );
      }
      for (var i = 0; i < 300; i++) {
        await expectLater(
          b.krypto.textEntschluesseln(a.code, 2 + i % 2, Tresor.zufall(1 + i * 3)),
          abgewehrt,
        );
      }
      expect(await b.krypto.textEntschluesseln(a.code, g.art, g.bytes), 'echt');
      bericht.zeile('OK  300 Müll-Pakete und alle Kürzungen abgelehnt');
    });

    test('Dieselbe Nachricht zweimal schicken geht nicht', () async {
      final (a, b) = await paar();
      final erste = await schicken(a, b, 'Überweise 10 Euro');
      await expectLater(
        b.krypto.textEntschluesseln(a.code, erste.art, erste.bytes),
        abgewehrt,
      );
      await schicken(b, a, 'ok');
      final zweite = await schicken(a, b, 'Noch einmal 10 Euro');
      await expectLater(
        b.krypto.textEntschluesseln(a.code, zweite.art, zweite.bytes),
        abgewehrt,
      );
      bericht.zeile('OK  Wiederholte Nachrichten abgelehnt');
    });

    test('Wiederholung ohne Einmal-Schlüssel, nach vergessener Sitzung', () async {
      final (a, b) = await paar(mitEinmal: false);
      final g = await schicken(a, b, 'alt');
      // Kontakt gelöscht und neu hinzugefügt: Die Sitzung ist weg.
      await b.krypto.kontaktVergessen(a.code);
      await b.krypto.kontaktMerken(a.code, a.krypto.identitaet);
      await expectLater(
        b.krypto.textEntschluesseln(a.code, g.art, g.bytes),
        abgewehrt,
      );
      bericht.zeile('OK  Auch alte Erstnachrichten lassen sich nicht wiederholen');
    });

    test('Falscher Absender fällt auf', () async {
      final (a, b) = await paar();
      final c = await Geraet.neu();
      await b.krypto.kontaktMerken(c.code, c.krypto.identitaet);
      final g = await a.krypto.textVerschluesseln(b.code, 'von A');
      // Der Server behauptet, die Nachricht käme von C.
      await expectLater(
        b.krypto.textEntschluesseln(c.code, g.art, g.bytes),
        abgewehrt,
      );
      bericht.zeile('OK  Server kann keinen falschen Absender eintragen');
    });
  });

  group('Angriff: böser Server tauscht Schlüssel', () {
    test('Fremder Schlüssel passt nicht zum Code', () async {
      final a = await Geraet.neu();
      final b = await Geraet.neu();
      final spion = await Geraet.neu();
      expect(await a.krypto.kontaktMerken(b.code, spion.krypto.identitaet), isFalse);
      expect(a.krypto.identitaetVon(b.code), isNull);
      await expectLater(a.krypto.textVerschluesseln(b.code, 'geheim'), abgewehrt);
      await expectLater(
        a.krypto.sitzungAufbauen(b.code, spion.buendel()),
        abgewehrt,
      );
      // Auch später lässt sich der Schlüssel nicht mehr austauschen.
      expect(await a.krypto.kontaktMerken(b.code, b.krypto.identitaet), isTrue);
      expect(await a.krypto.kontaktMerken(b.code, spion.krypto.identitaet), isFalse);
      expect(await a.krypto.kontaktMerken(b.code, Uint8List(0)), isFalse);
      bericht.zeile('OK  Untergeschobene Identität erkannt');
    });

    test('Ausgetauschte Teile im Schlüsselbündel fallen auf', () async {
      final a = await Geraet.neu();
      final b = await Geraet.neu();
      final spion = await Geraet.neu();
      await a.krypto.kontaktMerken(b.code, b.krypto.identitaet);
      for (final teil in ['identitaet', 'signiert', 'kyber_dauer']) {
        final falsch = b.buendel(mitEinmal: false)
          ..[teil] = spion.buendel(mitEinmal: false)[teil];
        await expectLater(
          a.krypto.sitzungAufbauen(b.code, falsch),
          abgewehrt,
          reason: teil,
        );
      }
      final falsch = b.buendel()..['kyber_einmal'] = spion.buendel()['kyber_einmal'];
      await expectLater(a.krypto.sitzungAufbauen(b.code, falsch), abgewehrt);
      for (final kaputt in <Map<String, dynamic>>[
        {},
        {'identitaet': 'x'},
        b.buendel()..remove('signiert'),
      ]) {
        await expectLater(a.krypto.sitzungAufbauen(b.code, kaputt), abgewehrt);
      }
      expect(await a.krypto.hatSitzung(b.code), isFalse);
      bericht.zeile('OK  Gefälschte Schlüsselbündel erkannt (Unterschrift)');
    });

    test('Falscher Einmal-Schlüssel: Spion kann trotzdem nicht mitlesen', () async {
      // Einmal-Schlüssel sind nicht unterschrieben (auch bei Signal nicht).
      final a = await Geraet.neu();
      final b = await Geraet.neu();
      final spion = await Geraet.neu();
      await a.krypto.kontaktMerken(b.code, b.krypto.identitaet);
      await spion.krypto.kontaktMerken(a.code, a.krypto.identitaet);
      final falsch = b.buendel()..['einmal'] = spion.buendel()['einmal'];
      await a.krypto.sitzungAufbauen(b.code, falsch);
      final g = await a.krypto.textVerschluesseln(b.code, 'geheim');
      await expectLater(
        spion.krypto.textEntschluesseln(a.code, g.art, g.bytes),
        abgewehrt,
      );
      bericht.zeile('OK  Falscher Einmal-Schlüssel hilft dem Spion nicht');
    });

    test('Nachricht von unbekanntem Schlüssel wird nie angenommen', () async {
      final b = await Geraet.neu();
      final spion = await Geraet.neu();
      await spion.krypto.kontaktMerken(b.code, b.krypto.identitaet);
      await spion.krypto.sitzungAufbauen(b.code, b.buendel());
      final g = await spion.krypto.textVerschluesseln(b.code, 'Ich bin dein Freund');
      await expectLater(
        b.krypto.textEntschluesseln(spion.code, g.art, g.bytes),
        abgewehrt,
      );
      // … und auch nicht unter dem Namen eines echten Kontakts.
      final a = await Geraet.neu();
      await b.krypto.kontaktMerken(a.code, a.krypto.identitaet);
      await expectLater(
        b.krypto.textEntschluesseln(a.code, g.art, g.bytes),
        abgewehrt,
      );
      bericht.zeile('OK  Spion kann sich nicht als Kontakt ausgeben');
    });
  });

  group('Angriff: Handy gestohlen', () {
    test('Alte Nachrichten bleiben geheim', () async {
      final (a, b) = await paar();
      final abgefangen = <Geheimtext>[];
      for (var i = 0; i < 5; i++) {
        abgefangen.add(await schicken(a, b, 'alt $i'));
        await schicken(b, a, 'ok');
      }
      // Der Dieb hat ALLE Schlüssel von B und jeden alten Geheimtext.
      final dieb = Krypto.laden(Tresor.imSpeicher(b.tresor.kopie()))!;
      for (final g in abgefangen) {
        await expectLater(
          dieb.textEntschluesseln(a.code, g.art, g.bytes),
          abgewehrt,
        );
      }
      bericht.zeile('OK  Dieb mit allen Schlüsseln kann alte Nachrichten nicht lesen');
    });

    test('Nach kurzer Zeit sind auch neue Nachrichten wieder geheim', () async {
      final (a, b) = await paar();
      await schicken(a, b, 'Start');
      await schicken(b, a, 'Start');
      final dieb = Krypto.laden(Tresor.imSpeicher(b.tresor.kopie()))!;
      // Direkt nach dem Diebstahl kann er mitlesen. Das ist unvermeidbar.
      final sofort = await schicken(a, b, 'sofort');
      final k = await dieb.textEntschluesseln(a.code, sofort.art, sofort.bytes);
      expect(k, 'sofort');
      // Die beiden schreiben weiter und tauschen dabei neue Schlüssel aus.
      for (var i = 0; i < 3; i++) {
        await schicken(b, a, 'weiter');
        await schicken(a, b, 'weiter');
      }
      final spaeter = await schicken(a, b, 'später');
      await expectLater(
        dieb.textEntschluesseln(a.code, spaeter.art, spaeter.bytes),
        abgewehrt,
      );
      bericht.zeile('OK  Sitzung heilt sich nach einem Diebstahl selbst');
    });
  });

  group('Tresor (Datei am Gerät)', () {
    late Directory ordner;
    setUp(() => ordner = Directory.systemTemp.createTempSync('tresor'));
    tearDown(() => ordner.deleteSync(recursive: true));

    test('Überlebt Neustart, verrät nichts, erkennt Veränderungen', () async {
      final datei = File('${ordner.path}/tresor.bin');
      final schluessel = Tresor.zufall(32);
      final a = await Krypto.neu(await Tresor.oeffnen(datei, schluessel));
      final b = await Geraet.neu();
      await a.kontaktMerken(b.code, b.krypto.identitaet);
      await b.krypto.kontaktMerken(a.code, a.identitaet);
      await a.sitzungAufbauen(b.code, b.buendel());

      // „Neustart“: neu aus der Datei laden und weiterschreiben.
      final wieder = Krypto.laden(await Tresor.oeffnen(datei, schluessel))!;
      expect(wieder.code, a.code);
      final g = await wieder.textVerschluesseln(b.code, 'nach Neustart');
      expect(await b.krypto.textEntschluesseln(a.code, g.art, g.bytes), 'nach Neustart');

      final bytes = datei.readAsBytesSync();
      expect(enthaelt(bytes, utf8.encode('kontakt')), isFalse);
      expect(enthaelt(bytes, utf8.encode(a.code)), isFalse);
      await expectLater(
        Tresor.oeffnen(datei, Tresor.zufall(32)),
        throwsA(isA<LibSignalException>()),
      );
      final zufall = Random(1);
      for (var i = 0; i < 200; i++) {
        final kaputt = File('${ordner.path}/kaputt.bin')
          ..writeAsBytesSync(veraendert(bytes, zufall.nextInt(bytes.length)));
        await expectLater(
          Tresor.oeffnen(kaputt, schluessel),
          throwsA(isA<LibSignalException>()),
        );
      }
      bericht.zeile('OK  Tresor: falscher Schlüssel und 200 Veränderungen abgelehnt');
    });

    test('Fehler in einer Transaktion ändert nichts', () async {
      final tresor = Tresor.imSpeicher();
      await expectLater(
        tresor.transaktion(() async {
          tresor.schreiben('x', Uint8List(1));
          throw StateError('Absturz');
        }),
        throwsStateError,
      );
      expect(tresor.lesen('x'), isNull);
      expect(() => tresor.schreiben('x', null), throwsStateError);
    });

    test('Viele Nachrichten gleichzeitig: kein Schlüssel wird doppelt benutzt', () async {
      final (a, b) = await paar();
      final alle = await Future.wait([
        for (var i = 0; i < 30; i++) a.krypto.textVerschluesseln(b.code, 'Nr. $i'),
      ]);
      final texte = <String>{};
      for (final g in alle) {
        texte.add(await b.krypto.textEntschluesseln(a.code, g.art, g.bytes));
      }
      expect(texte.length, 30);
      bericht.zeile('OK  30 gleichzeitige Nachrichten, jede mit eigenem Schlüssel');
    });
  });

  test('Schlüssel werden jede Woche gewechselt', () async {
    final a = await Geraet.neu();
    expect(await a.krypto.schluesselNachfuellen(einmal: 10, dauer: 1), isNull);
    final spaeter = DateTime.now().add(const Duration(days: 8));
    final neu = await a.krypto
        .schluesselNachfuellen(einmal: 10, dauer: 1, jetzt: spaeter);
    expect(neu!.keys, containsAll(['signiert', 'kyber_dauer']));
    expect(neu.containsKey('einmal'), isFalse);
  });

  test('Schlüssel durchprobieren: Wie lange dauert das?', () async {
    // 1. Den AES-256-Schlüssel des Tresors raten.
    final echt = Tresor.zufall(32);
    final nonce = Tresor.zufall(12);
    final geheim = Aes256GcmSiv(key: echt).encrypt(
      nonce: nonce,
      plaintext: utf8.encode('Treffer'),
      associatedData: [],
    );
    var versuche = 0;
    var treffer = 0;
    final uhr = Stopwatch()..start();
    while (uhr.elapsedMilliseconds < 3000) {
      versuche++;
      try {
        Aes256GcmSiv(key: Tresor.zufall(32))
            .decrypt(nonce: nonce, ciphertext: geheim, associatedData: []);
        treffer++;
      } on LibSignalException {
        // daneben
      }
    }
    final proSekunde = versuche * 1000 / uhr.elapsedMilliseconds;
    expect(treffer, 0);
    const sekundenProJahr = 31557600.0;
    double jahre(double moeglich, double tempo) =>
        moeglich / 2 / tempo / sekundenProJahr;
    String hoch(double zahl) =>
        '10^${(log(zahl) / ln10).toStringAsFixed(1)} Jahre';
    final aes = pow(2.0, 256).toDouble();
    bericht.zeile('Raten: $versuche Schlüssel in 3 s, $treffer Treffer '
        '(${proSekunde.round()} pro Sekunde)');
    bericht.zeile('AES-256 mit diesem PC: ${hoch(jahre(aes, proSekunde))}');
    bericht.zeile('AES-256 mit 10^18 Versuchen pro Sekunde: ${hoch(jahre(aes, 1e18))}');

    // 2. Einen zweiten Schlüssel mit demselben FUX-Code suchen.
    final uhr2 = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      codeAusSchluesselSofort(Tresor.zufall(33));
    }
    final codeTempo = 5000 / uhr2.elapsedMilliseconds;
    final codes = pow(31.0, 16).toDouble();
    bericht.zeile('Ein FUX-Code: ${uhr2.elapsedMilliseconds ~/ 5} ms Rechenzeit');
    bericht.zeile('FUX-Code fälschen mit diesem PC: '
        '${hoch(codes / codeTempo / sekundenProJahr)}');
    bericht.zeile('FUX-Code fälschen mit 10^9 Codes pro Sekunde (Rechenzentrum): '
        '${hoch(codes / 1e9 / sekundenProJahr)}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
