// Anrufe: Tonformat, Schlüssel und Ablauf, noch ohne Server. Der ganze Weg mit
// Server und Spion steht in boeser_server_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/adpcm.dart';
import 'package:fuchsbau_messenger/anruf.dart';
import 'package:fuchsbau_messenger/code.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/krypto/anruf_schluessel.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:libsignal/libsignal.dart';

import 'anruf_hilfe.dart';

const a = 'FUX-AAAA-AAAA-AAAA-AAAA';
const b = 'FUX-BBBB-BBBB-BBBB-BBBB';
const c = 'FUX-CCCC-CCCC-CCCC-CCCC';

/// Ein Gerät, das seine Nachrichten direkt an die anderen gibt.
class App {
  App(this.geraet, this.alle) {
    alle.add(this);
  }
  final String geraet;
  final List<App> alle;
  final ton = FalschesGeraet();
  final meldungen = <String>[];
  final geschickt = <(Map<String, dynamic>, Duration)>[];
  final raeume = <String>[];
  bool leise = false;
  bool vorne = true;

  late final Anrufe anrufe = Anrufe(
    schicken: (an, inhalt, gilt) {
      geschickt.add((inhalt, gilt));
      // Wie beim Server: kommt etwas später und als neues JSON an.
      final roh = jsonEncode(inhalt);
      for (final app in alle) {
        if (kontoVon(app.geraet) != an) continue;
        scheduleMicrotask(() => app.anrufe
            .empfangen(geraet, jsonDecode(roh) as Map<String, dynamic>));
      }
    },
    oeffnen: (raum, seite) async {
      raeume.add('$seite $raum');
      return null;
    },
    meinGeraet: () => geraet,
    melden: meldungen.add,
    darfKlingeln: () => !leise,
    vorne: () => vorne,
    geraet: ton,
  );
  AnrufStand? get stand => anrufe.laufend?.stand;
  List<Object?> get gesagt => [for (final (i, _) in geschickt) i['was']];
}

Future<void> kurz() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  setUpAll(LibSignal.init);

  group('Tonformat', () {
    test('Jeder Rahmen ist gleich groß, und man versteht ihn gut', () {
      for (final laut in [0.0, 0.01, 0.3, 1.0]) {
        final klein = Adpcm();
        var signal = 0.0;
        var fehler = 0.0;
        for (var nr = 0; nr < 20; nr++) {
          final rein = ton(laut);
          final rahmen = klein.verkleinern(rein);
          expect(rahmen, hasLength(Adpcm.bytes));
          final raus = Adpcm.vergroessern(rahmen);
          for (var i = 0; nr > 0 && i < rein.length; i++) {
            signal += pow(rein[i], 2);
            fehler += pow(rein[i] - raus[i], 2);
          }
        }
        expect(fehler, lessThanOrEqualTo(laut == 0 ? 20 * 640 * 100 : signal / 100));
      }
    });

    test('Unsinn stürzt nicht ab', () {
      final zufall = Random(1);
      for (var i = 0; i < 5000; i++) {
        final rahmen = Uint8List.fromList(
          List.generate(Adpcm.bytes, (_) => zufall.nextInt(256)),
        );
        try {
          expect(Adpcm.vergroessern(rahmen), hasLength(Adpcm.werte));
        } on FormatException {
          expect(rahmen[2], greaterThan(88));
        }
      }
      expect(() => Adpcm.vergroessern(Uint8List(3)), throwsFormatException);
      expect(() => Adpcm().verkleinern(Int16List(3)), throwsArgumentError);
    });
  });

  group('Schlüssel', () {
    final s1 = Tresor.zufall(32);
    final s2 = Tresor.zufall(32);
    AnrufSchluessel ende(bool anrufer, {String id = 'x', Uint8List? salz}) =>
        AnrufSchluessel(
          id: id,
          salzAnrufer: s1,
          salzAngerufener: salz ?? s2,
          binAnrufer: anrufer,
        );

    test('Beide verstehen sich, und jedes Paket ist gleich groß', () {
      final (x, y) = (ende(true), ende(false));
      expect(x.raum, y.raum);
      expect(x.raum, matches(RegExp(r'^[0-9a-f]{64}$')));
      final klein = Adpcm();
      final gesehen = <String>{};
      for (final laut in [0.0, 1.0, 0.0, 0.2]) {
        final rahmen = klein.verkleinern(ton(laut));
        final hin = x.verschliessen(rahmen);
        final her = y.verschliessen(rahmen);
        expect(hin, hasLength(348));
        expect(her, hasLength(348));
        expect(y.oeffnen(hin), rahmen);
        expect(x.oeffnen(her), rahmen);
        // Gleicher Ton sieht nie zweimal gleich aus, auch nicht je Richtung.
        expect(gesehen.add('${hin.sublist(8)}'), isTrue);
        expect(gesehen.add('${her.sublist(8)}'), isTrue);
      }
    });

    test('Gefälscht, wiederholt, vertauscht, fremd: alles wird verworfen', () {
      final (x, y) = (ende(true), ende(false));
      final rahmen = Adpcm().verkleinern(ton(1));
      final p1 = x.verschliessen(rahmen);
      final p2 = x.verschliessen(rahmen);
      for (var i = 0; i < p1.length; i++) {
        expect(y.oeffnen(Uint8List.fromList(p1)..[i] ^= 1), isNull, reason: '$i');
      }
      expect(x.oeffnen(p1), isNull); // zurückgespiegelt
      expect(y.oeffnen(p2), rahmen);
      expect(y.oeffnen(p2), isNull); // noch einmal
      expect(y.oeffnen(p1), isNull); // zu spät
      expect(y.oeffnen(p1.sublist(1)), isNull);
      expect(y.oeffnen([...p1, 0]), isNull);
      expect(y.oeffnen(const []), isNull);
      final p3 = x.verschliessen(rahmen);
      expect(ende(false, id: 'y').oeffnen(p3), isNull);
      expect(ende(false, salz: Tresor.zufall(32)).oeffnen(p3), isNull);
      expect(ende(false, id: 'y').raum, isNot(x.raum));
      expect(y.oeffnen(p3), rahmen); // Das echte geht danach immer noch.
    });
  });

  group('Ablauf', () {
    late List<App> alle;
    late App anna;
    late App ben;
    setUp(() {
      alle = [];
      anna = App(a, alle);
      ben = App(b, alle);
    });
    tearDown(() {
      for (final app in alle) {
        app.anrufe.abbrechen();
        expect(app.ton.an, isFalse);
      }
    });

    test('Anrufen, annehmen, auflegen', () async {
      await anna.anrufe.anrufen(b);
      await kurz();
      expect(anna.stand, AnrufStand.klingeltDort);
      expect(ben.stand, AnrufStand.klingelt);
      expect(anna.ton.rufe, ['erlauben', 'freizeichen']);
      expect(ben.ton.rufe, ['klingeln laut']); // Das Mikrofon ist noch aus.
      await ben.anrufe.annehmen();
      await kurz();
      expect(anna.ton.an, isTrue);
      expect(ben.ton.an, isTrue);
      final raum = anna.raeume.single.substring(2);
      expect(anna.raeume, ['0 $raum']);
      expect(ben.raeume, ['1 $raum']);
      ben.anrufe.auflegen();
      await kurz();
      expect(anna.anrufe.laufend, isNull);
      expect(anna.ton.an, isFalse);
      expect(ben.ton.an, isFalse);
      expect(anna.gesagt, ['start', 'vergeben']);
      expect(ben.gesagt, ['klingelt', 'annehmen', 'ende']);
      // Keine alte Nachricht soll später noch irgendwo klingeln.
      for (final (_, gilt) in [...anna.geschickt, ...ben.geschickt]) {
        expect(gilt, lessThanOrEqualTo(const Duration(seconds: 45)));
      }
    });

    test('Ohne mein „Annehmen“ geht das Mikrofon nie an', () async {
      await anna.anrufe.anrufen(b);
      await kurz();
      final id = anna.anrufe.laufend!.id;
      final salz = base64Encode(Tresor.zufall(32));
      for (final inhalt in <Map<String, dynamic>>[
        {'was': 'vergeben', 'id': id, 'geraet': b},
        {'was': 'annehmen', 'id': id, 'salz': salz},
        {'was': 'klingelt', 'id': id},
        {'was': 'start', 'id': id, 'salz': salz},
      ]) {
        ben.anrufe.empfangen(a, {'art': 'anruf', ...inhalt});
        await kurz();
        expect(ben.stand, AnrufStand.klingelt, reason: '$inhalt');
        expect(ben.ton.rufe, ['klingeln laut']);
      }
    });

    test('Fremde und Unsinn ändern nichts', () async {
      await anna.anrufe.anrufen(b);
      await kurz();
      final id = anna.anrufe.laufend!.id;
      final salz = base64Encode(Tresor.zufall(32));
      // Clara kennt sogar die Nummer. Es ist trotzdem nicht ihr Anruf.
      for (final was in ['annehmen', 'ablehnen', 'ende', 'vergeben', 'klingelt']) {
        anna.anrufe.empfangen(c, {'was': was, 'id': id, 'salz': salz, 'geraet': a});
        ben.anrufe.empfangen(c, {'was': was, 'id': id, 'salz': salz, 'geraet': b});
      }
      for (final wert in [null, 1, '', 'x' * 32, 'A' * 32, id.toUpperCase(), [], {}]) {
        for (final was in ['start', 'annehmen', 'ende', wert]) {
          anna.anrufe.empfangen(b, {'was': was, 'id': wert, 'salz': wert});
        }
        for (final s in [wert, '=' * 44, 'A' * 44]) {
          anna.anrufe.empfangen(b, {'was': 'start', 'id': id, 'salz': s});
          anna.anrufe.empfangen(b, {'was': wert, 'id': id, 'salz': s});
        }
        anna.anrufe.empfangen(b, {'was': 'annehmen', 'id': id, 'salz': wert});
      }
      await kurz();
      expect(anna.stand, AnrufStand.klingeltDort);
      expect(ben.stand, AnrufStand.klingelt);
      expect(anna.ton.an || ben.ton.an, isFalse);
    });

    test('Ablehnen, auch gleich in der Meldung', () async {
      ben.vorne = false;
      await anna.anrufe.anrufen(b);
      await kurz();
      expect(ben.ton.rufe, ['klingeln laut melden']);
      ben.ton.ablehnenInDerMeldung!();
      await kurz();
      expect(anna.anrufe.laufend, isNull);
      expect(ben.anrufe.laufend, isNull);
      expect(anna.meldungen, ['Der Anruf wurde abgelehnt.']);
      // Ein alter Knopf beendet keinen neuen Anruf.
      final alt = ben.ton.ablehnenInDerMeldung!;
      await anna.anrufe.anrufen(b);
      await kurz();
      alt();
      expect(ben.stand, AnrufStand.klingelt);
    });

    test('Besetzt: Das laufende Gespräch merkt nichts davon', () async {
      final clara = App(c, alle);
      await anna.anrufe.anrufen(b);
      await kurz();
      await ben.anrufe.annehmen();
      await kurz();
      await clara.anrufe.anrufen(b);
      await kurz();
      expect(clara.anrufe.laufend, isNull);
      expect(clara.meldungen, ['Gerade besetzt.']);
      expect(ben.anrufe.laufend!.partner, a);
      expect(ben.ton.an, isTrue);
      // Er soll später sehen, dass sie angerufen hat.
      expect(clara.geschickt.last.$1['verpasst'], isA<int>());
      expect(clara.geschickt.last.$2, Frist.laengste);
    });

    test('Beide rufen sich gleichzeitig an: Es wird EIN Gespräch', () async {
      for (var i = 0; i < 8; i++) {
        await Future.wait([anna.anrufe.anrufen(b), ben.anrufe.anrufen(a)]);
        await kurz();
        await kurz();
        expect(anna.anrufe.laufend!.id, ben.anrufe.laufend!.id);
        expect(anna.ton.an && ben.ton.an, isTrue);
        expect(anna.raeume.last.substring(2), ben.raeume.last.substring(2));
        expect(anna.raeume.last[0], isNot(ben.raeume.last[0]));
        anna.anrufe.auflegen();
        await kurz();
        expect(ben.anrufe.laufend, isNull);
      }
      expect(anna.meldungen + ben.meldungen, isEmpty);
    });

    test('Zwei Geräte klingeln, nur eines bekommt das Gespräch', () async {
      final pc = App('$b/2', alle);
      await anna.anrufe.anrufen(b);
      await kurz();
      expect([ben.stand, pc.stand], [AnrufStand.klingelt, AnrufStand.klingelt]);
      // Beide tippen im selben Moment.
      await Future.wait([pc.anrufe.annehmen(), ben.anrufe.annehmen()]);
      await kurz();
      expect([ben.ton.an, pc.ton.an]..sort((x, _) => x ? 1 : -1), [false, true]);
      expect(anna.ton.an, isTrue);
      expect([ben, pc].where((h) => h.anrufe.laufend != null), hasLength(1));
      anna.anrufe.auflegen();
      await kurz();
      expect(ben.anrufe.laufend ?? pc.anrufe.laufend, isNull);

      // Lehnt eines ab, hört auch das andere auf.
      await anna.anrufe.anrufen(b);
      await kurz();
      pc.anrufe.auflegen();
      await kurz();
      expect(ben.anrufe.laufend, isNull);
    });

    test('Abgebrochen: Es hört auf zu klingeln und gilt als verpasst', () async {
      await anna.anrufe.anrufen(b);
      await kurz();
      anna.anrufe.auflegen();
      await kurz();
      expect(ben.anrufe.laufend, isNull);
      expect(anna.geschickt.last.$1['verpasst'], isA<int>());
    });

    test('Verpasstes zählt nur, solange die App nicht vorne ist', () async {
      for (final (vorne, anzahl) in [(true, 0), (false, 1), (false, 2)]) {
        ben.vorne = vorne;
        await anna.anrufe.anrufen(b);
        await kurz();
        anna.anrufe.auflegen();
        await kurz();
        expect(ben.anrufe.verpasste, anzahl);
      }
    });

    test('Erlaubnis kommt erst nach dem Auflegen: Es bleibt alles aus', () async {
      final antwort = Completer<void>();
      ben.ton.wartet = antwort.future;
      await anna.anrufe.anrufen(b);
      await kurz();
      unawaited(ben.anrufe.annehmen());
      await kurz();
      anna.anrufe.auflegen();
      await kurz();
      expect(ben.anrufe.laufend, isNull);
      antwort.complete();
      await kurz();
      expect(ben.ton.rufe.last, 'stopp');
      expect(ben.gesagt, isNot(contains('annehmen')));
    });

    test('Mikrofon verboten oder kaputt', () async {
      anna.ton.erlaubt = false;
      await anna.anrufe.anrufen(b);
      expect(anna.anrufe.laufend, isNull);
      expect(anna.gesagt, isEmpty);
      expect(anna.meldungen, ['Ohne Mikrofon geht es nicht.']);

      anna.ton.erlaubt = true;
      ben.ton.erlaubt = false;
      await anna.anrufe.anrufen(b);
      await kurz();
      await ben.anrufe.annehmen();
      await kurz();
      expect(ben.anrufe.laufend ?? anna.anrufe.laufend, isNull);

      ben.ton
        ..erlaubt = true
        ..heil = false;
      await anna.anrufe.anrufen(b);
      await kurz();
      await ben.anrufe.annehmen();
      await kurz();
      expect(ben.anrufe.laufend ?? anna.anrufe.laufend, isNull);
      expect(ben.meldungen.last, 'Kein Mikrofon.');
    });

    test('Nicht stören: Es klingelt nicht, aber man sieht den Anruf', () async {
      ben
        ..leise = true
        ..vorne = false;
      await anna.anrufe.anrufen(b);
      await kurz();
      expect(ben.ton.rufe, ['klingeln']);
      expect(ben.stand, AnrufStand.klingelt);
    });

    test('Kommt kein Ton an, ist nach kurzer Zeit Schluss', () async {
      anna.anrufe.geduld = const Duration(milliseconds: 200);
      await anna.anrufe.anrufen(b);
      await kurz();
      await ben.anrufe.annehmen();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(anna.anrufe.laufend ?? ben.anrufe.laufend, isNull);
      expect(anna.meldungen.single, contains('abgerissen'));
    });
  });
}
