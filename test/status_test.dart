// Der Status ohne Server: Was wird verteilt, was bei Fälschungen?
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:fuchsbau_messenger/status.dart';
import 'package:fuchsbau_messenger/verteiler.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';
import 'profilbilder_test.dart' show rauschen;

void main() {
  late Geraet a, b;
  late Postfach pa, pb;
  setUpAll(LibSignal.init);
  setUp(() async {
    (a, b) = await paar();
    pa = Postfach(a.krypto);
    pb = Postfach(b.krypto);
  });

  Future<Eingang> zustellen(Postfach an, Geraet von, Umschlag u,
          {bool istKontakt = true}) async =>
      (await an.empfangen(von.code, u.art, base64Decode(u.inhalt),
              istKontakt: istKontakt))
          .$1;

  Future<Eingang> roh(Map<String, dynamic> inhalt, {bool istKontakt = true}) async =>
      zustellen(pb, a, (await pa.stillSchicken(b.code, b.code, inhalt)).single,
          istKontakt: istKontakt);

  Future<void> setzen(Status s, [Iterable<String>? kontakte]) =>
      pa.status.setzen(Statusliste.packen(s), kontakte ?? [b.code]);

  test('So steht es neben dem Namen', () {
    expect(const Status().zeile(online: true), 'online');
    expect(const Status(Lage.nichtStoeren).zeile(online: true), 'nicht stören');
    expect(const Status(Lage.abwesend, 'Im Kino').zeile(online: true),
        'abwesend · Im Kino');
    expect(const Status(Lage.abwesend, 'Im Kino').zeile(online: false),
        'offline · Im Kino');
    // Nichts eingestellt braucht auch nichts zu verschicken.
    expect(Statusliste.packen(const Status(Lage.da, '  ')), isNull);
  });

  test('Schicken, bestätigen, ändern, zurücknehmen', () async {
    expect(await pa.verteilen(pa.status, b.code), isEmpty);
    await setzen(const Status(Lage.abwesend, ' Bin  im\nKino 🦊 '));
    expect(await zustellen(pb, a, (await pa.verteilen(pa.status, b.code)).single),
        Eingang.status);
    final da = pb.status.lesen(a.code);
    expect((da.lage, da.text), (Lage.abwesend, 'Bin im Kino 🦊'));
    expect(pb.chat(a.code), isEmpty);
    expect(await pa.verteilen(pa.status, b.code), isEmpty);
    await zustellen(
      pa,
      b,
      (await pb.stillSchicken(a.code, a.code, pb.status.bestaetigung(a.code))).single,
    );
    expect(pa.status.faellig(b.code), isFalse);

    await setzen(const Status());
    await zustellen(pb, a, (await pa.verteilen(pa.status, b.code)).single);
    expect(pb.status.von(a.code), isNull);
    expect(pb.status.lesen(a.code).zeile(online: true), 'online');
  });

  test('Bild und Status stören sich nicht', () async {
    await pa.profilbilder.setzen(rauschen(1), [b.code]);
    await zustellen(pb, a, (await pa.verteilen(pa.profilbilder, b.code)).single);
    await setzen(const Status(Lage.abwesend));
    expect(await pa.verteilen(pa.profilbilder, b.code), isEmpty);
    await zustellen(pb, a, (await pa.verteilen(pa.status, b.code)).single);
    expect(pb.profilbilder.von(a.code), rauschen(1));
    expect(pb.status.lesen(a.code).lage, Lage.abwesend);
  });

  test('Nur wen ich selbst bestätigt habe, bekommt ihn', () async {
    await setzen(const Status(Lage.abwesend), []);
    expect(await pa.verteilen(pa.status, b.code), isEmpty);
    await pa.profilbilder.erlauben(b.code);
    expect(pa.status.faellig(b.code), isTrue);
    await pa.verteilen(pa.status, b.code);
    await setzen(const Status(Lage.nichtStoeren), []);
    await pa.profilbilder.erlauben(b.code, ja: false);
    expect(pa.status.faellig(b.code), isFalse);
  });

  test('Kontakt entfernt: Sein Status ist weg', () async {
    await setzen(const Status(Lage.abwesend));
    await zustellen(pb, a, (await pa.verteilen(pa.status, b.code)).single);
    await pb.kontaktVergessen(a.code);
    await pa.kontaktVergessen(b.code);
    expect(b.tresor.namen('status'), isEmpty);
    expect(a.tresor.namen('status'), ['status/${Verteiler.ich}']);
  });

  test('Nach einem Umzug schickt der andere seinen Status neu', () async {
    await setzen(const Status(Lage.abwesend));
    final u = (await pa.verteilen(pa.status, b.code)).single;
    await zustellen(pb, a, u);
    await zustellen(pa, b,
        (await pb.stillSchicken(a.code, a.code, pb.status.bestaetigung(a.code))).single);
    // B hat ihn verloren, so als käme er aus einer alten Sicherung.
    await b.tresor.transaktion(
        () async => b.tresor.schreiben('status/${a.code}', null));
    await zustellen(pa, b, (await pb.neustart(a.code)).single);
    final spaeter = Postfach(a.krypto,
        uhr: () => DateTime.now().add(const Duration(hours: 25)));
    expect(spaeter.status.faellig(b.code), isTrue);
  });

  test('Fälschungen ändern nichts', () async {
    Map<String, dynamic> sendung(Object? json) => {
          'art': 'status',
          'status': base64Encode(utf8.encode(jsonEncode(json))),
        };
    final echt = Statusliste.packen(const Status(Lage.abwesend, 'echt'))!;
    await roh(pa.status.sendung(echt));
    for (final falsch in <Map<String, dynamic>>[
      sendung([9, 'x']),
      sendung([-1, 'x']),
      sendung(['1', 'x']),
      sendung([1]),
      sendung([1, 'x', 2]),
      sendung([1, 5]),
      sendung([0, '']),
      sendung([1, 'a\nb']),
      sendung([1, 'von rechts \u202e skni']),
      sendung([1, 'A' * 61]),
      sendung([1, 'A' * 9000]),
      sendung({'lage': 1}),
      {'art': 'status', 'status': '***'},
      {'art': 'status', 'status': 7},
      {'art': 'status_ok', 'summe': 7},
    ]) {
      await expectLater(roh(falsch), throwsA(isA<KryptoFehler>()),
          reason: '$falsch');
      expect(pb.status.von(a.code), echt);
    }
    final anderer = pa.status.sendung(Statusliste.packen(const Status(Lage.nichtStoeren)));
    expect(await roh(anderer, istKontakt: false), Eingang.unerlaubt);
    expect(await roh({...anderer, 'gruppe': 'Gruppe_AAAA-0001'}), Eingang.unerlaubt);
    expect(pb.status.von(a.code), echt);
    expect(pb.status.von(Verteiler.ich), isNull);
  });

  test('Auch der längste Text passt in eine Nachricht', () async {
    await setzen(Status(Lage.abwesend, '🦊' * 90));
    expect(pa.status.lesen(Verteiler.ich).text.runes, hasLength(Status.maxText));
    final u = (await pa.verteilen(pa.status, b.code)).single;
    expect(u.inhalt.length, lessThan(16000));
    expect(await zustellen(pb, a, u), Eingang.status);
    expect(pb.status.lesen(a.code).text, '🦊' * Status.maxText);
  });
}
