// Tests für die Hilfsfunktionen. Starten mit: flutter test
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/adresse.dart';
import 'package:fuchsbau_messenger/code.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/link.dart';
import 'package:fuchsbau_messenger/modelle.dart';
import 'package:fuchsbau_messenger/krypto/code_bindung.dart';
import 'package:fuchsbau_messenger/melder.dart';
import 'package:fuchsbau_messenger/meta.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/neues.dart';
import 'package:fuchsbau_messenger/tiktok.dart';
import 'package:fuchsbau_messenger/ton.dart';
import 'package:fuchsbau_messenger/version.dart';
import 'package:fuchsbau_messenger/video.dart';
import 'package:fuchsbau_messenger/youtube.dart';

void main() {
  test('Adresse ohne Port bekommt den Standard-Port', () {
    expect(
      serverAdresse(' 192.168.8.20 ').toString(),
      'wss://192.168.8.20:8765',
    );
  });

  test('Eigener Port bleibt erhalten', () {
    expect(serverAdresse('10.0.2.2:9000').toString(), 'wss://10.0.2.2:9000');
  });

  test('Namen gehen auch, Unsinn wird abgelehnt', () {
    expect(serverAdresse('Chat.Beispiel.at').toString(),
        'wss://chat.beispiel.at:8765');
    for (final unsinn in ['a b', 'a/b', 'x@y.at', '-a.at', 'a..b', '1.2.3']) {
      expect(serverAdresse(unsinn), isNull, reason: unsinn);
    }
    expect(serverAdresse('192.168.1.999'), isNull);
    expect(serverAdresse('192.168.1.5:abc'), isNull);
    expect(serverAdresse(''), isNull);
  });

  test('Einladung wird gelesen, auch als kopierter Text', () {
    const code = 'SRV-7K2M-9QXD-4TRW-H6PA';
    const ein = 'EIN-AAAA-BBBB-CCCC-DDDD';
    const text = 'fuchsbau://192.168.8.20:8765/$code/$ein';
    final server = serverTextLesen(' $text\n')!;
    expect(server.adresse.toString(), 'wss://192.168.8.20:8765');
    expect(server.code, code);
    expect(server.einladung, ein);
    expect(serverText(server.adresse, code, ein), text);
    for (final falsch in ['$text/x', text.replaceFirst('EIN', 'FUX'), 'a$text', text.replaceFirst('/EIN', 'EIN')]) {
      expect(serverTextLesen(falsch), isNull, reason: falsch);
    }
    expect(serverTextLesen('https://example.com/$code'), isNull);
    expect(serverTextLesen('fuchsbau://192.168.8.20:8765/FUX-1'), isNull);
    expect(serverTextLesen('fuchsbau://x@y.at/$code'), isNull);
  });

  test('App und Server berechnen denselben Server-Code', () {
    expect(
      codeAusZertifikatSofort(Uint8List.fromList(List.generate(32, (i) => i))),
      'SRV-FUB7-AXHS-YHBH-GW4W',
    );
  });

  test('Meldungen verraten weder Namen noch Text', () {
    expect(Melder.text(1, 0), 'Neue Nachricht');
    expect(Melder.text(3, 1), '3 neue Nachrichten, Neue Kontaktanfrage');
    expect(Melder.text(0, 0, 2), 'Einladung in eine Gruppe');
    expect(Melder.text(1, 0, 0, 2), '2 verpasste Anrufe, Neue Nachricht');
    expect(Melder.text(0, 0, 0, 0, true), 'Neue Version verfügbar');
    expect(Melder.text(1, 0, 0, 0, true), 'Neue Nachricht, Neue Version verfügbar');
  });

  test('Ton: Länge, Zeit und Wellenform', () {
    expect(Ton.dauer(Ton.bytesProSekunde * 90), const Duration(seconds: 90));
    expect(Ton.text(const Duration(seconds: 67)), '1:07');

    // Erste Hälfte Stille, zweite Hälfte laut.
    final ton = Uint8List(96000);
    final werte = ByteData.sublistView(ton);
    for (var i = 24000; i < 48000; i++) {
      werte.setInt16(i * 2, i % 80 < 40 ? 20000 : -20000, Endian.little);
    }
    final welle = Ton.wellenform(ton);
    expect(welle, hasLength(Ton.balken));
    expect(welle.take(24), everyElement(0));
    expect(welle.skip(24), everyElement(255));
    // Winzige und leere Aufnahmen dürfen nichts kaputt machen.
    expect(Ton.wellenform(Uint8List(0)), hasLength(Ton.balken));
    expect(Ton.wellenform(Uint8List(2)), hasLength(Ton.balken));
  });

  test('Uhrzeit hat immer zwei Stellen', () {
    final zeit = DateTime(2026, 12, 22, 9, 5);
    final nachricht = Nachricht(
      id: 'x',
      nr: 1,
      eigene: true,
      text: 'B',
      zeit: zeit.toUtc(),
      ablauf: zeit.toUtc(),
    );
    expect(nachricht.uhrzeit, '09:05');
  });

  test('Restzeit als Text', () {
    expect(restText(const Duration(hours: 24)), 'noch 24 Std');
    expect(restText(const Duration(minutes: 59)), 'noch 59 Min');
    expect(restText(const Duration(seconds: 59)), 'noch 59 Sek');
    expect(restText(const Duration(milliseconds: 900)), 'gleich weg');
  });

  test('Codes werden in die richtige Form gebracht', () {
    const richtig = 'FUX-7K2M-9QXD-4TRW-H6PA';
    expect(codeLesen(richtig), richtig);
    expect(codeLesen(' fux 7k2m 9qxd 4trw h6pa '), richtig);
    expect(codeLesen('7K2M9QXD4TRWH6PA'), richtig);
  });

  test('Falsche Codes werden abgelehnt', () {
    expect(codeLesen(''), isNull);
    expect(codeLesen('FUX-7K2M-9QXD-4TRW'), isNull);
    expect(codeLesen('FUX-7K2M-9QXD-4TRW-H6P0'), isNull); // 0 gibt es nicht
    expect(codeLesen('https://example.com'), isNull);
  });

  test('YouTube: Die Kennung des Absenders wird entfernt', () {
    const id = 'dQw4w9WgXcQ';
    const kurz = 'https://youtu.be/$id';
    for (final MapEntry(key: vorher, value: nachher) in {
      '$kurz?si=AbC_1-2xyz': kurz,
      '$kurz?SI=AbC': kurz,
      '$kurz?si=AbC&t=90': '$kurz?t=90',
      '$kurz?t=1h2m3s&si=AbC': '$kurz?t=1h2m3s',
      '$kurz&si=AbC': kurz,
      '$kurz;si=AbC': kurz,
      '$kurz#si=AbC': kurz,
      '$kurz?si=a?si=b&&si=c': kurz,
      '$kurz?t=5%26si=AbC': kurz,
      '$kurz?%73i=AbC': kurz,
      '$kurz?ganz_neu=Kennung': kurz,
      'HTTPS://YOUTU.BE/$id?si=x': 'HTTPS://YOUTU.BE/$id',
      'youtu.be/$id?si=x': 'youtu.be/$id',
      'https://ich@youtu.be/$id?si=x': 'https://ich@youtu.be/$id',
      'https://youtu.be:443/$id?si=x': 'https://youtu.be:443/$id',
      'https://youtu.be./$id?si=x': 'https://youtu.be./$id',
      'https://www.youtube.com/watch?v=$id&feature=shared&pp=ygU&ab_channel=Ich':
          'https://www.youtube.com/watch?v=$id',
      'https://m.youtube.com/watch?si=x&v=$id&start=7':
          'https://m.youtube.com/watch?v=$id&start=7',
      'https://music.youtube.com/watch?v=$id&si=x':
          'https://music.youtube.com/watch?v=$id',
      'https://youtube.com/shorts/$id?si=x&feature=share':
          'https://youtube.com/shorts/$id',
      'https://www.youtube.com/live/$id?si=x': 'https://www.youtube.com/live/$id',
      'https://youtube.com/@kanal?si=x': 'https://youtube.com/@kanal',
      'https://youtube.com/playlist?list=PLab_1&si=x':
          'https://youtube.com/playlist?list=PLab_1',
      'https://www.youtube.at/watch?v=$id&si=x': 'https://www.youtube.at/watch?v=$id',
      'https://www.youtube.co.uk/watch?v=$id&si=x':
          'https://www.youtube.co.uk/watch?v=$id',
      // Der Satz drumherum bleibt, wie er ist.
      'Schau ($kurz?si=x), super!': 'Schau ($kurz), super!',
      'Kennst du $kurz?': 'Kennst du $kurz?',
      'eins $kurz?si=a\nzwei $kurz?si=b.': 'eins $kurz\nzwei $kurz.',
      '$kurz?si=x😂 haha': '$kurz😂 haha',
      // Alles andere wird nicht angefasst.
      'https://example.com/?si=x&a=1': 'https://example.com/?si=x&a=1',
      'https://notyoutube.com/watch?v=$id&si=x':
          'https://notyoutube.com/watch?v=$id&si=x',
      'https://youtube.com.boese.at/watch?si=x': 'https://youtube.com.boese.at/watch?si=x',
      'Wie geht\u2019s? Gut & dir?': 'Wie geht\u2019s? Gut & dir?',
      '': '',
    }.entries) {
      expect(youtubeKuerzen(vorher), nachher, reason: vorher);
      // Zweimal kürzen ändert nichts mehr, und das Video wird noch gefunden.
      expect(youtubeKuerzen(nachher), nachher);
      expect(
        [for (final v in YoutubeVideo.finden(nachher)) v.id],
        [for (final v in YoutubeVideo.finden(vorher)) v.id],
      );
    }
    // Riesige Eingaben halten die App nicht auf.
    final uhr = Stopwatch()..start();
    youtubeKuerzen('youtu.be/?${'&si=' * 20000}');
    youtubeKuerzen('${'a.' * 20000}youtu.be/');
    youtubeKuerzen('https://' * 5000);
    expect(uhr.elapsedMilliseconds, lessThan(2000));
  });

  test('YouTube: findet Links und lässt sich nicht austricksen', () {
    List<(String, int)> f(String text) =>
        [for (final v in YoutubeVideo.finden(text)) (v.id, v.start)];

    const id = 'dQw4w9WgXcQ';
    for (final link in [
      'https://www.youtube.com/watch?v=$id',
      'http://youtube.com/watch?feature=shared&v=$id&list=abc',
      'https://m.youtube.com/watch?v=$id#x',
      'youtu.be/$id',
      'https://youtu.be/$id?si=AbC_1-2',
      'https://youtube.com/shorts/$id',
      'https://www.youtube.com/live/$id?feature=share',
      'HTTPS://YouTu.be/$id',
      'Schau mal: (https://youtu.be/$id), super!',
    ]) {
      expect(f(link), [(id, 0)], reason: link);
    }
    expect(f('https://youtu.be/$id?t=90'), [(id, 90)]);
    expect(f('https://youtu.be/$id?si=x&t=1h2m3s'), [(id, 3723)]);
    expect(f('https://www.youtube.com/watch?t=42s&v=$id'), [(id, 42)]);
    // Derselbe zählt nur einmal, und bei drei ist Schluss.
    expect(f('youtu.be/$id youtu.be/$id'), hasLength(1));
    expect(f([for (var i = 0; i < 9; i++) 'youtu.be/aaaaaaaaaa$i'].join(' ')),
        hasLength(3));

    for (final falsch in [
      'https://youtu.be/kurz',
      'https://youtu.be/${id}zulang',
      'https://youtube.com.boese.at/watch?v=$id',
      'https://notyoutube.com/watch?v=$id',
      'https://boese.at/youtu.be/$id',
      'https://ich@youtu.be/$id',
      'https://www.youtube.com/@kanal',
      'https://vimeo.com/123456789',
      'Kein Link',
    ]) {
      expect(f(falsch), isEmpty, reason: falsch);
    }
    // In die Seite kommt nur die geprüfte Nummer.
    final video = YoutubeVideo.finden(
      'https://youtu.be/$id?t=5"><script>&autoplay=0&list=x',
    ).single;
    expect(
      video.seite,
      contains('src="https://www.youtube-nocookie.com/embed/$id'
          '?autoplay=1&playsinline=1&rel=0&start=5"'),
    );
    expect(video.seite, isNot(contains('script>')));
    // Endlose Eingaben dürfen die App nicht aufhalten.
    final uhr = Stopwatch()..start();
    f('youtube.com/watch?${'&v=' * 2000}');
    f('${'https://' * 700}youtu.be/');
    expect(uhr.elapsedMilliseconds, lessThan(500));
  });

  test('TikTok: findet Links, und nur die Nummer kommt in die Seite', () {
    List<String> f(String text) => [for (final v in TiktokVideo.finden(text)) v.id];
    const id = '6718335390845095173';
    for (final link in [
      'https://www.tiktok.com/@scout2015/video/$id',
      'https://www.tiktok.com/@scout.2015_x/video/$id?_t=ZN-8&_r=1',
      'https://www.tiktok.com/@/video/$id',
      'https://m.tiktok.com/video/$id',
      'tiktok.com/@a/photo/$id',
      'https://www.tiktok.com/player/v1/$id',
      'Schau (https://www.tiktok.com/@a/video/$id), toll!',
    ]) {
      expect(f(link), [id], reason: link);
    }
    for (final falsch in [
      'https://www.tiktok.com/@scout2015',
      'https://www.tiktok.com/@a/video/123',
      'https://www.tiktok.com/@a/video/${id}1234567',
      'https://tiktok.com.boese.at/@a/video/$id',
      'https://nichttiktok.com/@a/video/$id',
      'https://boese.at/tiktok.com/@a/video/$id',
      'https://vm.tiktok.com/ZM8PAbcdA/',
    ]) {
      expect(f(falsch), isEmpty, reason: falsch);
    }
    final seite = TiktokVideo.finden(
      'https://www.tiktok.com/@a/video/$id?x="><script>&autoplay=0',
    ).single.seite;
    expect(seite, contains('src="https://www.tiktok.com/player/v1/$id?autoplay=1&rel=0"'));
    expect(seite, contains("default-src 'none'; style-src 'unsafe-inline'; "
        'frame-src https://www.tiktok.com"'));
    expect(seite, isNot(contains('script>')));
    // Beide Arten zusammen, höchstens drei.
    final alle = Video.finden('youtu.be/dQw4w9WgXcQ tiktok.com/@a/video/$id '
        'tiktok.com/@a/video/${id}1 tiktok.com/@a/video/${id}2');
    expect([for (final v in alle) v.dienst], ['YouTube', 'TikTok', 'TikTok']);
  });

  test('TikTok: Kennungen kommen weg', () {
    const id = '6718335390845095173';
    const sauber = 'https://www.tiktok.com/@scout2015/video/$id';
    for (final MapEntry(key: vorher, value: nachher) in {
      '$sauber?_t=ZN-8abc&_r=1&is_from_webapp=1&sender_device=pc': sauber,
      '$sauber?_t=a#x': sauber,
      '$sauber/?_t=a': sauber,
      'http://m.tiktok.com/@scout2015/video/$id?_t=a': sauber,
      'Schau ($sauber?_t=a), super!': 'Schau ($sauber), super!',
      'Kennst du $sauber?': 'Kennst du $sauber?',
      'https://example.com/?_t=1': 'https://example.com/?_t=1',
    }.entries) {
      expect(tiktokKuerzen(vorher), nachher, reason: vorher);
      expect(tiktokKuerzen(nachher), nachher);
    }
  });

  test('TikTok: Kurzlinks werden aufgelöst, aber nur bei TikTok', () async {
    const id = '6718335390845095173';
    const ziel = 'https://www.tiktok.com/@scout2015/video/$id';
    final gefragt = <String>[];
    Future<String> loese(String text, Map<String, String> netz) {
      gefragt.clear();
      return kurzlinksAufloesen(text, umleitung: (uri) async {
        gefragt.add('$uri');
        final weiter = netz['$uri'];
        return weiter == null ? null : uri.resolve(weiter);
      });
    }

    const kurz = 'https://vm.tiktok.com/ZM8PAbcdA/';
    expect(await loese('Schau: $kurz', {kurz: '$ziel?_t=GEHEIM&_r=1'}), 'Schau: $ziel');
    expect(gefragt, [kurz]);
    // Über Umwege, und die Kennung in der Adresse schicken wir gar nicht mit.
    expect(
      await loese('vt.tiktok.com/ZS1abc?k=GEHEIM', {
        'https://vt.tiktok.com/ZS1abc': 'https://www.tiktok.com/t/ZS1abc/',
        'https://www.tiktok.com/t/ZS1abc/': '/@scout2015/video/$id?_t=x',
      }),
      ziel,
    );
    // Niemals woanders hin, nie ohne TLS, nie im Kreis.
    for (final boese in [
      'https://boese.at/@a/video/$id',
      'https://tiktok.com.boese.at/@a/video/$id',
      'http://www.tiktok.com/t/abcdef',
      'https://192.168.0.1/',
      'file:///etc/passwd',
      kurz,
    ]) {
      expect(await loese(kurz, {kurz: boese}), kurz, reason: boese);
      expect(gefragt.toSet(), {kurz}, reason: boese);
      expect(gefragt.length, lessThanOrEqualTo(4));
    }
    expect(await loese(kurz, {}), kurz); // TikTok antwortet nicht
    expect(await loese('Kein Link, https://example.org/t/abcdef', {}),
        'Kein Link, https://example.org/t/abcdef');
    expect(gefragt, isEmpty);
    // Nicht beliebig viele Anfragen aus einer Nachricht.
    await loese([for (var i = 0; i < 50; i++) 'vm.tiktok.com/ZMabcd$i'].join(' '), {});
    expect(gefragt, hasLength(3));
    final uhr = Stopwatch()..start();
    tiktokKuerzen('tiktok.com/@${'a' * 20000}');
    kurzlinkVon('${'https://' * 5000}vm.tiktok.com/');
    TiktokVideo.finden('${'tiktok.com/@a/video/' * 5000}1');
    expect(uhr.elapsedMilliseconds, lessThan(1000));
  });

  test('Facebook: findet Videos, und nur die Nummer kommt in die Seite', () {
    const id = '1389266733416566';
    const reel = 'https://www.facebook.com/reel/$id';
    const watch = 'https://www.facebook.com/watch/?v=$id';
    for (final (link, sauber) in [
      ('https://www.facebook.com/reel/$id?mibextid=GEHEIM&rdid=GEHEIM', reel),
      ('https://m.facebook.com/reel/$id/?fs=e&s=GEHEIM#x', reel),
      ('facebook.com/watch?v=$id&ref=sharing', watch),
      ('https://www.facebook.com/watch/?ref=GEHEIM&v=$id', watch),
      ('https://www.facebook.com/video.php?v=$id', watch),
      ('https://www.facebook.com/Seite.Name/videos/$id/?extid=GEHEIM', watch),
      ('https://www.facebook.com/seite/videos/ein-titel/$id/', watch),
    ]) {
      expect([for (final v in FacebookVideo.finden(link)) v.id], [id], reason: link);
      expect(linksKuerzen('Schau ($link), toll!'), 'Schau ($sauber), toll!');
      expect(linksKuerzen(sauber), sauber);
      expect(FacebookVideo.finden(link).single.hochkant, sauber == reel);
    }
    for (final falsch in [
      'https://www.facebook.com/seite',
      'https://www.facebook.com/seite/posts/$id',
      'https://www.facebook.com/share/r/1DTK3shLVM/',
      'https://facebook.com.boese.at/reel/$id',
      'https://boese.at/facebook.com/reel/$id',
      'https://nichtfacebook.com/reel/$id',
      'https://www.facebook.com/reel/${id}99999',
    ]) {
      expect(FacebookVideo.finden(falsch), isEmpty, reason: falsch);
    }
    final seite = FacebookVideo.finden('$reel?x="><script>&autoplay=0').single.seite;
    expect(
      seite,
      contains('src="https://www.facebook.com/plugins/video.php?show_text=false'
          '&autoplay=true&href=https%3A%2F%2Fwww.facebook.com%2Freel%2F$id"'),
    );
    expect(seite, contains('frame-src https://www.facebook.com"'));
    expect(seite, isNot(contains('script>')));
  });

  test('Instagram: findet Reels, und die Kennung kommt weg', () {
    const id = 'DKw2J6TMZd7';
    const sauber = 'https://www.instagram.com/reel/$id/';
    for (final link in [
      'https://www.instagram.com/reel/$id/?igsh=GEHEIM==',
      'https://www.instagram.com/reels/$id/',
      'http://instagram.com/reel/$id',
      'https://www.instagram.com/leo.messi_1/reel/$id/?utm_source=GEHEIM',
      'https://www.instagram.com/tv/$id/',
    ]) {
      expect([for (final v in InstagramVideo.finden(link)) v.id], [id], reason: link);
      expect(linksKuerzen('Da: $link!'), 'Da: $sauber!', reason: link);
    }
    // Ein Foto: Die Kennung kommt weg, aber es ist kein Video.
    expect(linksKuerzen('https://instagram.com/p/$id/?igsh=GEHEIM'),
        'https://www.instagram.com/p/$id/');
    for (final falsch in [
      'https://www.instagram.com/p/$id/',
      'https://www.instagram.com/leomessi/',
      'https://www.instagram.com/share/reel/BAAbcdef12/',
      'https://instagram.com.boese.at/reel/$id/',
      'https://boese.at/instagram.com/reel/$id/',
      'https://www.instagram.com/reel/${'a' * 41}/',
    ]) {
      expect(InstagramVideo.finden(falsch), isEmpty, reason: falsch);
    }
    final seite = InstagramVideo.finden('$sauber"><script>').single.seite;
    expect(seite, contains('src="https://www.instagram.com/reel/$id/embed/"'));
    expect(seite, contains('frame-src https://www.instagram.com"'));
    expect(seite, isNot(contains('script>')));
    final alle = Video.finden('$sauber facebook.com/reel/1389266733416566 youtu.be/dQw4w9WgXcQ');
    expect([for (final v in alle) v.dienst], ['YouTube', 'Facebook', 'Instagram']);
  });

  test('Kurzlinks von Facebook und Instagram: nur beim selben Dienst', () async {
    final gefragt = <String>[];
    Future<String> loese(String text, String? ziel) {
      gefragt.clear();
      return kurzlinksAufloesen(text, umleitung: (uri) async {
        gefragt.add('$uri');
        return ziel == null ? null : uri.resolve(ziel);
      });
    }

    const reel = 'https://www.facebook.com/reel/1389266733416566';
    for (final (kurz, dienst, ziel, sauber) in [
      ('https://www.facebook.com/share/r/1DTK3shLVM/?mibextid=GEHEIM', 'Facebook',
          '$reel/?rdid=GEHEIM&share_url=GEHEIM', reel),
      ('https://www.facebook.com/share/v/1F74VrrQ7k/', 'Facebook', '$reel/', reel),
      ('https://fb.watch/9WktuN9j-z/', 'Facebook',
          'https://www.facebook.com/seite/videos/1389266733416566/?extid=GEHEIM',
          'https://www.facebook.com/watch/?v=1389266733416566'),
      ('https://www.instagram.com/share/reel/BAAbcdef12', 'Instagram',
          '/reel/DKw2J6TMZd7/?igsh=GEHEIM', 'https://www.instagram.com/reel/DKw2J6TMZd7/'),
    ]) {
      expect(kurzlinkVon(kurz), dienst);
      expect(await loese('Da $kurz', ziel), 'Da $sauber', reason: kurz);
      // Die Kennung hinter dem Fragezeichen schicken wir nicht mit.
      expect(gefragt, [kurz.split('?').first]);
      for (final boese in [
        'https://boese.at/reel/1389266733416566',
        'https://facebook.com.boese.at/reel/1389266733416566',
        'http://www.facebook.com/x',
        'https://www.tiktok.com/@a/video/6718335390845095173',
        'https://127.0.0.1/',
        'https://www.${dienst == 'Facebook' ? 'instagram' : 'facebook'}.com/login/',
      ]) {
        expect(await loese(kurz, boese), kurz, reason: boese);
        expect(gefragt, hasLength(1), reason: boese);
      }
      expect(await loese(kurz, null), kurz); // keine Antwort
      expect(await loese(kurz, '/login/'), kurz); // „Bitte anmelden“
    }
    expect(kurzlinkVon('$reel https://www.facebook.com/share/p/1abcdef/'), isNull);
    // Auch gemischt höchstens drei Anfragen je Nachricht.
    await loese('vm.tiktok.com/ZMabcd1 vm.tiktok.com/ZMabcd2 fb.watch/abcdef1 '
        'fb.watch/abcdef2 instagram.com/share/BAAbcdef12', null);
    expect(gefragt, hasLength(3));
  });

  test('Links: endlose Eingaben halten die App nicht auf', () {
    final uhr = Stopwatch()..start();
    for (final teil in [
      'facebook.com/watch?', 'facebook.com/', 'a/videos/', '&v=', 'fb.watch/',
      'instagram.com/', 'instagram.com/share/', 'a/reel/', 'https://', '%', '.',
      'facebook.com/a/videos/', 'facebook.com/watch?&', //
    ]) {
      final lang = teil * (20000 ~/ teil.length);
      Video.finden(lang);
      linksKuerzen(lang);
      kurzlinkVon(lang);
    }
    expect(uhr.elapsedMilliseconds, lessThan(3000));
  });

  test('Bauplan: Die App ist nach außen zu', () {
    String datei(String pfad) => File(pfad).readAsStringSync();
    const quelle = 'android/app/src/main';
    final manifest = datei('$quelle/AndroidManifest.xml');
    // Andere Apps dürfen nur eines öffnen: das Hauptfenster über das Symbol.
    final offen = RegExp(r'android:name="([^"]+)"\s+android:exported="true"')
        .allMatches(manifest);
    expect([for (final m in offen) m[1]], ['.MainActivity']);
    expect('android:exported="true"'.allMatches(manifest), hasLength(1));
    expect(RegExp('<(activity|service|receiver|provider)\\s').allMatches(manifest),
        hasLength('android:exported='.allMatches(manifest).length));
    expect(manifest, isNot(contains('android.intent.action.VIEW')));
    expect(manifest, contains('android:allowBackup="false"'));
    expect(manifest, isNot(contains('usesCleartextTraffic="true"')));
    expect(manifest, contains(RegExp('VideoFenster"[^>]*android:process=":video"')));
    // Eine neue Berechtigung soll auffallen und einen Grund haben.
    expect(
      [
        for (final m in RegExp(r'uses-permission android:name="android\.permission\.(\w+)"')
            .allMatches(manifest))
          m[1],
      ],
      unorderedEquals([
        'INTERNET', 'ACCESS_NETWORK_STATE', 'POST_NOTIFICATIONS', //
        'FOREGROUND_SERVICE', 'FOREGROUND_SERVICE_SPECIAL_USE',
        'FOREGROUND_SERVICE_MICROPHONE', 'REQUEST_IGNORE_BATTERY_OPTIMIZATIONS',
        'CAMERA', 'RECORD_AUDIO', 'MODIFY_AUDIO_SETTINGS', 'VIBRATE', 'WAKE_LOCK',
        'USE_BIOMETRIC', 'REQUEST_INSTALL_PACKAGES',
      ]),
    );
    const kotlin = '$quelle/kotlin/io/github/ezzyoneat/fuchsbau_messenger';
    for (final fenster in ['MainActivity', 'VideoFenster', 'KameraFenster']) {
      expect(datei('$kotlin/$fenster.kt'), contains('LayoutParams.FLAG_SECURE'));
    }
    final gradle = datei('android/app/build.gradle.kts');
    expect(gradle, contains('applicationId = "io.github.ezzyoneat.fuchsbau_messenger"'));
    // Kein Rest einer Probe, und nirgends ist die Prüfung der Leitung aus.
    for (final d in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!d.path.endsWith('.dart')) continue;
      final text = d.readAsStringSync();
      expect(text, isNot(contains('HttpOverrides')), reason: d.path);
      expect(text, isNot(contains(RegExp(r'=>\s*true;\s*//.*[Zz]ertifikat'))),
          reason: d.path);
    }
  });

  test('Links: Nur echte Webseiten kann man antippen', () {
    List<String> finden(String text) =>
        [for (final l in linksFinden(text)) text.substring(l.ab, l.bis)];
    expect(finden('Da: https://example.org/a, und (www.orf.at)! Ende'),
        ['https://example.org/a', 'www.orf.at']);
    expect(finden('https://de.wikipedia.org/wiki/Fuchs_(Tier).'),
        ['https://de.wikipedia.org/wiki/Fuchs_(Tier)']);
    expect(finden('HTTPS://Example.ORG/X'), ['HTTPS://Example.ORG/X']);
    expect('${webseite('www.orf.at/x')}', 'https://www.orf.at/x');
    for (final boese in [
      ...['javascript:alert(1)', 'file:///etc/passwd', 'intent://x#Intent;end'],
      ...['ms-msdt:/id', 'data:text/html,x', 'tel:123', 'fuchsbau://x/y/z'],
      ...['https://bank.at@boese.ru', 'https://a:b@boese.ru', 'https://@boese.ru'],
      ...[r'https://gut.at\@boese.ru', r'https:\\boese.ru', 'https://', 'https:///x'],
      ...['http://2130706433/', 'http://0x7f.1/', 'http://localhost/', 'https://at'],
      ...['https://gооgle.com', 'https://x.at:99999999999/', 'https://[::1]/'],
      ...['mail@www.orf.at', 'xhttps://example.org', 'https://-a-.-b-', 'www.'],
      'https://example.org/${'a' * 2000}',
    ]) {
      expect(finden(boese), isEmpty, reason: boese);
    }
    // Die Schreibrichtung umdrehen oder Unsichtbares hilft nicht: Angezeigt und
    // geöffnet wird dieselbe Adresse, nur mit gewöhnlichen Zeichen.
    for (final trick in ['\u202E', '\u200B', 'ö', '👍']) {
      final ziel = webseite('https://example.org/a${trick}b')!;
      expect('$ziel', matches(RegExp(r'^[!-~]+$')));
      expect(ziel.host, 'example.org');
    }
    expect(linkWarnungen(Uri.parse('https://example.org/')), isEmpty);
    expect(linkWarnungen(Uri.parse('http://192.168.0.1/')), hasLength(2));
    expect(linkWarnungen(Uri.parse('https://xn--ggle-55da.com/')), hasLength(1));

    // Auch lange, gemeine Texte halten die App nicht auf.
    final uhr = Stopwatch()..start();
    for (final lang in [
      'https://' * 1500, 'www.' * 3000, 'https://a.at/${'(' * 6000}',
      'https://a.at/${')' * 1500}', 'https://a.at/?${'utm_a=1&' * 1400}',
      'https://${'a-' * 5000}', 'https://${'a.' * 5000}',
    ]) {
      linksFinden(lang);
      linksKuerzen(lang);
    }
    expect(uhr.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('Links: Spuren verschwinden vor dem Senden, der Rest bleibt', () {
    const rein = 'https://shop.example.org/p?id=7&farbe=rot#oben';
    expect(
      linksKuerzen('Da (https://shop.example.org/p?utm_source=x&id=7&fbclid=GEHEIM'
          '&farbe=rot&gclid=1#oben).'),
      'Da ($rein).',
    );
    expect(linksKuerzen('www.orf.at/?utm_campaign=a, ok'), 'www.orf.at/, ok');
    for (final bleibt in [
      rein,
      'https://example.org/?q=utm_source=x',
      'https://example.org/a?b&c=&d==',
      'Kostet das utm_source=x?',
    ]) {
      expect(linksKuerzen(bleibt), bleibt);
    }
  });

  test('Bauplan: Links öffnen nur Webseiten, und Pakete haben eine Prüfsumme', () {
    String datei(String pfad) => File(pfad).readAsStringSync();
    expect(
      datei('android/app/src/main/kotlin/io/github/ezzyoneat/'
          'fuchsbau_messenger/Melder.kt'),
      contains('if (ziel.scheme != "https" && ziel.scheme != "http") return false'),
    );
    final windows = datei('windows/runner/flutter_window.cpp');
    expect(windows, contains('adresse.rfind("https://", 0) == 0'));
    expect(RegExp(r'ShellExecute\w\(').allMatches(windows), hasLength(1));
    // Jedes Paket am Server genau festgelegt
    final pakete = datei('server/requirements.txt')
        .replaceAll('\r', '')
        .replaceAll('\\\n', '')
        .split('\n')
        .where((z) => z.trim().isNotEmpty && !z.trim().startsWith('#'))
        .toList();
    expect(pakete.length, greaterThanOrEqualTo(5));
    for (final p in pakete) {
      expect(p, matches(RegExp(r'^[a-z-]+==[\d.]+.*--hash=sha256:[0-9a-f]{64}')));
    }
    expect(datei('android/gradle/wrapper/gradle-wrapper.properties'),
        contains(RegExp('distributionSha256Sum=[0-9a-f]{64}')));
    for (final m in RegExp('sha256: "?([^"\\s]*)').allMatches(datei('pubspec.lock'))) {
      expect(m[1], matches(RegExp(r'^[0-9a-f]{64}$')));
    }
  });

  test('Namen vom Server: ohne Steuerzeichen und nie zu lang', () {
    String name(String roh) => Kontakt.ausJson({'code': 'FUX-X', 'name': roh}).name;
    expect(name('Anna'), 'Anna');
    expect(name(' '), 'FUX-X');
    expect(name('An\nna\u202E\u0000'), 'An na');
    expect(name('x' * 500), 'x' * 20);
  });

  test('Datenschutzhinweis: Speichert der Server etwas Neues?', () {
    // Kommt hier eine Tabelle oder Spalte dazu, muss sie zuerst in
    // lib/datenschutz_seite.dart erklärt werden.
    final server = File('server/messenger_server.py').readAsStringSync();
    final tabellen = {
      for (final m in RegExp(r'CREATE TABLE IF NOT EXISTS (\w+) \((.*?)\);', dotAll: true)
          .allMatches(server))
        m[1]!: [
          for (final s in RegExp(r'(\w+) (?:TEXT|INTEGER|REAL)').allMatches(m[2]!)) s[1],
        ].join(' '),
    };
    expect(tabellen, {
      'konten': 'code geheim_hash name identitaet reg_id versteht',
      'zweite': 'code geheim_hash reg_id',
      'schluessel': 'code sorte id daten',
      'anfragen': 'von an',
      'kontakte': 'code freund',
      'briefe': 'nr von an id art inhalt ablauf',
      'gruppen': 'id chef nr',
      'mitglieder': 'gruppe code stand',
      'anhaenge': 'nr von id stuecke ablauf',
      'abholer': 'nr an',
      'einladungen': 'hash ablauf chef von',
      'chefs': 'code',
      'blockiert': 'wer wen',
      'sicherungen': 'code hash',
    });
    expect('CREATE TABLE'.allMatches(server), hasLength(tabellen.length));
    // Die Fristen, die im Hinweis stehen.
    expect(server, contains('\nTAG = 24 * 60 * 60\n'));
    expect(server, contains('\nMAX_FRIST = TAG '));
    expect(server, contains('\nEINLADUNG_GILT = 7 * 24 * 60 * 60\n'));
  });

  test('Neuigkeiten: lesen und nur zeigen, was man noch nicht kennt', () {
    final alle = neuesLesen('# 0.3\r\nNeu\r\n- A\r\n- B\r\n\r\n# 0.2\r\n- C # 1\r\n# 0.1\r\n- D');
    expect([for (final n in alle) n.version], ['0.3', '0.2', '0.1']);
    expect(alle[0].text, 'Neu\n• A\n• B');
    expect(alle[1].text, '• C # 1');
    List<String> seit(String? v) => [for (final n in neuSeit(alle, v)) n.version];
    expect(seit(null), ['0.3']);
    expect(seit('0.3'), isEmpty);
    expect(seit('0.1'), ['0.3', '0.2']); // zwei Updates auf einmal
    expect(neuesLesen(''), isEmpty);
  });

  test('assets/neues.txt passt zur Version', () {
    final alle = neuesLesen(File('assets/neues.txt').readAsStringSync());
    final oben = alle.first.version;
    expect(oben == versionsName || istNeuer(oben, versionsName), isTrue);
    expect(alle.every((n) => n.text.isNotEmpty), isTrue);
    for (var i = 1; i < alle.length; i++) {
      expect(istNeuer(alle[i - 1].version, alle[i].version), isTrue);
    }
  });

  test('Welche Version ist neuer?', () {
    for (final neu in ['0.10.11', '0.11.0', '0.11.5', '1.0.0']) {
      expect(istNeuer(neu, '0.10.10'), isTrue, reason: neu);
    }
    for (final alt in ['0.10.10', '0.10.9', '0.9.99', '0.11', 'v0.11.0', '0.11.0 neu', '']) {
      expect(istNeuer(alt, '0.10.10'), isFalse, reason: alt);
    }
  });
}
