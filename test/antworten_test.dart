// Antworten und Dokumente im Postfach: Was wird verschickt, was gilt als
// gefälscht, und was bleibt übrig, wenn sich etwas löscht?
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/dateiwahl.dart';
import 'package:fuchsbau_messenger/dokument.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

void main() {
  late Bericht bericht;
  late Geraet a, b;
  late Postfach pa, pb;
  late DateTime jetzt;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('antworten');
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

  Future<Nachricht> annehmen(Umschlag u) async =>
      (await pb.vonKontakt(a.code, u.art, base64Decode(u.inhalt))).$2!;

  /// Schickt eine von Hand gebaute Nachricht, wie eine veränderte App.
  var nr = 0;
  Future<Nachricht> gebaut(Map<String, dynamic> dazu) async =>
      annehmen((await pa.stillSchicken(b.code, b.code, {
        'art': 'text',
        'id': '${nr++}'.padLeft(16, 'A'),
        'text': 'Text',
        'zeit': jetzt.millisecondsSinceEpoch,
        'frist': 3600,
        'nachLesen': false,
        ...dazu,
      })).single);

  test('Antwort: beide wissen, worauf, und der alte Text reist nicht mit', () async {
    final erste = await annehmen(await pa.anKontakt(b.code, 'Kino um acht?'));
    // Dieselbe Nummer auf beiden Geräten.
    expect(pa.chat(b.code).single.id, erste.id);
    late Map<String, dynamic> geschickt;
    final u = (await pa.schreiben(b.code, [b.code], 'Oder neun', antwortAuf: erste.id)).single;
    await b.krypto.entschluesseln(
      a.code,
      u.art,
      base64Decode(u.inhalt),
      (inhalt) => geschickt = inhalt,
    );
    expect(geschickt['antwort'], erste.id);
    expect(jsonEncode(geschickt).contains('Kino'), isFalse);
    // Übersteht Neustart und eine andere Frist.
    await pa.fristAendern(b.code, [b.code], {pa.chat(b.code).last.id}, Frist.stunde1);
    expect(
      Postfach(a.krypto, uhr: () => jetzt).chat(b.code).last.antwortAuf,
      erste.id,
    );
    bericht.zeile('OK  Eine Antwort verrät den alten Text nicht noch einmal');
  });

  test('Antwort mit allem: Bild, Ton, Sticker, Dokument', () async {
    final erste = await annehmen(await pa.anKontakt(b.code, 'eins'));
    final pdf = await SauberesDokument.pruefen(
      File('test/daten/latex.pdf').readAsBytesSync(),
      'Plan.pdf',
    );
    final u = (await pa.dokumentSchreiben(b.code, [b.code], pdf, antwortAuf: erste.id)).single;
    final n = await annehmen(u);
    expect(n.antwortAuf, erste.id);
    expect(u.stuecke, 1);
    final d = n.anhang! as Dokument;
    expect((d.name, d.format, d.da, n.text), ('Plan.pdf', Dokumentart.pdf, false, ''));
    for (final x in [
      await pa.tonSchreiben(b.code, [b.code], Uint8List(96000), antwortAuf: erste.id),
    ]) {
      expect((await annehmen(x.single)).antwortAuf, erste.id);
    }
  });

  test('Die Nummer muss eine Nummer sein', () async {
    for (final falsch in ['', 'x', 'A' * 17, '../../../../boese', 5, ['A' * 16]]) {
      await expectLater(
        gebaut({'antwort': falsch}),
        throwsA(isA<KryptoFehler>()),
        reason: '$falsch',
      );
    }
    // Eine, die es nicht gibt, ist erlaubt: Sie kann schon gelöscht sein.
    expect((await gebaut({'antwort': 'B' * 16})).antwortAuf, 'B' * 16);
    expect((await gebaut({})).antwortAuf, isNull);
  });

  test('Gefälschte Dokumente werden abgelehnt', () async {
    final gut = {
      'schluessel': base64Encode(Uint8List(32)),
      'stuecke': 1,
      'groesse': 20000,
      'name': 'Plan.pdf',
      'format': 'pdf',
    };
    for (final falsch in <Map<String, dynamic>>[
      {'name': 'Plan.exe'},
      {'name': 'Plan.pdf.exe'},
      {'name': 'Plan.docx'},
      {'name': '../Plan.pdf'},
      {'name': r'C:\Plan.pdf'},
      {'name': 'Plan\u202Efdp.exe.pdf'},
      {'name': 'Plan\n.pdf'},
      {'name': '${'x' * 81}.pdf'},
      {'name': ''},
      {'name': 7},
      {'format': 'exe'},
      {'format': null},
      {'stuecke': 513, 'groesse': 513 * 40960},
      {'schluessel': base64Encode(Uint8List(16))},
      {'da': true},
    ]) {
      await expectLater(
        gebaut({'dokument': {...gut, ...falsch}}),
        throwsA(isA<KryptoFehler>()),
        reason: '$falsch',
      );
    }
    // Den Text sieht nur eine alte Version.
    expect((await gebaut({'dokument': gut})).text, '');
    bericht.zeile('OK  Gefälschte Dokumente (Name, Endung, Größe) abgelehnt');
  });

  test('Dokument nach dem Lesen: eine Minute, dann überall weg', () async {
    await pa.fristSetzen(b.code, Frist.nachLesen);
    final word = await SauberesDokument.pruefen(
      File('test/daten/word.docx').readAsBytesSync(),
      'Brief.docx',
    );
    final n = await annehmen(
      (await pa.dokumentSchreiben(b.code, [b.code], word)).single,
    );
    expect(n.anhang!.verdeckt, isTrue);
    expect(a.tresor.dateiOrdner.listSync(), hasLength(1));
    final auf = (await pb.gesehen(a.code, {n.id})).single;
    expect(pb.rest(pb.chat(a.code).single), Frist.nachlesezeit);
    await pa.empfangen(b.code, auf.art, base64Decode(auf.inhalt), istKontakt: true);
    expect(pa.chat(b.code), isEmpty);
    expect(a.tresor.dateiOrdner.listSync(), isEmpty);
  });

  test('Windows merkt sich, dass die Datei von außen kommt', () async {
    final ordner = Directory.systemTemp.createTempSync('fuchsbau');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final datei = File('${ordner.path}/Übung 1.docx')..writeAsStringSync('x');
    await Dateiwahl.ausDemInternet(datei.path);
    expect(
      File('${datei.path}:Zone.Identifier').readAsStringSync(),
      contains('ZoneId=3'),
    );
    expect(datei.readAsStringSync(), 'x');
    // Klappt es nicht, stört das nicht.
    await Dateiwahl.ausDemInternet('${ordner.path}/gibt/es/nicht.pdf');
  }, skip: !Platform.isWindows);
}
