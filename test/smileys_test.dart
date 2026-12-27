// Smileys: Aus dem Feld wird ein Wort, aus dem Wort wieder ein Bild.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:fuchsbau_messenger/smiley_text.dart';
import 'package:fuchsbau_messenger/smileys.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

void main() {
  test('Zu jedem Namen gibt es ein Bild und eine Zeichnung', () {
    expect(Smileys.alle.toSet(), hasLength(Smileys.alle.length));
    Set<String> dateien(String ordner) => {
          for (final f in Directory(ordner).listSync())
            f.uri.pathSegments.last.split('.').first,
        };
    expect(dateien('assets/smileys'), Smileys.alle.toSet());
    expect(dateien('smileys'), Smileys.alle.toSet());
    for (final name in Smileys.alle) {
      final bild = bildSaeubern(File('assets/smileys/$name.png').readAsBytesSync());
      expect((bild.breite, bild.hoehe), (216, 216), reason: name);
    }
  });

  test('Vom Feld in die Nachricht und zurück', () {
    for (final name in Smileys.alle) {
      final zeichen = Smileys.zeichen(name);
      expect(zeichen, hasLength(1));
      expect(Smileys.ausFeld('a${zeichen}b'), 'a:$name:b');
      expect(Smileys.insFeld('a:$name:b'), 'a${zeichen}b');
    }
    for (final text in [
      'Um 12:30:15 Uhr',
      ':einhorn: :Fuchs: :fuchs ::',
      'https://example.org:8765/:x:',
      'Bis dann 👍🏽 👨‍👩‍👧',
    ]) {
      expect(Smileys.insFeld(text), text);
      expect(Smileys.ausFeld(text), text);
    }
    expect(Smileys.insFeld(':fuchs:fuchs:'), '${Smileys.zeichen('fuchs')}fuchs:');
  });

  test('Nur ein bis drei Smileys allein sind groß', () {
    for (final gross in [':starr:', ':fuchs: :herz::bier:', '👍', '❤️😂', '👨‍👩‍👧🇦🇹']) {
      expect(SmileyText.istGross(gross), isTrue, reason: gross);
    }
    for (final klein in ['', ' ', 'a', '1', 'ok :fuchs:', '👍👍👍👍', ':einhorn:', '*']) {
      expect(SmileyText.istGross(klein), isFalse, reason: klein);
    }
  });

  test('Viele Smileys passen durch den Server, zu viele gehen gar nicht weg', () async {
    await LibSignal.init();
    final (a, b) = await paar();
    final pa = Postfach(a.krypto), pb = Postfach(b.krypto);
    final text = ':fuchs_schreck:' * 515;
    final u = await pa.anKontakt(b.code, text);
    expect(u.inhalt.length, lessThan(16000)); // Grenze am Server
    await pb.empfangen(a.code, u.art, base64Decode(u.inhalt), istKontakt: true);
    expect(pb.chat(a.code).single.text, text);
    await expectLater(
      pa.anKontakt(b.code, ':fuchs_schreck:' * 1000),
      throwsA(isA<KryptoFehler>()),
    );
    expect(pa.chat(b.code), hasLength(1));
  });
}
