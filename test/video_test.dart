// Prüft, dass aus Videos alles Versteckte verschwindet und kein Bild sich
// ändert, und dass kaputte oder gefährliche Dateien nichts anrichten.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/dateien.dart';
import 'package:fuchsbau_messenger/film_seite.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/mp4.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/quelle.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

Uint8List daten(String name) => File('test/daten/$name').readAsBytesSync();
Future<Film> lesen(Uint8List bytes) => Film.lesen(BytesQuelle(bytes));
Future<Uint8List> alles(Quelle q) => q.lesen(0, q.laenge);

Matcher fehler(String text) =>
    throwsA(isA<FilmFehler>().having((f) => f.text, 'text', contains(text)));

void main() {
  late Bericht bericht;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('videos');
  });

  test('Ort, Datum, Titel und Programm sind weg, auch aus den Bildern', () async {
    for (final name in ['geheim.mp4', 'hdr.mp4']) {
      final alt = daten(name);
      final neu = await alles(await (await lesen(alt)).saeubern());
      for (final wort in ['GEHEIM', '+48.2082', 'Lavf']) {
        expect(enthaelt(alt, ascii.encode(wort)), isTrue, reason: wort);
        expect(enthaelt(neu, ascii.encode(wort)), isFalse, reason: wort);
      }
      // Schreibt der Encoder mitten zwischen die Bilder:
      final programm = ascii.encode(name == 'hdr.mp4' ? 'x265' : 'x264');
      expect(enthaelt(alt, programm), isTrue);
      expect(enthaelt(neu, programm), isFalse);
    }
    bericht.zeile('OK  Videos: Ort, Datum, Titel und Programm entfernt');
  });

  // Diese Ergebnisse wurden einmal mit ffmpeg verglichen: Jedes Bild ist
  // Bildpunkt für Bildpunkt gleich wie im Original.
  test('Bild und Ton bleiben unverändert', () async {
    const geprueft = {
      'geheim.mp4':
          'b268c11af9bf2c7bb1bb381ddf52b4781ccd3aadd7192048287581807c86483d',
      'hdr.mp4':
          'cab13d1c72df437313eb83f78e3e9572333a75eb256ab97cd0714c84d20ccd58',
    };
    for (final MapEntry(key: name, value: summe) in geprueft.entries) {
      final neu = await alles(await (await lesen(daten(name))).saeubern());
      expect('${sha256.convert(neu)}', summe, reason: name);
      // Beim Empfänger läuft es noch einmal durch und bleibt gleich.
      expect(await alles(await (await lesen(neu)).saeubern()), neu);
    }
  });

  test('Liest Größe, Drehung, Länge und Format', () async {
    final a = await lesen(daten('geheim.mp4'));
    expect((a.breite, a.hoehe, a.drehung), (108, 192, 90));
    expect((a.dauer.inSeconds, a.h265, a.tonFehlt), (4, false, false));
    expect(a.bilderProSekunde, closeTo(15, 0.5));
    expect([for (final s in a.schnitte) s.inSeconds], [0, 1, 2, 3]);
    final b = await lesen(daten('hdr.mp4'));
    expect((b.breite, b.hoehe, b.drehung, b.h265), (192, 108, 0, true));
  });

  test('Kürzen: Was weggeschnitten ist, kommt nicht versteckt mit', () async {
    final film = await lesen(daten('geheim.mp4'));
    final ganz = await film.saeubern();
    const zwei = Duration(seconds: 2);
    final teil = await film.saeubern(von: zwei, bis: const Duration(seconds: 3));
    expect(teil.dauer, const Duration(seconds: 1));
    expect(teil.laenge, lessThan(ganz.laenge ~/ 2));
    // Dazwischen kann kein Video beginnen: Es gilt die Stelle davor.
    final schief = await film.saeubern(
      von: const Duration(milliseconds: 2700),
      bis: const Duration(seconds: 3),
    );
    expect(await alles(schief), await alles(teil));

    // Schon am Handy gekürzt: Die versteckten Bilder davor bleiben auch weg.
    final vorher = await lesen(daten('geschnitten.mp4'));
    expect(vorher.schnitte.first, greaterThan(Duration.zero));
    final danach = await vorher.saeubern();
    expect(danach.dauer, lessThan(vorher.dauer));
    expect((await lesen(await alles(danach))).schnitte.first, Duration.zero);
    bericht.zeile('OK  Videos: Weggeschnittenes ist wirklich weg');
  });

  test('Verkleinert: neue Bilder mit dem Ton vom Original', () async {
    final film = await lesen(daten('geheim.mp4'));
    const von = Duration(seconds: 1), bis = Duration(seconds: 3);
    final klein = await lesen(await alles(await film.saeubern(von: von, bis: bis)));
    final neu = await film.mitBildern(klein, von, bis).saeubern();
    expect(neu.dauer, const Duration(seconds: 2));
    // Der Ton stammt aus derselben Stelle wie vorher.
    expect(neu.laenge, closeTo((await klein.saeubern()).laenge, 400));
  });

  test('Lesen an beliebigen Stellen, wie es ein Player macht', () async {
    final video = await (await lesen(daten('geheim.mp4'))).saeubern();
    final ganz = await alles(video);
    final zufall = Random(7);
    for (var i = 0; i < 300; i++) {
      final ab = zufall.nextInt(ganz.length);
      final anzahl = zufall.nextInt(ganz.length - ab + 1);
      expect(await video.lesen(ab, anzahl), ganz.sublist(ab, ab + anzahl));
    }
    await expectLater(video.lesen(ganz.length, 1), throwsA(isA<QuelleFehler>()));
    await expectLater(video.lesen(-1, 1), throwsA(isA<QuelleFehler>()));
  });

  test('Fremde Formate: klarer Fehlertext', () async {
    await expectLater(lesen(daten('zerteilt.mp4')), fehler('ungewöhnlich'));
    await expectLater(lesen(utf8.encode('Das ist gar kein Video.')), fehler('MP4'));
    await expectLater(lesen(Uint8List(0)), fehler('beschädigt'));
    await expectLater(lesen(daten('latex.pdf')), fehler('MP4'));
    final halb = daten('geheim.mp4');
    await expectLater(
      lesen(Uint8List.sublistView(halb, 0, halb.length ~/ 2)),
      throwsA(isA<FilmFehler>()),
    );
  });

  test('6000 beschädigte Videos: nie ein Absturz, nie eine Hängepartie', () async {
    final zufall = Random(2027);
    var abgelehnt = 0;
    for (final name in ['geheim.mp4', 'hdr.mp4']) {
      final roh = daten(name);
      final moov = () {
        for (var i = 4;; i++) {
          if (ascii.decode(roh.sublist(i, i + 4), allowInvalid: true) == 'moov') {
            return i;
          }
        }
      }();
      for (var n = 0; n < 3000; n++) {
        final b = Uint8List.fromList(roh);
        for (var k = zufall.nextInt(4); k >= 0; k--) {
          // Meistens dort, wo die Angaben stehen.
          final wo = zufall.nextInt(5) == 0
              ? zufall.nextInt(b.length)
              : moov + zufall.nextInt(b.length - moov);
          final was = zufall.nextInt(3);
          final bis = min(b.length, wo + (was == 2 ? 4 : 1));
          b.fillRange(wo, bis, was == 0 ? zufall.nextInt(256) : 255);
        }
        final uhr = Stopwatch()..start();
        try {
          final video = await (await lesen(b)).saeubern();
          await alles(video);
        } on FilmFehler {
          abgelehnt++;
        }
        expect(uhr.elapsedMilliseconds, lessThan(3000));
      }
    }
    expect(abgelehnt, greaterThan(1000));
    bericht.zeile('OK  6000 beschädigte Videos, $abgelehnt davon abgelehnt, kein Absturz');
  });

  group('Verschlüsselt auf der Festplatte', () {
    late Directory ordner;
    setUp(() => ordner = Directory.systemTemp.createTempSync('fuchs_video'));
    tearDown(() => ordner.deleteSync(recursive: true));

    Videodatei angaben(Uint8List schluessel, int stuecke, int groesse) => Videodatei(
          schluessel: schluessel,
          stuecke: stuecke,
          groesse: groesse,
          da: true,
          breite: 1,
          hoehe: 1,
          dauer: Duration.zero,
        );

    test('Nur die gewünschte Stelle wird entschlüsselt, Fälschungen fallen auf',
        () async {
      final dateien = Dateien(ordner);
      final inhalt = Tresor.zufall(300 * 1000);
      final werte = <double>[];
      final a = await dateien.ablegenAus('x', 'y', BytesQuelle(inhalt), werte.add);
      expect(werte.first, 0);
      final n = angaben(a.schluessel, a.stuecke, inhalt.length);
      final quelle = dateien.oeffnen('x', 'y', n);
      final zufall = Random(3);
      for (var i = 0; i < 100; i++) {
        final ab = zufall.nextInt(inhalt.length);
        final anzahl = zufall.nextInt(inhalt.length - ab + 1);
        expect(await quelle.lesen(ab, anzahl), inhalt.sublist(ab, ab + anzahl));
      }
      await quelle.schliessen();

      final f = dateien.datei('x', 'y');
      f.writeAsBytesSync(veraendert(f.readAsBytesSync(), 3 * Dateien.stueck + 5));
      final falsch = dateien.oeffnen('x', 'y', n);
      expect(await falsch.lesen(0, 1000), inhalt.sublist(0, 1000));
      await expectLater(
        falsch.lesen(3 * Dateien.inhaltProStueck, 10),
        throwsA(isA<QuelleFehler>()),
      );
      await falsch.schliessen();
    });

    test('Löschen während es läuft: spätestens beim Schließen weg', () async {
      final dateien = Dateien(ordner);
      final a = await dateien.ablegen('x', 'y', Tresor.zufall(50000));
      final quelle = dateien.oeffnen('x', 'y', angaben(a.schluessel, a.stuecke, 50000));
      dateien.loeschen('x', 'y');
      await quelle.schliessen();
      expect(ordner.listSync(), isEmpty);
    });
  });

  test('Größen: schätzt, was unter 200 MB passt', () async {
    final film = await lesen(daten('geheim.mp4'));
    ({int bytes, int bitrate})? plan(Qualitaet q, int sekunden) =>
        FilmSeite.schaetzen(film, q, Duration.zero, Duration(seconds: sekunden));
    expect(plan(Qualitaet.original, 4)!.bytes, lessThan(daten('geheim.mp4').length));
    // Eine Minute: die normale Qualität
    expect(plan(Qualitaet.fullHd, 60)!.bitrate, 8000 * 1000);
    expect(plan(Qualitaet.fullHd, 60)!.bytes, closeTo(61.5e6, 1e6));
    // Fünf Minuten: etwas weniger, damit es noch passt
    expect(plan(Qualitaet.fullHd, 300)!.bitrate, inInclusiveRange(4000000, 5000000));
    expect(plan(Qualitaet.fullHd, 300)!.bytes, lessThan(Film.hoechstens));
    // Zehn Minuten: nur noch in HD, eine Stunde gar nicht
    expect(plan(Qualitaet.fullHd, 600), isNull);
    expect(plan(Qualitaet.hd, 600), isNotNull);
    expect(plan(Qualitaet.hd, 3600), isNull);
  });

  test('Dauer als Text', () {
    expect(dauerText(const Duration(seconds: 4)), '0:04');
    expect(dauerText(const Duration(milliseconds: 63600)), '1:04');
    expect(dauerText(const Duration(minutes: 12, seconds: 5)), '12:05');
    expect(dauerText(const Duration(hours: 1, seconds: 9)), '1:00:09');
  });
}
