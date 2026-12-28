// Gruppen ohne Server: Was darf wer, und was passiert mit Fälschungen?
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/gruppe.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:libsignal/libsignal.dart';

import 'krypto_hilfe.dart';

const gid = 'Gruppe_AAAA-0001';

/// Drei Geräte, bei denen jedes mit jedem eine Sitzung hat.
class Runde {
  Runde(this.geraete) : post = [for (final g in geraete) Postfach(g.krypto)];
  final List<Geraet> geraete;
  final List<Postfach> post;

  String code(int i) => geraete[i].code;

  static Future<Runde> neu() async {
    final g = [for (var i = 0; i < 3; i++) await Geraet.neu()];
    for (final x in g) {
      for (final y in g) {
        if (x == y) continue;
        await x.krypto.kontaktMerken(y.code, y.krypto.identitaet);
        await x.krypto.sitzungAufbauen(y.code, y.buendel(mitEinmal: false));
      }
    }
    return Runde(g);
  }

  Map<String, dynamic> liste(int nr, List<int> mitglieder, [String name = 'Runde']) => {
        'art': 'gruppe',
        'gruppe': gid,
        'name': name,
        'nr': nr,
        'mitglieder': [
          for (final i in mitglieder) [code(i), 'Name$i'],
        ],
      };

  /// Verschlüsselt irgendetwas von einem zum anderen.
  Future<(Eingang, Nachricht?, String)> roh(
    int von,
    int an,
    Map<String, dynamic> inhalt, {
    bool istKontakt = true,
  }) async {
    final u = (await post[von].stillSchicken(code(an), code(an), inhalt)).single;
    return zustellen(von, u, istKontakt: istKontakt);
  }

  Future<(Eingang, Nachricht?, String)> zustellen(
    int von,
    Umschlag u, {
    bool istKontakt = true,
  }) =>
      post[geraete.indexWhere((g) => g.code == u.an)].empfangen(
        code(von),
        u.art,
        base64Decode(u.inhalt),
        istKontakt: istKontakt,
      );

  /// 0 ist der Chef. Alle sind beigetreten.
  static Future<Runde> mitGruppe() async {
    final r = await neu();
    final alle = r.liste(1, [0, 1, 2]);
    await r.post[0].gruppen.anlegen(Gruppe.ausNachricht(r.code(0), alle));
    for (final i in [1, 2]) {
      expect((await r.roh(0, i, alle)).$1, Eingang.gruppe);
      expect(r.post[i].gruppen[gid]!.beigetreten, isFalse);
    }
    for (final p in r.post) {
      await p.gruppen.aendern(
        gid,
        (g) => g.mit(beigetreten: true).mitStaenden(
          {for (final m in g.mitglieder) m.code: Dabei.ja},
        ),
      );
    }
    return r;
  }

  Future<List<Umschlag>> schreiben(int von, String text) => post[von].schreiben(
        gid,
        post[von].gruppen[gid]!.empfaenger(code(von)),
        text,
      );

  List<Umschlag> ausgang(int i) =>
      post[i].ausgang.where((u) => u.chat == gid).toList();

  List<String> chat(int i) => [for (final n in post[i].chat(gid)) n.text];
}

void main() {
  late Bericht bericht;
  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('gruppen');
  });

  test('Jeder bekommt einen eigenen Umschlag', () async {
    final r = await Runde.mitGruppe();
    final post = await r.schreiben(1, 'an alle');
    expect({for (final u in post) u.an}, {r.code(0), r.code(2)});
    expect(post[0].inhalt, isNot(post[1].inhalt));
    for (final u in post) {
      expect(u.id.length, lessThanOrEqualTo(40)); // Grenze am Server
      final (eingang, n, ort) = await r.zustellen(1, u);
      expect((eingang, n!.von, ort), (Eingang.nachricht, r.code(1), gid));
    }
    // Ein Umschlag für jemand anderen lässt sich nicht öffnen.
    await expectLater(
      r.post[2].vonKontakt(r.code(1), post[0].art, base64Decode(post[0].inhalt)),
      throwsA(isA<KryptoFehler>()),
    );
    expect(r.chat(0), ['an alle']);
    // Neustart: alles noch da, auch wer sie geschrieben hat.
    final neu = Postfach(r.geraete[2].krypto);
    expect(neu.chat(gid).single.von, r.code(1));
  });

  test('Nur der Chef darf die Gruppe ändern, und nur vorwärts', () async {
    final r = await Runde.mitGruppe();
    // Mitglied 1 will 0 hinauswerfen und selbst Chef sein.
    expect((await r.roh(1, 2, r.liste(9, [1, 2]))).$1, Eingang.unerlaubt);
    expect(r.post[2].gruppen[gid]!.chef, r.code(0));
    expect((await r.roh(0, 2, r.liste(3, [0, 2], 'Neu'))).$1, Eingang.gruppe);
    final g = r.post[2].gruppen[gid]!;
    expect((g.name, g.mitglieder.length, g.beigetreten), ('Neu', 2, true));
    // Eine ältere Fassung holt niemanden zurück.
    expect((await r.roh(0, 2, r.liste(2, [0, 1, 2]))).$1, Eingang.unerlaubt);
    expect(r.post[2].gruppen[gid]!.hat(r.code(1)), isFalse);
    bericht.zeile('OK  Mitgliederliste: nur vom Chef, und nie eine ältere');
  });

  test('Wer nicht dabei ist, kann nicht hineinschreiben', () async {
    final r = await Runde.mitGruppe();
    final post = await r.schreiben(1, 'von draußen');
    await r.roh(0, 2, r.liste(2, [0, 2])); // 1 wurde inzwischen entfernt
    final fuerZwei = post.firstWhere((u) => u.an == r.code(2));
    expect((await r.zustellen(1, fuerZwei)).$1, Eingang.unerlaubt);
    expect(r.chat(2), isEmpty);
    expect(r.geraete[2].tresor.namen('chat/'), isEmpty);
    // Und ab jetzt wird für ihn nichts mehr verschlüsselt.
    expect((await r.schreiben(2, 'x')).map((u) => u.an), [r.code(0)]);
    bericht.zeile('OK  Entfernte Mitglieder: weder lesen noch schreiben');
  });

  test('Löschfrist nachträglich: gilt für alle, aber nur vom Absender', () async {
    final r = await Runde.mitGruppe();
    final post = await r.schreiben(1, 'von mir');
    for (final u in post) {
      await r.zustellen(1, u);
    }
    final id = post.first.nachricht;
    Future<List<Umschlag>> aendern(Frist frist) => r.post[1]
        .fristAendern(gid, [r.code(0), r.code(2)], {id}, frist);
    Duration rest(int i) => r.post[i].rest(r.post[i].chat(gid).single);

    // Der Chef darf viel, aber nicht das.
    final falsch = {
      'art': 'frist',
      'gruppe': gid,
      'fristen': {id: 1},
      'nachLesen': false,
    };
    expect((await r.roh(0, 2, falsch)).$1, Eingang.frist);
    expect(rest(2), greaterThan(const Duration(hours: 23)));

    expect(r.post[1].kuerzungen(gid, {id}), isEmpty);
    for (final u in post) {
      await r.post[1].rueckmeldung(u.id, Stand.angenommen);
    }
    for (final u in await aendern(Frist.stunde1)) {
      expect((await r.zustellen(1, u)).$1, Eingang.frist);
    }
    expect({for (final k in r.post[1].kuerzungen(gid, {id})) k['id']},
        {for (final u in post) u.id});
    for (final i in [0, 1, 2]) {
      expect(rest(i), lessThanOrEqualTo(const Duration(hours: 1)));
    }
    // Einer hatte sie schon gelesen: Er bestätigt gleich, der andere erst später.
    await r.post[0].gesehen(gid, {id});
    for (final u in await aendern(Frist.nachLesen)) {
      await r.zustellen(1, u);
    }
    expect(await r.post[2].nochmalGesehen(gid), isEmpty);
    await r.zustellen(0, (await r.post[0].nochmalGesehen(gid)).single);
    expect(r.post[1].chat(gid).single.empfaenger!.keys, [r.code(2)]);
    bericht.zeile('OK  Gruppe: Frist ändert nur, wer es geschrieben hat');
  });

  test('Vor dem Beitreten kommt nichts an', () async {
    final r = await Runde.mitGruppe();
    await r.post[2].gruppen.aendern(gid, (g) => g.mit(beigetreten: false));
    final post = await r.schreiben(1, 'zu früh');
    final (eingang, _, _) =
        await r.zustellen(1, post.firstWhere((u) => u.an == r.code(2)));
    expect(eingang, Eingang.unerlaubt);
  });

  test('Fremde aus der Gruppe können mir nicht einzeln schreiben', () async {
    final r = await Runde.mitGruppe();
    Future<Eingang> fremd(Map<String, dynamic> inhalt) async =>
        (await r.roh(1, 2, inhalt, istKontakt: false)).$1;

    final text = {
      'art': 'text',
      'id': 'AAAAAAAAAAAAAAAA',
      'text': 'Werbung',
      'zeit': DateTime.now().millisecondsSinceEpoch,
      'frist': 3600,
      'nachLesen': false,
    };
    expect(await fremd(text), Eingang.unerlaubt);
    expect(await fremd({...text, 'gruppe': 'Gruppe_gibtsnich'}), Eingang.unerlaubt);
    expect(await fremd({...text, 'gruppe': gid}), Eingang.nachricht);
    // Und auch nicht in eine neue Gruppe einladen.
    expect(
      await fremd({...r.liste(1, [1, 2]), 'gruppe': 'Gruppe_AAAA-0002'}),
      Eingang.unerlaubt,
    );
    expect(r.post[2].chat(r.code(1)), isEmpty);
    bericht.zeile('OK  Fremde Mitglieder: nur in der Gruppe, sonst nichts');
  });

  test('Der Server kann ausblenden, aber niemanden hinzufügen', () async {
    final r = await Runde.mitGruppe();
    final g = r.post[0].gruppen[gid]!.mitStaenden({
      r.code(0): Dabei.ja,
      r.code(1): Dabei.ja,
      'FUX-AAAA-BBBB-CCCC-DDDD': Dabei.ja,
    });
    expect(g.mitglieder, hasLength(3));
    expect(g.empfaenger(r.code(0)), [r.code(1)]);
  });

  test('Kaputte Mitgliederlisten werden abgelehnt', () async {
    final r = await Runde.neu();
    final gut = r.liste(1, [0, 1]);
    for (final falsch in <Map<String, dynamic>>[
      {'gruppe': '../../ich/code'},
      {'gruppe': r.code(0)}, // sonst wäre es unser normaler Chat
      {'gruppe': null},
      {'nr': 0},
      {'nr': '1'},
      {'name': null},
      {'mitglieder': <dynamic>[]},
      {'mitglieder': [[r.code(1), 'Ohne Chef']]},
      {'mitglieder': [...gut['mitglieder'] as List, [r.code(1), 'Doppelt']]},
      {'mitglieder': [...gut['mitglieder'] as List, ['FUX-1', 'Kaputt']]},
      {'mitglieder': [...gut['mitglieder'] as List, [r.code(2)]]},
      {
        'mitglieder': [
          ...gut['mitglieder'] as List,
          for (var i = 0; i < 19; i++)
            ['FUX-AAAA-BBBB-CCCC-DD${codeStelle(i)}', 'Zu viele'],
        ],
      },
    ]) {
      await expectLater(
        r.roh(0, 1, {...gut, ...falsch}),
        throwsA(isA<KryptoFehler>()),
        reason: '$falsch',
      );
    }
    // Eine Gruppe, in der ich gar nicht vorkomme
    expect((await r.roh(0, 1, r.liste(1, [0, 2]))).$1, Eingang.unerlaubt);
    expect(r.post[1].gruppen.alle, isEmpty);

    // Unsichtbare Zeichen und Zeilenumbrüche fallen aus den Namen heraus.
    await r.roh(0, 1, r.liste(1, [0, 1], ' A\n\u202EB\u200B${'x' * 99}'));
    final name = r.post[1].gruppen[gid]!.name;
    expect(name, startsWith('A B x'));
    expect(name.length, Gruppe.maxName);
    expect(Gruppe.saubererName('\u200B', 9), '?');
    bericht.zeile('OK  Kaputte Mitgliederlisten abgelehnt');
  });

  test('Stand: Es zählt, wer am wenigsten weit ist', () async {
    final r = await Runde.mitGruppe();
    final post = await r.schreiben(0, 'Stand');
    Stand stand() => r.post[0].chat(gid).single.stand;
    await r.post[0].rueckmeldung(post[0].id, Stand.zugestellt);
    expect(stand(), Stand.wartet);
    await r.post[0].rueckmeldung(post[1].id, Stand.angenommen);
    expect(stand(), Stand.angenommen);
    await r.post[0].wartendAbgleichen({post[1].id});
    expect(stand(), Stand.angenommen);
    await r.post[0].wartendAbgleichen({});
    expect(stand(), Stand.zugestellt);
    expect(r.ausgang(0), isEmpty);

    // Einer ist ausgetreten: Bei den anderen zählt es trotzdem.
    final zwei = await r.schreiben(0, 'zwei');
    await r.post[0].rueckmeldung(zwei[0].id, Stand.abgelehnt);
    await r.post[0].rueckmeldung(zwei[1].id, Stand.zugestellt);
    expect(r.post[0].chat(gid).last.stand, Stand.zugestellt);
    final drei = await r.schreiben(0, 'drei');
    for (final u in drei) {
      await r.post[0].rueckmeldung(u.id, Stand.abgelehnt);
    }
    expect(r.post[0].chat(gid).last.stand, Stand.abgelehnt);
  });

  test('Lesebestätigung: Niemand kann für einen anderen bestätigen', () async {
    final r = await Runde.mitGruppe();
    await r.post[0].fristSetzen(gid, Frist.nachLesen);
    final post = await r.schreiben(0, 'psst');
    final id = r.post[0].chat(gid).single.id;
    for (final u in post) {
      await r.zustellen(0, u);
    }
    final gelesen = {'art': 'gelesen', 'gruppe': gid, 'ids': [id, id]};
    // Derselbe bestätigt mehrmals: Für 2 zählt das nicht.
    await r.roh(1, 0, gelesen);
    await r.roh(1, 0, gelesen);
    expect(r.chat(0), ['psst']);
    // In einem anderen Mitglied löscht die Bestätigung gar nichts.
    await r.roh(1, 2, gelesen);
    expect(r.chat(2), ['psst']);
    final bestaetigung = await r.post[2].gesehen(gid, {id});
    expect(bestaetigung.single.an, r.code(0));
    await r.zustellen(2, bestaetigung.single);
    expect(r.chat(0), isEmpty);
    bericht.zeile('OK  Lesebestätigung zählt nur für den, der sie schickt');
  });

  test('Gruppe gerade gelöscht: Text landet nicht als normale Nachricht', () async {
    final r = await Runde.mitGruppe();
    await r.schreiben(0, 'alt');
    await r.post[0].gruppeVergessen(gid);
    expect(r.geraete[0].tresor.kopie().keys.where((k) => k.contains(gid)), isEmpty);
    expect(r.ausgang(0), isEmpty);
    for (final an in [
      [r.code(1)],
      [r.code(1), r.code(2)],
    ]) {
      await expectLater(
        r.post[0].schreiben(gid, an, 'nur für die Gruppe'),
        throwsA(isA<KryptoFehler>()),
      );
    }
    expect(r.ausgang(0), isEmpty);
  });

  test('Kontakt entfernt, aber gemeinsame Gruppe: Schlüssel bleibt', () async {
    final r = await Runde.mitGruppe();
    await r.post[0].anKontakt(r.code(1), 'privat');
    await r.post[0].kontaktVergessen(r.code(1));
    expect(r.post[0].chat(r.code(1)), isEmpty);
    expect(r.geraete[0].krypto.identitaetVon(r.code(1)), isNotNull);
    expect(await r.schreiben(0, 'geht noch'), hasLength(2));
    await r.post[0].gruppeVergessen(gid);
    await r.post[0].kontaktVergessen(r.code(1));
    expect(r.geraete[0].krypto.identitaetVon(r.code(1)), isNull);
  });
}

/// Zwei gültige Code-Zeichen, für jede Zahl andere.
String codeStelle(int i) => '${'ABCDEFGHJK'[i ~/ 10]}${'ABCDEFGHJK'[i % 10]}';
