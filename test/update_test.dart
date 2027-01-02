// Updates ohne Server: gefälschte Angaben, und das Ersetzen unter Windows.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/sprache.dart';
import 'package:fuchsbau_messenger/update.dart';
import 'package:fuchsbau_messenger/version.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

void main() {
  late Bericht bericht;
  late IdentityKeyPair geheim;
  late String schluessel;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('update');
    geheim = IdentityKeyPair.generate();
    schluessel = base64Encode(geheim.publicKey);
  });

  const angaben = UpdateAngaben(12, '1.2.0', 'Schöner „Fuchs“', {
    'android': UpdateDatei(1000, 'abc'),
    'windows': UpdateDatei(2000, 'def'),
  });

  test('Echte Angaben kommen unverändert an', () {
    final d = UpdateAngaben.pruefen(angaben.unterschreiben(geheim), schluessel)!;
    expect((d.nummer, d.name, d.neues), (12, '1.2.0', 'Schöner „Fuchs“'));
    expect(d.dateien['windows']!.groesse, 2000);
    expect(d.dateien['android']!.sha256, 'abc');
  });

  test('Was neu ist, steht auf Deutsch und Englisch drin', () {
    addTearDown(() => spracheWechseln(Sprache.deutsch, 'de'));
    String text(UpdateAngaben a) =>
        UpdateAngaben.pruefen(a.unterschreiben(geheim), schluessel)!.text;
    const beides = UpdateAngaben(12, '1.2.0', 'Neu', {}, neuesEnglisch: 'New');
    expect(text(beides), 'Neu');
    spracheWechseln(Sprache.englisch, 'de');
    expect(text(beides), 'New');
    expect(text(angaben), 'Schöner „Fuchs“'); // besser als gar nichts
    // Versionen vor 0.14.0 kannten das Feld noch nicht.
    final alt = jsonDecode(angaben.unterschreiben(geheim)['angaben']!) as Map
      ..remove('neues_englisch');
    final paket = {
      'angaben': jsonEncode(alt),
      'unterschrift': base64Encode(geheim.sign(
        message: utf8.encode('Fuchsbau-Update-1\n${jsonEncode(alt)}'),
      )),
    };
    expect(UpdateAngaben.pruefen(paket, schluessel)!.neuesEnglisch, '');
  });

  test('Gefälschte Angaben werden abgelehnt', () {
    final echt = angaben.unterschreiben(geheim);
    final fremder = IdentityKeyPair.generate();
    final text = echt['angaben']!;
    final falsche = <String, Map<String, dynamic>>{
      'fremder Schlüssel': angaben.unterschreiben(fremder),
      'andere Nummer': {...echt, 'angaben': text.replaceFirst('12', '13')},
      'andere Prüfsumme': {...echt, 'angaben': text.replaceFirst('abc', 'abd')},
      'Leerzeichen': {...echt, 'angaben': '$text '},
      'Unterschrift fehlt': {'angaben': text},
      'Unterschrift leer': {...echt, 'unterschrift': ''},
      'Unterschrift Unsinn': {...echt, 'unterschrift': 'äöü'},
      'Unterschrift Nullen': {...echt, 'unterschrift': base64Encode(List.filled(64, 0))},
      // Eine Unterschrift über denselben Text, aber für etwas anderes.
      'ohne Kennwort davor': {
        'angaben': text,
        'unterschrift': base64Encode(geheim.sign(message: utf8.encode(text))),
      },
      'leer': {},
      'falsche Art': {'angaben': 5, 'unterschrift': []},
    };
    for (final MapEntry(key: name, value: paket) in falsche.entries) {
      expect(UpdateAngaben.pruefen(paket, schluessel), isNull, reason: name);
    }
    // Ohne eingebauten Schlüssel gibt es gar keine Updates.
    expect(UpdateAngaben.pruefen(echt, ''), isNull);
    // Auch richtig unterschriebener Unsinn schadet nicht.
    for (final groesse in [0, -1, 1 << 40]) {
      final d = UpdateAngaben(13, 'x', '', {'android': UpdateDatei(groesse, '')});
      expect(UpdateAngaben.pruefen(d.unterschreiben(geheim), schluessel), isNull);
    }
    bericht.zeile('OK  ${falsche.length} gefälschte Update-Angaben abgelehnt');
  });

  test('Versionsnummer in der App und in pubspec.yaml sind gleich', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $versionsName+$versionsNummer'),
    );
  });

  group('Ersetzen unter Windows', () {
    final gebaut = Directory('build/windows/x64/runner/Release').absolute;
    final fehlt = File('${gebaut.path}/fuchsbau_messenger.exe').existsSync()
        ? false
        : 'Erst mit neue_version.bat eine fertige Version bauen';

    Future<int> ersetzen(Directory ziel) async => (await Process.run(
          '${gebaut.path}/fuchsbau_messenger.exe',
          ['--ersetzen', '0', ziel.path], // 0: nicht warten, nicht starten
        ))
            .exitCode;

    test('Alles Neue kommt an, Fremdes bleibt liegen', () async {
      final ziel = Directory.systemTemp.createTempSync('Fuchsbau Prüfung');
      addTearDown(() => ziel.deleteSync(recursive: true));
      File('${ziel.path}/fuchsbau_messenger.exe').writeAsStringSync('alt');
      File('${ziel.path}/Urlaub.jpg').writeAsStringSync('mein Foto');
      expect(await ersetzen(ziel), 0);
      for (final f in gebaut.listSync(recursive: true).whereType<File>()) {
        final neu = File('${ziel.path}${f.path.substring(gebaut.path.length)}');
        expect(neu.readAsBytesSync(), f.readAsBytesSync(), reason: f.path);
      }
      expect(File('${ziel.path}/Urlaub.jpg').readAsStringSync(), 'mein Foto');
      final reste = ziel.listSync(recursive: true).where((f) => f.path.endsWith('.neu'));
      expect(reste, isEmpty);
      bericht.zeile('OK  Windows-Update ersetzt nur die eigenen Dateien');
    }, skip: fehlt);

    test('Falscher Ordner: Es passiert nichts', () async {
      final ziel = Directory.systemTemp.createTempSync('leer');
      addTearDown(() => ziel.deleteSync(recursive: true));
      expect(await ersetzen(ziel), isNot(0));
      expect(ziel.listSync(), isEmpty);
    }, skip: fehlt);
  });
}
