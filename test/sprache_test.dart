// Ist die englische Liste vollständig? Fehlt ein Text, steht er in der App
// plötzlich auf Deutsch da.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/anruf.dart';
import 'package:fuchsbau_messenger/bild_seite.dart';
import 'package:fuchsbau_messenger/dokument.dart';
import 'package:fuchsbau_messenger/englisch.dart';
import 'package:fuchsbau_messenger/farben.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/neues.dart';
import 'package:fuchsbau_messenger/schrift.dart';
import 'package:fuchsbau_messenger/sprache.dart';
import 'package:fuchsbau_messenger/status.dart';

const _text = r"(?:'(?:[^'\\\n]|\\.)*'\s*)+";

/// Aus dem Code wird der Text: Teile zusammenkleben, \n und \' auflösen.
String _lesen(String code) => [
      for (final m in RegExp(r"'((?:[^'\\\n]|\\.)*)'").allMatches(code)) m[1]!,
    ].join().replaceAll(r'\n', '\n').replaceAll(r"\'", "'");

Iterable<String> _nach(String anfang, String code) =>
    RegExp('$anfang\\s*($_text)').allMatches(code).map((m) => _lesen(m[1]!));

void main() {
  tearDown(() => spracheWechseln(Sprache.deutsch, 'de'));

  final quellen = {
    for (final datei in Directory('lib').listSync(recursive: true).whereType<File>())
      if (!datei.path.endsWith('englisch.dart'))
        datei.path: datei.readAsStringSync().replaceAll('\r', ''),
  };
  final server = File('server/messenger_server.py').readAsStringSync();
  // {1} statt {MAX_NAME}: Was dort steht, kennt nur der Server.
  final zahlen = {
    for (final m in RegExp(r'^(MAX_\w+) = (\d+)', multiLine: true).allMatches(server))
      m[1]!: m[2]!,
  };
  final vomServer = {
    for (final m in RegExp(r'(?:fehler\(geraet,|ablehnen\()\s*f?"([^"]*)"').allMatches(server))
      m[1]!.replaceAllMapped(RegExp(r'\{(\w+)\}'), (n) => zahlen[n[1]] ?? '?'),
  };

  test('Jeder Text steht in der englischen Liste', () {
    final fehlt = <String>{
      for (final MapEntry(key: pfad, value: code) in quellen.entries) ...[
        for (final t in _nach(r'(?<![\w.])tr\(', code))
          if (!englisch.containsKey(t)) '$pfad: $t',
        // Fehler übersetzen sich erst beim Anzeigen.
        for (final t in _nach(r'\w+Fehler(?:\.enthaelt)?\(', code))
          if (!englisch.containsKey(t) && !t.contains(r'$')) '$pfad: $t',
      ],
      for (final t in vomServer)
        if (!englisch.containsKey(t)) 'Server: $t',
    };
    expect(vomServer.length, greaterThan(25));
    expect(fehlt, isEmpty);
    spracheWechseln(Sprache.englisch, 'de');
    for (final (deutsch, text) in [
      for (final a in AnrufStand.values) (a.name, a.text),
      for (final f in Frist.values) (f.name, f.text),
      for (final s in Schrift.values) (s.name, s.text),
      for (final l in Lage.values) (l.name, l.wort),
      for (final f in Farbschema.values) (f.name, f.text),
    ]) {
      expect(
        englisch.values.contains(text) || {'Fuchsbau', 'Axolotl'}.contains(text),
        isTrue,
        reason: '$deutsch: $text',
      );
    }
  });

  test('In der Liste steht nichts Überflüssiges, und die Lücken passen', () {
    final alles = {
      for (final code in quellen.values) ..._nach('', code),
      ...vomServer,
    };
    final stelle = RegExp(r'\{\d\}');
    Set<String> luecken(String t) => {for (final m in stelle.allMatches(t)) m[0]!};
    for (final MapEntry(key: deutsch, value: text) in englisch.entries) {
      expect(alles.contains(deutsch), isTrue, reason: 'Gibt es nicht mehr: $deutsch');
      expect(text.trim(), isNotEmpty, reason: deutsch);
      expect(luecken(text), luecken(deutsch), reason: deutsch);
      expect('\n'.allMatches(text).length, '\n'.allMatches(deutsch).length,
          reason: deutsch);
      expect(text, isNot(matches('[äöüßÄÖÜ„]')), reason: deutsch);
    }
  });

  test('Automatisch: Deutsch auf deutschen Geräten, sonst Englisch', () {
    expect(tr('Abbrechen'), 'Abbrechen');
    for (final (wahl, geraet, text) in [
      (Sprache.automatisch, 'de', 'Abbrechen'),
      (Sprache.automatisch, 'en', 'Cancel'),
      (Sprache.automatisch, 'fr', 'Cancel'),
      (Sprache.deutsch, 'en', 'Abbrechen'),
      (Sprache.englisch, 'de', 'Cancel'),
    ]) {
      spracheWechseln(wahl, geraet);
      expect(tr('Abbrechen'), text, reason: '$wahl $geraet');
      expect(spracheWechseln(wahl, geraet), isFalse); // nichts mehr zu tun
    }
    expect(groesseText(4200000), '4.2 MB');
    expect(restText(const Duration(hours: 23)), '23 h left');
    // Ein Name darf aussehen wie eine Lücke.
    expect(tr('{1} heißt jetzt {2}.', ['{2}', 'Ben']), '{2} is now called Ben.');
    // Unbekanntes bleibt, zum Beispiel von einem neueren Server.
    expect(tr('Ganz neu {1}'), 'Ganz neu {1}');
    // Aus einem anderen Isolate: Übersetzt wird erst hier.
    expect(DokumentFehler.enthaelt('Makros').text,
        'Blocked for security reasons: The document contains macros.');
    spracheWechseln(Sprache.deutsch, 'en');
    expect(groesseText(4200000), '4,2 MB');
    expect(DokumentFehler.enthaelt('Makros').text,
        'Aus Sicherheitsgründen gesperrt: Das Dokument enthält Makros.');
  });

  test('Was ist neu: auf Englisch gleich viel wie auf Deutsch', () {
    List<(String, int)> lesen(String name) => [
          for (final n in neuesLesen(File('assets/$name.txt').readAsStringSync()))
            (n.version, '• '.allMatches(n.text).length),
        ];
    expect(lesen('neues_englisch'), lesen('neues'));
  });
}
