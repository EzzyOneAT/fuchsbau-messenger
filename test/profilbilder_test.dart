// Profilbilder ohne Server: Wer bekommt sie, wann noch einmal, und was
// passiert mit gefälschten Bildern?
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:fuchsbau_messenger/profilbilder.dart';
import 'package:fuchsbau_messenger/verteiler.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

/// Ein buntes Rauschen lässt sich am schlechtesten verkleinern.
Uint8List rauschen(int zahl, [int kante = Profilbilder.kante]) {
  final zufall = Random(zahl);
  final punkte = Uint8List.fromList([
    for (var i = 0; i < kante * kante * 4; i++)
      i % 4 == 3 ? 255 : zufall.nextInt(256),
  ]);
  return Profilbilder.packen(punkte.buffer, kante, kante);
}

void main() {
  late Bericht bericht;
  late Geraet a, b;
  late Postfach pa, pb;
  late DateTime jetzt;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('profilbilder');
  });
  setUp(() async {
    (a, b) = await paar();
    jetzt = DateTime.utc(2026, 12, 26, 12);
    pa = Postfach(a.krypto, uhr: () => jetzt);
    pb = Postfach(b.krypto, uhr: () => jetzt);
  });

  Future<Eingang> zustellen(Postfach an, Geraet von, Umschlag u,
          {bool istKontakt = true}) async =>
      (await an.empfangen(von.code, u.art, base64Decode(u.inhalt),
              istKontakt: istKontakt))
          .$1;

  Future<Eingang> roh(Map<String, dynamic> inhalt, {bool istKontakt = true}) async =>
      zustellen(pb, a, (await pa.stillSchicken(b.code, b.code, inhalt)).single,
          istKontakt: istKontakt);

  Future<void> bestaetigen() async => zustellen(
        pa,
        b,
        (await pb.stillSchicken(
                a.code, a.code, pb.profilbilder.bestaetigung(a.code)))
            .single,
      );

  test('Auch das schlimmste Bild passt in eine Nachricht', () async {
    final bild = rauschen(1);
    expect(bild.length, lessThanOrEqualTo(5700));
    final s = bildSaeubern(bild);
    expect((s.breite, s.hoehe), (160, 160));
    expect(s.bytes, bild); // nichts mehr zu säubern
    expect(enthaelt(bild, utf8.encode('Exif')), isFalse);
    await pa.profilbilder.setzen(bild, [b.code]);
    final u = (await pa.verteilen(pa.profilbilder, b.code)).single;
    expect(u.inhalt.length, lessThan(16000)); // Grenze am Server
    bericht.zeile('OK  Größtes Profilbild: ${bild.length} Bytes, '
        'verschlüsselt ${u.inhalt.length} von 16000 Zeichen');
  });

  test('Schicken, bestätigen, ändern, entfernen', () async {
    final eins = rauschen(1), zwei = rauschen(2);
    expect(pa.profilbilder.faellig(b.code), isFalse);
    await pa.profilbilder.setzen(eins, [b.code]);
    expect(await zustellen(pb, a, (await pa.verteilen(pa.profilbilder, b.code)).single),
        Eingang.profilbild);
    expect(pb.profilbilder.von(a.code), eins);
    expect(pb.chat(a.code), isEmpty); // im Chat steht davon nichts
    // Nicht noch einmal, bevor eine Antwort da sein kann.
    expect(await pa.verteilen(pa.profilbilder, b.code), isEmpty);
    await bestaetigen();
    jetzt = jetzt.add(const Duration(days: 40));
    expect(pa.profilbilder.faellig(b.code), isFalse);

    await pa.profilbilder.setzen(zwei, [b.code]);
    await zustellen(pb, a, (await pa.verteilen(pa.profilbilder, b.code)).single);
    expect(pb.profilbilder.von(a.code), zwei);
    // Zurück zum alten, noch vor der Bestätigung für das neue.
    await pa.profilbilder.setzen(eins, [b.code]);
    await zustellen(pb, a, (await pa.verteilen(pa.profilbilder, b.code)).single);
    expect(pb.profilbilder.von(a.code), eins);

    await pa.profilbilder.setzen(null, []);
    await zustellen(pb, a, (await pa.verteilen(pa.profilbilder, b.code)).single);
    expect(pb.profilbilder.von(a.code), isNull);
    await bestaetigen();
    expect(pa.profilbilder.faellig(b.code), isFalse);
  });

  test('Verloren gegangen: nach 24 Stunden noch einmal', () async {
    await pa.profilbilder.setzen(rauschen(1), [b.code]);
    await pa.verteilen(pa.profilbilder, b.code); // kommt nie an
    jetzt = jetzt.add(const Duration(hours: 23, minutes: 59));
    expect(pa.profilbilder.faellig(b.code), isFalse);
    jetzt = jetzt.add(const Duration(minutes: 2));
    await pa.aufraeumen();
    expect(pa.ausgang, isEmpty);
    // Auch nach einem Neustart der App.
    pa = Postfach(a.krypto, uhr: () => jetzt);
    expect(await pa.verteilen(pa.profilbilder, b.code), hasLength(1));
    // Verstellte Uhr: lieber einmal zu viel als nie mehr.
    jetzt = jetzt.subtract(const Duration(days: 100));
    expect(pa.profilbilder.faellig(b.code), isTrue);
  });

  test('Nur wen ich selbst bestätigt habe, bekommt mein Bild', () async {
    await pa.profilbilder.setzen(rauschen(1), []);
    expect(await pa.verteilen(pa.profilbilder, b.code), isEmpty);
    // Eine Bestätigung, um die niemand gebeten hat, ändert daran nichts.
    await roh({'art': 'neustart'}); // damit B antworten kann
    await bestaetigen();
    expect(pa.profilbilder.faellig(b.code), isFalse);
    await pa.profilbilder.erlauben(b.code);
    expect(pa.profilbilder.faellig(b.code), isTrue);
    await pa.profilbilder.erlauben(b.code, ja: false);
    expect(pa.profilbilder.faellig(b.code), isFalse);
  });

  test('Kontakt entfernt: Bild und Erlaubnis sind weg', () async {
    await pa.profilbilder.setzen(rauschen(1), [b.code]);
    await zustellen(pb, a, (await pa.verteilen(pa.profilbilder, b.code)).single);
    await pb.kontaktVergessen(a.code);
    expect(pb.profilbilder.von(a.code), isNull);
    await pa.kontaktVergessen(b.code);
    expect(a.tresor.namen('profilbild_an/'), isEmpty);
    expect(pa.profilbilder.von(Verteiler.ich), isNotNull);
  });

  test('Fälschungen ändern nichts', () async {
    final echt = rauschen(1);
    await roh(pa.profilbilder.sendung(echt));
    final foto = File('assets/bilder/hintergrund_handy.png').readAsBytesSync();
    final falsche = <String, Object?>{
      'kein Bild': base64Encode(utf8.encode('<script>')),
      'kein Base64': '***',
      'kein Text': 5,
      'leer': '',
      'zu viele Bildpunkte': base64Encode(rauschen(2, 168)),
      'gibt sich als riesig aus': base64Encode(_riesig(echt)),
      'abgeschnitten': base64Encode(echt.sublist(0, 60)),
      'Anfang eines großen Fotos': base64Encode(foto.sublist(0, 5000)),
    };
    for (final MapEntry(key: was, value: bild) in falsche.entries) {
      await expectLater(
        roh({'art': 'profilbild', 'bild': bild}),
        throwsA(isA<KryptoFehler>()),
        reason: was,
      );
      expect(pb.profilbilder.von(a.code), echt, reason: was);
    }
    // Fremde und Umwege über eine Gruppe
    expect(await roh(pa.profilbilder.sendung(rauschen(2)), istKontakt: false),
        Eingang.unerlaubt);
    expect(
      await roh({...pa.profilbilder.sendung(rauschen(2)), 'gruppe': 'Gruppe_AAAA-0001'}),
      Eingang.unerlaubt,
    );
    // Niemand kann sich als „ich“ ausgeben oder ein anderes Bild überschreiben.
    await roh({...pa.profilbilder.sendung(rauschen(2)), 'von': 'ich', 'code': 'ich'});
    expect(pb.profilbilder.von(Verteiler.ich), isNull);
    expect(b.tresor.namen('profilbild/'), ['profilbild/${a.code}']);
    bericht.zeile('OK  ${falsche.length} gefälschte Profilbilder abgelehnt');
  });
}

/// Behauptet 30000 x 30000 Bildpunkte.
Uint8List _riesig(Uint8List jpg) {
  final neu = Uint8List.fromList(jpg);
  for (var i = 0; i < neu.length - 8; i++) {
    if (neu[i] == 0xFF && neu[i + 1] == 0xC0) {
      ByteData.sublistView(neu)
        ..setUint16(i + 5, 30000)
        ..setUint16(i + 7, 30000);
      return neu;
    }
  }
  throw StateError('kein JPEG');
}
