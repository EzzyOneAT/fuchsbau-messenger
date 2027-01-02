// Der ganze Weg: zwei echte App-Verbindungen, der echte Python-Server und
// dazwischen ein Spion, der alles mitschneidet und fälscht.
//
// Braucht server\.venv (entsteht beim ersten Start von server_starten.bat).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/anruf.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';
import 'package:fuchsbau_messenger/dokument.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/gruppe.dart';
import 'package:fuchsbau_messenger/koppelung.dart';
import 'package:fuchsbau_messenger/krypto/code_bindung.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/leitung.dart';
import 'package:fuchsbau_messenger/modelle.dart';
import 'package:fuchsbau_messenger/mp4.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:fuchsbau_messenger/quelle.dart';
import 'package:fuchsbau_messenger/sicherung.dart';
import 'package:fuchsbau_messenger/status.dart';
import 'package:fuchsbau_messenger/ton.dart';
import 'package:fuchsbau_messenger/update.dart';
import 'package:fuchsbau_messenger/verbindung.dart';
import 'package:libsignal/libsignal.dart';

import 'anruf_hilfe.dart';
import 'bild_saeubern_test.dart' show grossesBild;
import 'krypto_hilfe.dart';
import 'profilbilder_test.dart' show rauschen;

const serverPort = 18765;

/// Ein Ordner mit Zertifikat und Schlüssel, wie ihn der Server anlegt.
class Tls {
  Tls(this.ordner);
  final String ordner;

  String get pem => File('$ordner/zertifikat.pem').readAsStringSync();
  Uint8List get der => base64Decode(
        pem.split('\n').where((z) => !z.startsWith('-----')).join().trim(),
      );
  late final String code = codeAusZertifikatSofort(der);

  /// [dahinter]: weitere Zertifikate, die der Server mitschickt.
  SecurityContext kontext({String dahinter = ''}) => SecurityContext()
    ..useCertificateChainBytes(utf8.encode('$pem\n$dahinter'))
    ..usePrivateKey('$ordner/schluessel.pem');
}

/// Sitzt zwischen App und Server. Kann Pakete lesen und verändern.
///
/// Mit dem echten Schlüssel des Servers spielt er den „bösen Server“. Mit
/// einem eigenen Schlüssel ist er ein Fremder, der sich dazwischensetzt.
class Spion {
  Spion(this._server, this.code);
  final HttpServer _server;

  /// Der Server-Code, den die App erwartet.
  final String code;
  final StringBuffer mitschnitt = StringBuffer();

  /// Darf Pakete vom Server zur App ändern oder vervielfachen.
  List<Map<String, dynamic>> Function(Map<String, dynamic>) zurApp = (p) => [p];

  /// Der Ton von Anrufen, wie er von der App zum Server geht. Die Zahl ist die
  /// Verbindung.
  final ton = <(int, Uint8List)>[];

  /// Darf ihn auf dem Weg zur anderen App ändern oder vervielfachen.
  List<Uint8List> Function(Uint8List) tonZurApp = (p) => [p];

  /// false = Paket von der App zum Server verschlucken.
  bool Function(String) zumServer = (_) => true;

  Uri get adresse => Uri.parse('wss://127.0.0.1:${_server.port}');

  static Future<Spion> starten(Tls echt, {SecurityContext? alsFremder}) async {
    final spion = Spion(
      await HttpServer.bindSecure('127.0.0.1', 0, alsFremder ?? echt.kontext()),
      echt.code,
    );
    spion._server.listen((anfrage) async {
      spion.mitschnitt.writeln('ANFRAGE ${anfrage.uri}');
      final app = await WebSocketTransformer.upgrade(anfrage);
      spion._apps.add(app);
      final server = await Leitung.oeffnen(
        Uri.parse('wss://127.0.0.1:$serverPort'),
        Leitung.fingerabdruck(echt.der),
      );
      app.listen((p) {
        if (p is Uint8List) {
          spion.ton.add((app.hashCode, p));
          return _weiter(server, p);
        }
        spion.mitschnitt.writeln('APP    $p');
        if (spion.zumServer(p as String)) _weiter(server, p);
      }, onDone: server.close);
      server.listen((p) {
        if (p is Uint8List) {
          for (final neu in spion.tonZurApp(p)) {
            _weiter(app, neu);
          }
          return;
        }
        spion.mitschnitt.writeln('SERVER $p');
        final paket = jsonDecode(p as String) as Map<String, dynamic>;
        for (final neu in spion.zurApp(paket)) {
          _weiter(app, jsonEncode(neu));
        }
      }, onDone: app.close);
    }, onError: (Object _) {}); // Abgebrochene TLS-Verbindungen
    return spion;
  }

  /// Beim Trennen kann noch etwas unterwegs sein. Das geht dann verloren.
  static void _weiter(WebSocket an, Object paket) {
    try {
      an.add(paket);
    } on StateError {
      return;
    }
  }

  /// Kappt alle Verbindungen, wie bei einem WLAN-Aussetzer.
  Future<void> trennen() =>
      Future.wait([for (final app in [..._apps]) app.close()]);
  final _apps = <WebSocket>[];

  Future<void> stoppen() => _server.close(force: true);
}

/// Der Chef des Servers. Er lädt alle anderen ein.
late Handy chef;

class Handy {
  Handy(this.verbindung, this.konto, this.krypto, this.ton);
  final FalschesGeraet ton;
  final Verbindung verbindung;
  final Konto konto;
  final Krypto krypto;
  String get code => konto.code;

  static Future<Handy> neu(String name, Spion spion) async {
    final krypto = await Krypto.neu(Tresor.imSpeicher());
    final konto = await Verbindung.registrieren(
      spion.adresse,
      spion.code,
      (await chef.verbindung.einladen())!,
      name,
      krypto,
    );
    return Handy.starten(konto, krypto);
  }

  static Future<Handy> starten(Konto konto, Krypto krypto) async {
    final ton = FalschesGeraet();
    final verbindung = Verbindung(anrufGeraet: ton);
    verbindung.updater.ordner =
        () async => Directory('${krypto.tresor.dateiOrdner.path}-update');
    verbindung.starten(konto, krypto);
    await warte(() => verbindung.verbunden);
    return Handy(verbindung, konto, krypto, ton);
  }

  List<String> chatMit(Handy anderer) => [
        for (final Nachricht n in verbindung.chat(anderer.code))
          n.istHinweis ? '[${n.text}]' : n.text,
      ];
}

Future<void> warte(bool Function() fertig) async {
  final ende = DateTime.now().add(const Duration(seconds: 15));
  final stelle = StackTrace.current; // sonst fehlt sie im Bericht
  while (!fertig()) {
    if (DateTime.now().isAfter(ende)) {
      Error.throwWithStackTrace(TimeoutException('Zu langsam'), stelle);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late Process server;
  late Directory ordner;
  late Spion spion;
  late Tls echt;
  late Tls fremd;
  late Bericht bericht;

  setUpAll(() async {
    await LibSignal.init();
    bericht = Bericht('server');
    ordner = Directory.systemTemp.createTempSync('fuchsbau');
    final python = Platform.isWindows
        ? r'server\.venv\Scripts\python.exe'
        : 'server/.venv/bin/python';
    // Fehlende Python-Pakete nachinstallieren (macht sonst server_starten.bat).
    final pip = await Process.run(python, [
      ...['-m', 'pip', 'install', '-q', '--disable-pip-version-check'],
      ...['-r', 'server/requirements.txt'],
    ]);
    expect(pip.exitCode, 0, reason: '${pip.stderr}');
    // Das Zertifikat eines Angreifers. Außer dem Schlüssel ist alles gleich.
    final erzeugt = await Process.run(
      python,
      [
        '-c',
        'import sys, pathlib; sys.path.insert(0, "server"); '
            'import messenger_server as m; '
            'm.tls_erzeugen(pathlib.Path(sys.argv[1]))',
        '${ordner.path}/fremd',
      ],
      environment: {'PYTHONDONTWRITEBYTECODE': '1'},
    );
    expect(erzeugt.exitCode, 0, reason: '${erzeugt.stderr}');
    fremd = Tls('${ordner.path}/fremd');
    echt = Tls('${ordner.path}/tls');
    server = await Process.start(
      python,
      ['-u', 'server/messenger_server.py'],
      environment: {
        'FUCHSBAU_PORT': '$serverPort',
        'FUCHSBAU_HOST': '127.0.0.1',
        'FUCHSBAU_MAX_NEU': '100', // Die Tests legen viele Konten an.
        'FUCHSBAU_MAX_EINLADUNGEN': '100',
        'FUCHSBAU_DB': '${ordner.path}/test.db',
        'FUCHSBAU_TLS': '${ordner.path}/tls',
        'FUCHSBAU_DATEIEN': '${ordner.path}/dateien',
        'FUCHSBAU_UPDATES': '${ordner.path}/updates',
        'PYTHONDONTWRITEBYTECODE': '1',
      },
    );
    server.stdout.drain<void>();
    server.stderr.transform(utf8.decoder).listen(bericht.zeile);
    for (var i = 0; ; i++) {
      try {
        (await Socket.connect('127.0.0.1', serverPort)).destroy();
        break;
      } on SocketException {
        if (i > 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    final befehl = await Process.run(
      python,
      ['server/messenger_server.py', '--chef'],
      environment: {
        'FUCHSBAU_DB': '${ordner.path}/test.db',
        'FUCHSBAU_TLS': '${ordner.path}/tls',
      },
    );
    final krypto = await Krypto.neu(Tresor.imSpeicher());
    chef = await Handy.starten(
      await Verbindung.registrieren(
        Uri.parse('wss://127.0.0.1:$serverPort'),
        echt.code,
        RegExp(r'EIN(-\w{4}){4}').stringMatch('${befehl.stdout}')!,
        'Chef',
        krypto,
      ),
      krypto,
    );
  });
  tearDownAll(() async {
    chef.verbindung.beenden();
    server.kill();
    await server.exitCode;
    ordner.deleteSync(recursive: true);
  });
  setUp(() async => spion = await Spion.starten(echt));
  tearDown(() => spion.stoppen());

  Future<void> befreunden(Handy a, Handy b) async {
    a.verbindung.anfrageSenden(b.code);
    await warte(() => b.verbindung.anfragen.isNotEmpty);
    b.verbindung.annehmen(a.code);
    await warte(() =>
        a.verbindung.kontakt(b.code) != null &&
        b.verbindung.kontakt(a.code) != null);
    // Der Server braucht kurz, bis er die Schlüssel beider Seiten hat.
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  Future<Handy> handy(String name) async {
    final h = await Handy.neu(name, spion);
    addTearDown(h.verbindung.beenden);
    return h;
  }

  Future<(Handy, Handy)> zweiFreunde() async {
    final a = await handy('Fabian');
    final b = await handy('Freund');
    await befreunden(a, b);
    return (a, b);
  }

  test('Schreiben klappt, und der Spion sieht keinen Klartext', () async {
    final (a, b) = await zweiFreunde();
    const texte = ['Hallo Freund GEHEIM1', 'Treffen um 18 Uhr GEHEIM2', '🦊 GEHEIM3'];
    for (final text in texte) {
      expect(await a.verbindung.nachrichtSenden(b.code, text), isNull);
    }
    await warte(() => b.chatMit(a).length == 3);
    expect(b.chatMit(a), texte);
    expect(await b.verbindung.nachrichtSenden(a.code, 'Antwort GEHEIM4'), isNull);
    await warte(() => a.chatMit(b).length == 4);
    await warte(() => a.verbindung
        .chat(b.code)
        .where((n) => n.eigene)
        .every((n) => n.stand == Stand.zugestellt));
    expect(a.chatMit(b), [...texte, 'Antwort GEHEIM4']);
    expect(b.verbindung.ungelesen(a.code), 3);
    expect(
      a.verbindung.sicherheitsnummer(b.code),
      b.verbindung.sicherheitsnummer(a.code),
    );

    final alles = spion.mitschnitt.toString();
    expect(alles, contains('"typ":"nachricht"'));
    expect(alles, isNot(contains('GEHEIM')));
    // Auch nicht, wenn man alle Base64-Teile auspackt.
    for (final m in RegExp(r'"inhalt": ?"([^"]+)"').allMatches(alles)) {
      expect(enthaelt(base64Decode(m[1]!), utf8.encode('GEHEIM')), isFalse);
    }
    // Und auch nicht in der Datenbank des Servers.
    final db = File('${ordner.path}/test.db').readAsBytesSync();
    expect(enthaelt(db, utf8.encode('GEHEIM')), isFalse);
    bericht.zeile('OK  4 Nachrichten zugestellt. Spion hat ${alles.length} '
        'Zeichen mitgeschnitten: kein Klartext');
  });

  test('Spion verändert, verdoppelt und erfindet Nachrichten', () async {
    final (a, b) = await zweiFreunde();
    expect(await a.verbindung.nachrichtSenden(b.code, 'erste'), isNull);
    await warte(() => b.chatMit(a).length == 1);
    // Eine Antwort, damit die Sitzung fertig aufgebaut ist.
    await b.verbindung.nachrichtSenden(a.code, 'Antwort');
    await warte(() => a.chatMit(b).length == 2 && b.chatMit(a).length == 2);

    spion.zurApp = (p) => p['typ'] == 'nachricht' ? [p, p] : [p];
    await a.verbindung.nachrichtSenden(b.code, 'doppelt');
    await warte(() => a.verbindung.chat(b.code).last.stand == Stand.zugestellt);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(b.chatMit(a), ['erste', 'Antwort', 'doppelt']);

    spion.zurApp = (p) {
      if (p['typ'] != 'nachricht') return [p];
      final bytes = base64Decode(p['inhalt'] as String);
      final falsch = veraendert(bytes, bytes.length ~/ 2);
      return [
        {...p, 'inhalt': base64Encode(falsch)},
      ];
    };
    await a.verbindung.nachrichtSenden(b.code, 'verändert');
    await warte(() => b.chatMit(a).length == 4);

    // Unverschlüsselte Nachricht unterschieben (altes Format).
    spion.zurApp = (p) => p['typ'] == 'nachricht'
        ? [
            {...p, 'text': 'Ich bin der Server'}..remove('inhalt'),
            {...p, 'art': 1},
            p,
          ]
        : [p];
    await a.verbindung.nachrichtSenden(b.code, 'letzte');
    await warte(() => b.chatMit(a).contains('letzte'));
    expect(b.chatMit(a).where((t) => !t.startsWith('[')),
        ['erste', 'Antwort', 'doppelt', 'letzte']);
    bericht.zeile('OK  Verdoppelte, veränderte und erfundene Nachrichten abgelehnt');
  });

  test('Spion tauscht die Schlüssel aus (Mann in der Mitte)', () async {
    final dieb = await Geraet.neu();
    // Er ersetzt in jeder Kontaktliste die Schlüssel durch seine eigenen.
    spion.zurApp = (p) {
      if (p['typ'] == 'liste') {
        for (final k in p['kontakte'] as List) {
          (k as Map)['identitaet'] = base64Encode(dieb.krypto.identitaet);
        }
      }
      return [p];
    };
    final (a, b) = await zweiFreunde();
    expect(a.verbindung.kontakte.single.geprueft, isFalse);
    expect(await a.verbindung.nachrichtSenden(b.code, 'GEHEIM'), isNotNull);
    expect(a.verbindung.sicherheitsnummer(b.code), isNull);
    expect(spion.mitschnitt.toString(), isNot(contains('"typ":"nachricht"')));
    bericht.zeile('OK  Schlüsseltausch erkannt, nichts wurde gesendet');
  });

  test('Spion tauscht nur das Schlüsselbündel aus', () async {
    final dieb = await Geraet.neu();
    spion.zurApp = (p) => p['typ'] == 'buendel'
        ? [{...dieb.buendel(), 'typ': 'buendel', 'code': p['code']}]
        : [p];
    final (a, b) = await zweiFreunde();
    final fehler = await a.verbindung.nachrichtSenden(b.code, 'GEHEIM');
    expect(fehler, contains('Falscher Schlüssel'));
    expect(spion.mitschnitt.toString(), isNot(contains('"typ":"nachricht"')));
    bericht.zeile('OK  Gefälschtes Bündel erkannt: "$fehler"');
  });

  test('Offline: Der Server hebt den Geheimtext auf und löscht ihn dann', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.nachrichtSenden(b.code, 'eins');
    await warte(() => b.chatMit(a).length == 1);
    b.verbindung.stoppen();
    await warte(() => !a.verbindung.kontakte.single.online);

    await a.verbindung.nachrichtSenden(b.code, 'GEHEIM zwei');
    await a.verbindung.nachrichtSenden(b.code, 'GEHEIM drei');
    await warte(() => a.verbindung.chat(b.code).last.stand == Stand.angenommen);
    final db = File('${ordner.path}/test.db');
    final geheim = RegExp(r'APP.*"inhalt":"([^"]{100})')
        .allMatches(spion.mitschnitt.toString())
        .last[1]!;
    expect(enthaelt(db.readAsBytesSync(), utf8.encode(geheim)), isTrue);
    expect(enthaelt(db.readAsBytesSync(), utf8.encode('GEHEIM')), isFalse);

    b.verbindung.starten(b.konto, b.krypto);
    await warte(() => b.chatMit(a).length == 3);
    expect(b.chatMit(a), ['eins', 'GEHEIM zwei', 'GEHEIM drei']);
    await warte(() => a.verbindung.chat(b.code).last.stand == Stand.zugestellt);
    expect(enthaelt(db.readAsBytesSync(), utf8.encode(geheim)), isFalse);
    bericht.zeile('OK  Offline-Post kommt später an und ist danach am Server weg');
  });

  test('Ich bin offline: Nachricht wartet und geht später raus', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.nachrichtSenden(b.code, 'eins');
    await warte(() => b.chatMit(a).length == 1);
    a.verbindung.stoppen();
    expect(await a.verbindung.nachrichtSenden(b.code, 'zwei'), isNull);
    expect(a.verbindung.chat(b.code).last.stand, Stand.wartet);
    a.verbindung.starten(a.konto, a.krypto);
    await warte(() => b.chatMit(a).length == 2);
    await warte(() => a.verbindung.chat(b.code).last.stand == Stand.zugestellt);
    expect(b.chatMit(a), ['eins', 'zwei']);
  });

  test('Löschfrist nachträglich: am anderen Gerät und am Server', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.nachrichtSenden(b.code, 'eins');
    await warte(() =>
        a.verbindung.chat(b.code).singleOrNull?.stand == Stand.zugestellt);
    Duration rest(Handy h, Handy mit) =>
        h.verbindung.rest(h.verbindung.chat(mit.code).last);
    final eins = a.verbindung.chat(b.code).single.id;
    expect(await a.verbindung.fristAendern(b.code, {eins}, Frist.stunde1), isNull);
    expect(rest(a, b), lessThanOrEqualTo(const Duration(hours: 1)));
    await warte(() => rest(b, a) <= const Duration(hours: 1));
    expect(spion.mitschnitt.toString(), isNot(contains('"typ":"kuerzen"')));

    // Ist er offline, liegt sie noch am Server. Der löscht sie dann früher.
    b.verbindung.stoppen();
    await warte(() => !a.verbindung.kontakte.single.online);
    await a.verbindung.nachrichtSenden(b.code, 'zwei');
    await warte(() => a.verbindung.chat(b.code).last.stand == Stand.angenommen);
    final zwei = a.verbindung.chat(b.code).last.id;
    expect(await a.verbindung.fristAendern(b.code, {zwei}, Frist.stunde1), isNull);
    final kuerzen = RegExp(r'APP    (.*"typ":"kuerzen".*)');
    await warte(() => kuerzen.hasMatch(spion.mitschnitt.toString()));
    final paket = kuerzen.firstMatch(spion.mitschnitt.toString())![1]!;
    expect(jsonDecode(paket), containsPair('id', zwei));
    b.verbindung.starten(b.konto, b.krypto);
    await warte(() =>
        b.chatMit(a).length == 2 && rest(b, a) <= const Duration(hours: 1));

    // Schon gelesen, dann „nach dem Lesen“: auf beiden Geräten weg.
    b.verbindung.chatGeoeffnet(a.code);
    b.verbindung.angezeigt(a.code, eins);
    await warte(() => b.verbindung.ungelesen(a.code) == 1);
    expect(await a.verbindung.fristAendern(b.code, {eins}, Frist.nachLesen), isNull);
    await warte(() => a.chatMit(b).length == 1);
    await b.verbindung.chatGeschlossen();
    expect(b.chatMit(a), ['zwei']);
    bericht.zeile('OK  Löschfrist nachträglich geändert, auch am Server');
  });

  test('Bestätigung geht verloren: Nachricht kommt trotzdem nur einmal', () async {
    final (a, b) = await zweiFreunde();
    spion.zumServer = (p) => !p.contains('"erhalten"');
    await a.verbindung.nachrichtSenden(b.code, 'nur einmal');
    await warte(() => b.chatMit(a).length == 1);
    spion.zumServer = (_) => true;
    b.verbindung.stoppen();
    b.verbindung.starten(b.konto, b.krypto);
    await warte(() => a.verbindung.chat(b.code).last.stand == Stand.zugestellt);
    expect(b.chatMit(a), ['nur einmal']);
    bericht.zeile('OK  Verlorene Bestätigung: Nachricht kommt genau einmal an');
  });

  test('Ohne gültige Einladung gibt es kein Konto', () async {
    final code = (await chef.verbindung.einladen())!;
    Future<Konto> versuch(String einladung) async => Verbindung.registrieren(
        spion.adresse, spion.code, einladung, 'Fremder', await Krypto.neu(Tresor.imSpeicher()));
    final abgelehnt = throwsA(isA<VerbindungsFehler>()
        .having((f) => f.text, 'text', contains('Einladung')));
    await expectLater(versuch('EIN-AAAA-BBBB-CCCC-DDDD'), abgelehnt);
    await expectLater(versuch(''), abgelehnt);
    await versuch(code);
    await expectLater(versuch(code), abgelehnt); // nur einmal
    // Wer eingeladen wurde, darf selbst Freunde einladen.
    final a = await handy('Fabian');
    await warte(() => a.verbindung.darfEinladen);
    await versuch((await a.verbindung.einladen())!);
    bericht.zeile('OK  Kein Konto ohne Einladung, und jede gilt nur einmal');
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('YouTube-Kennung verlässt das Gerät nicht, auch nicht unter Bildern', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.nachrichtSenden(b.code, 'Schau https://youtu.be/dQw4w9WgXcQ?si=GEHEIM');
    await a.verbindung.bildSenden(b.code, 'https://youtu.be/dQw4w9WgXcQ?si=GEHEIM&t=5', grossesBild(Tresor.zufall(1000)));
    await warte(() => b.chatMit(a).length == 2);
    // Sonst bleibt das Bild für die nächsten Tests am Server liegen.
    await warte(() => Directory('${ordner.path}/dateien').listSync().isEmpty);
    for (final h in [a.chatMit(b), b.chatMit(a)]) {
      expect(h, ['Schau https://youtu.be/dQw4w9WgXcQ', 'https://youtu.be/dQw4w9WgXcQ?t=5']);
    }
    bericht.zeile('OK  YouTube-Kennung („si=“) wird vor dem Senden entfernt');
  });

  test('Bild: nach dem Ansehen auf beiden Geräten weg, auch ohne Frist', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.bildSenden(b.code, '', grossesBild(Tresor.zufall(1000)));
    await warte(() => b.verbindung.chat(a.code).lastOrNull?.anhang?.da ?? false);
    final id = b.verbindung.chat(a.code).single.id;
    await b.verbindung.bildGeschlossen(a.code, id);
    expect(b.verbindung.chat(a.code), hasLength(1)); // noch nicht angesehen
    expect(await b.verbindung.bildAngesehen(a.code, id), isTrue);
    expect(b.verbindung.rest(b.verbindung.chat(a.code).single).inSeconds,
        inInclusiveRange(8, 10));
    await warte(() => a.verbindung.chat(b.code).isEmpty);
    await b.verbindung.bildGeschlossen(a.code, id);
    expect(b.verbindung.chat(a.code), isEmpty);
    expect(await b.verbindung.bildAngesehen(a.code, id), isFalse);
    for (final h in [a, b]) {
      expect(h.krypto.tresor.dateiOrdner.listSync(), isEmpty);
    }
    await warte(() => Directory('${ordner.path}/dateien').listSync().isEmpty);
    bericht.zeile('OK  Bild nach dem Ansehen: überall gelöscht');
  });

  test('Nach dem Lesen: verschwindet auf beiden Geräten', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.fristSetzen(b.code, Frist.nachLesen);
    await a.verbindung.nachrichtSenden(b.code, 'psst');
    await warte(() => b.chatMit(a).length == 1);
    final id = b.verbindung.chat(a.code).single.id;

    // Chat nicht offen oder App im Hintergrund: gilt nicht als gelesen.
    b.verbindung.angezeigt(a.code, id);
    b.verbindung.chatGeoeffnet(a.code);
    b.verbindung.vordergrundSetzen(false);
    b.verbindung.angezeigt(a.code, id);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(b.verbindung.ungelesen(a.code), 1);

    b.verbindung.vordergrundSetzen(true);
    b.verbindung.angezeigt(a.code, id);
    await warte(() => a.chatMit(b).isEmpty);
    expect(b.chatMit(a), ['psst']);
    await b.verbindung.chatGeschlossen();
    expect(b.chatMit(a), isEmpty);
    bericht.zeile('OK  Nach dem Lesen: weg auf beiden Geräten');
  });

  group('Bilder', () {
    // Etwa 1,2 MB: 30 Stücke
    final inhalt = Tresor.zufall(1200 * 1000);
    final bild = grossesBild(inhalt);
    List<FileSystemEntity> amServer() =>
        Directory('${ordner.path}/dateien').listSync();
    List<File> dateienVon(Handy h) {
      final o = h.krypto.tresor.dateiOrdner;
      return o.existsSync() ? o.listSync().whereType<File>().toList() : [];
    }

    Nachricht? letzte(Handy h, Handy anderer) =>
        h.verbindung.chat(anderer.code).lastOrNull;
    bool fertig(Handy h, Handy anderer) =>
        letzte(h, anderer)?.anhang?.da ?? false;

    test('Kommt unverändert an, und der Spion sieht nichts', () async {
      final (a, b) = await zweiFreunde();
      expect(await a.verbindung.bildSenden(b.code, 'Schau mal', bild), isNull);
      // Text geht auch während der Übertragung.
      expect(await a.verbindung.nachrichtSenden(b.code, 'nebenbei'), isNull);
      await warte(() =>
          b.chatMit(a).length == 2 &&
          b.verbindung.chat(a.code).any((n) => n.anhang?.da ?? false));
      final n = b.verbindung.chat(a.code).firstWhere((n) => n.anhang != null);
      expect(n.text, 'Schau mal');
      final angaben = n.anhang! as Bild;
      expect((angaben.breite, angaben.hoehe), (4000, 3000));
      expect(await b.verbindung.bildLesen(a.code, n), bild.bytes);
      expect(b.verbindung.fortschritt(n.id), isNull);
      await warte(() => amServer().isEmpty);

      // Weder unterwegs noch auf den Festplatten steht etwas Lesbares.
      final probe = Uint8List.sublistView(inhalt, 5000, 5040);
      for (final m in RegExp(r'"daten": ?"([^"]+)"')
          .allMatches(spion.mitschnitt.toString())) {
        expect(enthaelt(base64Decode(m[1]!), probe), isFalse);
      }
      for (final h in [a, b]) {
        expect(dateienVon(h), hasLength(1));
        final roh = dateienVon(h).single.readAsBytesSync();
        expect(enthaelt(roh, probe), isFalse);
        expect(enthaelt(roh, ascii.encode('IHDR')), isFalse);
      }
      bericht.zeile('OK  Bild kommt Byte für Byte gleich an, Spion sieht nichts');
    });

    test('Abbruch mittendrin: Es geht dort weiter, wo es aufgehört hat',
        () async {
      final (a, b) = await zweiFreunde();
      var stuecke = 0;
      spion.zumServer = (p) =>
          !p.contains('"typ":"datei_stueck"') || ++stuecke <= 12;
      await a.verbindung.bildSenden(b.code, '', bild);
      await warte(() => stuecke > 12);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(b.chatMit(a), isEmpty);
      a.verbindung.stoppen();
      stuecke = -1000;
      a.verbindung.starten(a.konto, a.krypto);

      // Auch das Herunterladen bricht einmal ab.
      var geholt = 0;
      spion.zurApp = (p) =>
          p['typ'] == 'datei_stueck' && ++geholt > 11 ? [] : [p];
      await warte(() => geholt > 11);
      expect(stuecke + 1000, lessThanOrEqualTo(20)); // nicht alle 30 noch mal
      b.verbindung.stoppen();
      spion.zurApp = (p) {
        if (p['typ'] == 'datei_stueck') geholt++;
        return [p];
      };
      geholt = 0;
      b.verbindung.starten(b.konto, b.krypto);
      await warte(() => fertig(b, a));
      expect(geholt, lessThan(25));
      expect(await b.verbindung.bildLesen(a.code, letzte(b, a)!), bild.bytes);
      await warte(() => letzte(a, b)!.stand == Stand.zugestellt);
      bericht.zeile('OK  Abbruch beim Senden und Empfangen: geht nahtlos weiter');
    });

    test('Verändertes Stück fällt sofort auf', () async {
      final (a, b) = await zweiFreunde();
      spion.zurApp = (p) {
        if (p['typ'] != 'datei_stueck' || p['nr'] != 9) return [p];
        final daten = base64Decode(p['daten'] as String);
        return [
          {...p, 'daten': base64Encode(veraendert(daten, 777))},
        ];
      };
      await a.verbindung.bildSenden(b.code, 'falsch', bild);
      await warte(() => b.chatMit(a).any((t) => t.contains('ungültig')));
      expect(b.chatMit(a), hasLength(1));
      expect(dateienVon(b), isEmpty);
      bericht.zeile('OK  Verändertes Bild erkannt und verworfen');
    });

    test('Vertauschte oder fehlende Stücke fallen auf', () async {
      final (a, b) = await zweiFreunde();
      String? drei;
      spion.zurApp = (p) {
        if (p['typ'] != 'datei_stueck') return [p];
        if (p['nr'] == 3) drei = p['daten'] as String;
        return p['nr'] == 4 ? [{...p, 'daten': drei}] : [p];
      };
      await a.verbindung.bildSenden(b.code, 'falsch', bild);
      await warte(() => b.chatMit(a).any((t) => t.contains('ungültig')));
      expect(dateienVon(b), isEmpty);
    });

    test('Nach dem Lesen: Bild auf beiden Geräten und am Server weg', () async {
      final (a, b) = await zweiFreunde();
      await a.verbindung.fristSetzen(b.code, Frist.nachLesen);
      await a.verbindung.bildSenden(b.code, '', bild);
      await warte(() => fertig(b, a));
      b.verbindung.chatGeoeffnet(a.code);
      b.verbindung.angezeigt(a.code, letzte(b, a)!.id);
      await warte(() => a.chatMit(b).isEmpty);
      await b.verbindung.chatGeschlossen();
      expect(b.chatMit(a), isEmpty);
      expect(dateienVon(a), isEmpty);
      expect(dateienVon(b), isEmpty);
      await warte(() => amServer().isEmpty);
      bericht.zeile('OK  Bild nach dem Lesen: überall gelöscht');
    });
  });

  group('Videos', () {
    List<FileSystemEntity> amServer() =>
        Directory('${ordner.path}/dateien').listSync();
    Future<SauberesVideo> video() async => (await Film.lesen(
          await DateiQuelle.oeffnen('test/daten/geheim.mp4'),
        ))
            .saeubern();

    test('Kommt erst nach dem Antippen, unverändert, und ist danach weg', () async {
      final (a, b) = await zweiFreunde();
      final v = await video();
      final bytes = await v.lesen(0, v.laenge);
      final werte = <double>[];
      expect(
        await a.verbindung
            .videoSenden(b.code, 'Schau mal', v, fortschritt: werte.add),
        isNull,
      );
      await v.schliessen();
      expect(werte, isNotEmpty);
      await warte(() => b.verbindung.chat(a.code).isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      Nachricht n() => b.verbindung.chat(a.code).single;
      expect(n().text, 'Schau mal');
      expect(n().anhang!.da, isFalse); // nichts von selbst geladen
      expect(b.verbindung.fortschritt(n().id), isNull);
      expect(amServer(), hasLength(1));

      await b.verbindung.videoHolen(a.code, n());
      await warte(() => n().anhang!.da);
      await warte(() => amServer().isEmpty);
      final da = await b.verbindung.videoOeffnen(a.code, n());
      expect(await da.lesen(0, da.laenge), bytes);
      await da.schliessen();

      // Ansehen: Der Absender verliert seine Kopie, hier läuft die Zeit.
      expect(await b.verbindung.bildAngesehen(a.code, n().id), isTrue);
      await warte(() => a.chatMit(b).isEmpty);
      expect(b.verbindung.rest(n()).inSeconds, lessThan(310));
      b.verbindung.chatGeoeffnet(a.code);
      await b.verbindung.chatGeschlossen();
      expect(b.chatMit(a), isEmpty);
      bericht.zeile('OK  Video: erst nach dem Antippen geladen, danach überall weg');
    });

    test('Abbruch beim Laden: geht von selbst weiter', () async {
      final (a, b) = await zweiFreunde();
      // Groß genug für viele Stücke. Der Inhalt ist hier egal.
      final gross = _Rauschen(1200 * 1000, await video());
      await a.verbindung.videoSenden(b.code, '', gross);
      await warte(() => b.verbindung.chat(a.code).isNotEmpty);
      var geholt = 0;
      spion.zurApp = (p) =>
          p['typ'] == 'datei_stueck' && ++geholt > 10 ? [] : [p];
      await b.verbindung.videoHolen(a.code, b.verbindung.chat(a.code).single);
      await warte(() => geholt > 10);
      b.verbindung.stoppen();
      spion.zurApp = (p) => [p];
      b.verbindung.starten(b.konto, b.krypto);
      await warte(() => b.verbindung.chat(a.code).single.anhang!.da);
      // Kein echtes Video: Der Player bekommt es nie zu sehen.
      await expectLater(
        b.verbindung.videoOeffnen(a.code, b.verbindung.chat(a.code).single),
        throwsA(isA<FilmFehler>()),
      );
      bericht.zeile('OK  Video: Abbruch beim Laden, falsches Video abgelehnt');
    });
  });

  test('Sprachnachricht: kommt an, wird beim Anhören gelöscht', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.fristSetzen(b.code, Frist.nachLesen);
    final ton = Tresor.zufall(3 * Ton.bytesProSekunde); // 3 Sekunden Rauschen
    expect(await a.verbindung.tonSenden(b.code, ton), isNull);
    await warte(() =>
        b.verbindung.chat(a.code).lastOrNull?.anhang?.da ?? false);
    final n = b.verbindung.chat(a.code).single;
    final aufnahme = n.anhang! as Aufnahme;
    expect(Ton.dauer(aufnahme.groesse), const Duration(seconds: 3));
    expect(aufnahme.wellenform, Ton.wellenform(ton));
    expect(await b.verbindung.anhangLesen(a.code, n), ton);

    b.verbindung.chatGeoeffnet(a.code);
    b.verbindung.angezeigt(a.code, n.id); // Das passiert beim Abspielen.
    await warte(() => a.chatMit(b).isEmpty);
    // Zum Anhören bleiben eine Minute und die Länge der Aufnahme.
    final rest = b.verbindung.rest(b.verbindung.chat(a.code).single);
    expect(rest.inSeconds, inInclusiveRange(58, 63));
    await b.verbindung.chatGeschlossen();
    expect(b.krypto.tresor.dateiOrdner.listSync(), isEmpty);
    expect(a.krypto.tresor.dateiOrdner.listSync(), isEmpty);
    bericht.zeile('OK  Sprachnachricht kommt unverändert an und löscht sich');
  });

  test('Sticker: kommt an, der Spion sieht nichts, am Server bleibt nichts', () async {
    final (a, b) = await zweiFreunde();
    final png = File('assets/smileys/bekifft.png').readAsBytesSync();
    await a.verbindung.sticker!.hinzufuegen(png);
    final id = a.verbindung.sticker!.alle.single;
    expect(await a.verbindung.stickerSenden(b.code, id), isNull);
    expect(await a.verbindung.stickerSenden(b.code, 'gibt-es-nicht'), isNotNull);
    await warte(() => b.verbindung.chat(a.code).lastOrNull?.anhang?.da ?? false);
    final n = b.verbindung.chat(a.code).single;
    expect(n.anhang, isA<Sticker>());
    expect(await b.verbindung.bildLesen(a.code, n), bildSaeubern(png).bytes);
    await warte(() => Directory('${ordner.path}/dateien').listSync().isEmpty);
    for (final m in RegExp(r'"(?:daten|inhalt)": ?"([^"]+)"')
        .allMatches(spion.mitschnitt.toString())) {
      expect(enthaelt(base64Decode(m[1]!), ascii.encode('IHDR')), isFalse);
      expect(enthaelt(base64Decode(m[1]!), ascii.encode('sticker')), isFalse);
    }

    // Ein verändertes Stück fällt auf.
    spion.zurApp = (p) {
      if (p['typ'] != 'datei_stueck') return [p];
      final daten = base64Decode(p['daten'] as String);
      return [{...p, 'daten': base64Encode(veraendert(daten, 99))}];
    };
    await a.verbindung.stickerSenden(b.code, id);
    await warte(() => b.chatMit(a).any((t) => t.contains('ungültig')));
    bericht.zeile('OK  Sticker kommt gleich an, Spion sieht nichts, Fälschung fällt auf');
  });

  test('Dokument als Antwort: kommt gleich an, der Spion sieht nichts', () async {
    final (a, b) = await zweiFreunde();
    await b.verbindung.nachrichtSenden(a.code, 'Schickst du mir den Plan?');
    await warte(() => a.chatMit(b).isNotEmpty);
    final frage = a.verbindung.chat(b.code).single;
    final inhalt = File('test/daten/latex.pdf').readAsBytesSync();
    final pdf = await SauberesDokument.pruefen(inhalt, 'Geheimer Plan.pdf');
    expect(
      await a.verbindung.dokumentSenden(b.code, pdf, antwortAuf: frage.id),
      isNull,
    );
    await warte(() => b.verbindung.chat(a.code).lastOrNull?.anhang?.da ?? false);
    final n = b.verbindung.chat(a.code).last;
    expect(n.antwortAuf, b.verbindung.chat(a.code).first.id);
    final da = await b.verbindung.dokumentLesen(a.code, n);
    expect((da.name, da.art), ('Geheimer Plan.pdf', Dokumentart.pdf));
    expect(da.bytes, inhalt);
    await warte(() => Directory('${ordner.path}/dateien').listSync().isEmpty);
    for (final m in RegExp(r'"(?:daten|inhalt)": ?"([^"]+)"')
        .allMatches(spion.mitschnitt.toString())) {
      for (final wort in ['%PDF', 'Geheimer Plan', frage.id]) {
        expect(enthaelt(base64Decode(m[1]!), ascii.encode(wort)), isFalse);
      }
    }

    // Eine veränderte App schickt trotzdem etwas Böses: Der Empfänger bekommt
    // es nicht auf seine Festplatte.
    final boese = SauberesDokument(
      latin1.encode('%PDF-1.7\n1 0 obj << /S /JavaScript /JS (x) >> endobj\n%%EOF'),
      'Harmlos.pdf',
      Dokumentart.pdf,
    );
    await a.verbindung.dokumentSenden(b.code, boese);
    await warte(() =>
        b.verbindung.chat(a.code).length == 3 &&
        b.verbindung.chat(a.code).last.anhang!.da);
    await expectLater(
      b.verbindung.dokumentLesen(a.code, b.verbindung.chat(a.code).last),
      throwsA(isA<DokumentFehler>()),
    );
    bericht.zeile('OK  Dokument kommt gleich an, Spion sieht nichts, Skript fliegt auf');
  });

  group('Gruppen', () {
    bool dabei(Handy h, String id, List<Handy> andere) {
      final g = h.verbindung.gruppe(id);
      return g != null &&
          andere.every((a) => g.mitglied(a.code)?.dabei == Dabei.ja);
    }

    List<String> texte(Handy h, String id) => [
          for (final n in h.verbindung.chat(id))
            n.istHinweis
                ? '[${n.text}]'
                : '${h.verbindung.nameIn(h.verbindung.gruppe(id), n.von ?? h.code)}: ${n.text}',
        ];

    /// A ist mit B und C befreundet, B und C kennen sich nicht. A gründet.
    Future<(Handy, Handy, Handy, String)> dreiInGruppe() async {
      final a = await handy('Anna');
      final b = await handy('Ben');
      final c = await handy('Clara');
      await befreunden(a, b);
      await befreunden(a, c);
      expect(
        await a.verbindung.gruppeAnlegen('GEHEIMBUND', a.verbindung.kontakte),
        isNull,
      );
      final id = a.verbindung.gruppen.single.id;
      for (final h in [b, c]) {
        await warte(() => h.verbindung.einladungen.isNotEmpty);
        expect(h.verbindung.gruppen, isEmpty);
        expect(await h.verbindung.gruppeBeitreten(id), isNull);
      }
      await warte(() =>
          dabei(a, id, [b, c]) && dabei(b, id, [a, c]) && dabei(c, id, [a, b]));
      return (a, b, c, id);
    }

    test('Einladen, zustimmen, schreiben. Der Spion erfährt keinen Namen',
        () async {
      final (a, b, c, id) = await dreiInGruppe();
      expect(await a.verbindung.nachrichtSenden(id, 'Hallo GEHEIM1'), isNull);
      await warte(() =>
          texte(b, id).length == 1 && texte(c, id).length == 1);
      // Ben und Clara sind keine Kontakte, in der Gruppe geht es trotzdem.
      final gruss = a.verbindung.chat(id).last.id;
      expect(
        await b.verbindung.nachrichtSenden(id, 'Servus GEHEIM2', antwortAuf: gruss),
        isNull,
      );
      await warte(() =>
          texte(a, id).length == 2 && texte(c, id).length == 2);
      expect(texte(a, id), ['Du: Hallo GEHEIM1', 'Ben: Servus GEHEIM2']);
      // „~“: Den Namen kennt Clara nur von Anna.
      expect(texte(c, id), ['Anna: Hallo GEHEIM1', '~Ben: Servus GEHEIM2']);
      await warte(() =>
          a.verbindung.chat(id).first.stand == Stand.zugestellt);
      expect(c.verbindung.kontakte.single.code, a.code);
      expect(c.verbindung.chat(b.code), isEmpty);

      final alles = spion.mitschnitt.toString();
      expect(alles, isNot(contains('GEHEIM')));
      final db = File('${ordner.path}/test.db').readAsBytesSync();
      expect(enthaelt(db, utf8.encode('GEHEIM')), isFalse);
      bericht.zeile('OK  Gruppe: Alle lesen mit, Spion sieht weder Text noch Namen');
    });

    test('Bild: einmal hochgeladen, bei allen angekommen, dann weg', () async {
      final (a, b, c, id) = await dreiInGruppe();
      final bild = grossesBild(Tresor.zufall(300 * 1000));
      var hochgeladen = 0;
      spion.zumServer = (p) {
        if (p.contains('"typ":"datei_stueck"')) hochgeladen++;
        return true;
      };
      expect(await b.verbindung.bildSenden(id, 'Schaut', bild), isNull);
      for (final h in [a, c]) {
        await warte(() => h.verbindung.chat(id).lastOrNull?.anhang?.da ?? false);
        final n = h.verbindung.chat(id).last;
        expect(await h.verbindung.bildLesen(id, n), bild.bytes);
      }
      expect(hochgeladen, 8);
      await warte(() => Directory('${ordner.path}/dateien').listSync().isEmpty);
      bericht.zeile('OK  Gruppenbild: nur einmal hochgeladen, danach gelöscht');
    });

    test('Nach dem Lesen: beim Absender weg, wenn ALLE gelesen haben', () async {
      final (a, b, c, id) = await dreiInGruppe();
      await a.verbindung.fristSetzen(id, Frist.nachLesen);
      await a.verbindung.nachrichtSenden(id, 'psst');
      Future<void> lesen(Handy h) async {
        await warte(() => h.verbindung.chat(id).isNotEmpty);
        h.verbindung.chatGeoeffnet(id);
        h.verbindung.angezeigt(id, h.verbindung.chat(id).single.id);
      }

      await lesen(b);
      await warte(() => a.verbindung.chat(id).single.empfaenger!.length == 1);
      await lesen(c);
      await warte(() => a.verbindung.chat(id).isEmpty);
      await b.verbindung.chatGeschlossen();
      expect(b.verbindung.chat(id), isEmpty);
    });

    test('Wer entfernt wird oder austritt, bekommt nichts mehr', () async {
      final (a, b, c, id) = await dreiInGruppe();
      await b.verbindung.nachrichtSenden(id, 'eins');
      await warte(() => texte(c, id).length == 1);
      final vorher = spion.mitschnitt.length;
      expect(await a.verbindung.gruppeAendern(id, weg: {c.code}), isNull);
      await warte(() => !b.verbindung.gruppe(id)!.hat(c.code));
      await warte(() => c.verbindung.gruppe(id) == null);
      expect(c.verbindung.chat(id), isEmpty);
      expect(c.krypto.gemerkteKontakte, [a.code]); // Bens Schlüssel ist weg
      await b.verbindung.nachrichtSenden(id, 'zwei');
      await a.verbindung.nachrichtSenden(id, 'drei');
      await warte(() => texte(a, id).length == 3 && texte(b, id).length == 3);
      // Es wurde nicht einmal etwas für Clara verschlüsselt.
      expect(
        spion.mitschnitt.toString().substring(vorher),
        isNot(contains('"typ":"nachricht","an":"${c.code}"')),
      );

      // Ben geht selbst. Bei Anna verschwindet er aus der Liste.
      expect(await b.verbindung.gruppeVerlassen(id), isNull);
      await warte(() => !a.verbindung.gruppe(id)!.hat(b.code));
      expect(await a.verbindung.nachrichtSenden(id, 'allein'), isNotNull);
      bericht.zeile('OK  Entfernt oder ausgetreten: bekommt nichts mehr');
    });

    test('Auflösen: bei allen weg', () async {
      final (a, b, c, id) = await dreiInGruppe();
      await a.verbindung.nachrichtSenden(id, 'bald weg');
      await warte(() => texte(b, id).length == 1 && texte(c, id).length == 1);
      await a.verbindung.gruppeVerlassen(id);
      await warte(() =>
          b.verbindung.gruppe(id) == null && c.verbindung.gruppe(id) == null);
      for (final h in [a, b, c]) {
        expect(h.krypto.tresor.kopie().keys.where((k) => k.contains(id)), isEmpty);
      }
    });

    test('Der Server setzt heimlich jemanden dazu: Er bekommt nichts', () async {
      final dieb = await Geraet.neu();
      spion.zurApp = (p) {
        for (final g in (p['gruppen'] as List?) ?? const []) {
          ((g as Map)['mitglieder'] as List).add({
            'code': dieb.code,
            'stand': 1,
            'identitaet': base64Encode(dieb.krypto.identitaet),
          });
        }
        return [p];
      };
      final (a, b, c, id) = await dreiInGruppe();
      await a.verbindung.nachrichtSenden(id, 'unter uns');
      await b.verbindung.nachrichtSenden(id, 'genau');
      await warte(() => texte(c, id).length == 2);
      for (final h in [a, b, c]) {
        expect(h.verbindung.gruppe(id)!.hat(dieb.code), isFalse);
        expect(h.krypto.gemerkteKontakte, isNot(contains(dieb.code)));
      }
      expect(
        spion.mitschnitt.toString(),
        isNot(contains('"an":"${dieb.code}"')),
      );
      bericht.zeile('OK  Server kann niemanden heimlich in eine Gruppe setzen');
    });

    test('Der Server vertauscht den Schlüssel eines Mitglieds', () async {
      final dieb = await Geraet.neu();
      late String opfer;
      spion.zurApp = (p) {
        for (final g in (p['gruppen'] as List?) ?? const []) {
          for (final m in (g as Map)['mitglieder'] as List) {
            if ((m as Map)['code'] == opfer) {
              m['identitaet'] = base64Encode(dieb.krypto.identitaet);
            }
          }
        }
        return [p];
      };
      opfer = '';
      final a = await handy('Anna');
      final b = await handy('Ben');
      final c = await handy('Clara');
      await befreunden(a, b);
      await befreunden(a, c);
      opfer = c.code;
      await a.verbindung.gruppeAnlegen('Runde', a.verbindung.kontakte);
      final id = a.verbindung.gruppen.single.id;
      for (final h in [b, c]) {
        await warte(() => h.verbindung.einladungen.isNotEmpty);
        await h.verbindung.gruppeBeitreten(id);
      }
      await warte(() => dabei(b, id, [a, c]));
      // Ben kennt Clara nur über die Gruppe. Der falsche Schlüssel fällt auf.
      final meldungen = <String>[];
      b.verbindung.meldungen.listen(meldungen.add);
      expect(await b.verbindung.nachrichtSenden(id, 'GEHEIM'), isNull);
      await warte(() => texte(a, id).length == 1);
      expect(meldungen, ['Nicht gesendet an: ~Clara']);
      expect(b.krypto.identitaetVon(c.code), isNull);
      bericht.zeile('OK  Falscher Schlüssel in der Gruppe: "${meldungen.single}"');
    });

    test('Verlorene Mitgliederliste wird nachgeholt', () async {
      final (a, b, c, id) = await dreiInGruppe();
      // Die neue Fassung kommt bei Ben und Clara nie an.
      spion.zumServer = (p) => !p.contains('"typ":"nachricht"');
      await a.verbindung.gruppeAendern(id, name: 'Neuer Name');
      await Future<void>.delayed(const Duration(seconds: 1));
      spion.zumServer = (_) => true;
      for (final h in [b, c]) {
        expect(h.verbindung.gruppe(id)!.name, 'GEHEIMBUND');
        await warte(() => h.verbindung.gruppe(id)!.name == 'Neuer Name');
      }
      bericht.zeile('OK  Verlorene Mitgliederliste wird von selbst nachgeholt');
    });
  });

  test('Update: kommt vom Server, aber nur das echte wird installiert', () async {
    final geheim = IdentityKeyPair.generate();
    final inhalt = Tresor.zufall(3 * 1000 * 1000); // 12 Stücke
    final updates = Directory('${ordner.path}/updates')..createSync();
    addTearDown(() => updates.deleteSync(recursive: true));
    File('${updates.path}/android-20.apk').writeAsBytesSync(inhalt);
    File('${updates.path}/angaben.json').writeAsStringSync(jsonEncode(
      UpdateAngaben(20, '1.0.0', 'Neu', {
        'android': UpdateDatei(inhalt.length, base64Encode(sha256.convert(inhalt).bytes)),
      }).unterschreiben(geheim),
    ));

    Future<(Verbindung, List<Uint8List>, List<String>)> app({int nummer = 10}) async {
      final h = await handy('Fabian');
      final v = h.verbindung..stoppen();
      final installiert = <Uint8List>[];
      final meldungen = <String>[];
      v.meldungen.listen(meldungen.add);
      v.updater
        ..nummer = nummer
        ..schluessel = base64Encode(geheim.publicKey)
        ..geraet = 'android'
        ..ordner = (() async => Directory('${ordner.path}/${h.code}'))
        ..installieren =
            ((datei) async => installiert.add(datei.readAsBytesSync()));
      v.starten(h.konto, h.krypto);
      await warte(() => v.verbunden);
      return (v, installiert, meldungen);
    }

    final (v, installiert, _) = await app();
    await warte(() => v.updater.neu != null);
    expect(v.updater.neu!.neues, 'Neu');
    await warte(() => !v.updateUngesehen); // Die App ist ja vorne.
    // Unterwegs reißt einmal die Verbindung ab.
    var stuecke = 0;
    spion.zurApp = (p) =>
        p['typ'] == 'update_stueck' && ++stuecke > 5 ? [] : [p];
    await v.updater.laden();
    await warte(() => stuecke > 5);
    spion.zurApp = (p) {
      if (p['typ'] == 'update_stueck') stuecke++;
      return [p];
    };
    stuecke = 0;
    await spion.trennen();
    await warte(() => installiert.isNotEmpty);
    expect(installiert.single, inhalt);
    expect(stuecke, lessThan(12)); // nicht noch einmal von vorn

    // Wer schon die neueste Version hat, bekommt nichts angeboten.
    final (aktuell, _, _) = await app(nummer: 20);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(aktuell.updater.neu, isNull);

    // Der Server verändert ein einziges Bit im Update.
    spion.zurApp = (p) => p['typ'] == 'update_stueck' && p['nr'] == 7
        ? [
            {
              ...p,
              'daten': base64Encode(
                veraendert(base64Decode(p['daten'] as String), 99),
              ),
            },
          ]
        : [p];
    final (opfer, nichts, meldungen) = await app();
    await warte(() => opfer.updater.neu != null);
    await opfer.updater.laden();
    await warte(() => meldungen.isNotEmpty);
    expect(meldungen.single, contains('gefälscht'));
    expect(nichts, isEmpty);

    // Er erfindet eine noch neuere Version.
    spion.zurApp = (p) => p['typ'] == 'update'
        ? [
            {
              ...p,
              'angaben':
                  (p['angaben'] as String).replaceFirst('"nummer":20', '"nummer":21'),
            },
          ]
        : [p];
    final (nochEins, _, _) = await app();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(nochEins.updater.neu, isNull);
    // Das Handy verhindert die Installation. Danach geht es noch einmal.
    spion.zurApp = (p) => [p];
    final (blockiert, _, _) = await app();
    await warte(() => blockiert.updater.neu != null);
    final klappt = blockiert.updater.installieren;
    blockiert.updater.installieren = (_) async =>
        throw PlatformException(code: 'blockiert', message: 'INSTALL_X');
    await blockiert.updater.laden();
    await warte(() => blockiert.updater.problem != null);
    expect(blockiert.updater.problem, contains('Automatische Sperre'));
    expect(blockiert.updater.problem, endsWith('INSTALL_X'));
    expect(blockiert.updater.neu, isNotNull);
    blockiert.updater.installieren = klappt;
    await blockiert.updater.laden();
    expect(blockiert.updater.problem, isNull);
    bericht.zeile('OK  Update: echtes installiert, verändertes und erfundenes nicht');
  });

  test('Profilbild: Freunde bekommen es, der Spion sieht nichts', () async {
    final (a, b) = await zweiFreunde();
    final eins = rauschen(1), zwei = rauschen(2);
    await a.verbindung.profilbildSetzen(eins);
    expect(a.verbindung.profilbild(a.code), eins);
    await warte(() => b.verbindung.profilbild(a.code) != null);
    expect(b.verbindung.profilbild(a.code), eins);
    expect(b.verbindung.ungelesen(a.code), 0);

    // Ein neuer Freund bekommt es von selbst.
    final c = await handy('Clara');
    await befreunden(c, a);
    await warte(() => c.verbindung.profilbild(a.code) != null);

    // Neu verbinden: Es wird nicht noch einmal verschickt.
    await Future<void>.delayed(const Duration(seconds: 1)); // Bestätigungen
    var gesendet = 0;
    spion.zumServer = (p) {
      if (p.contains('"typ":"nachricht"')) gesendet++;
      return true;
    };
    await spion.trennen();
    await warte(() => !a.verbindung.verbunden);
    a.verbindung.neuVersuchen();
    await warte(() => a.verbindung.verbunden);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(gesendet, 0);
    await warte(() => b.verbindung.verbunden && c.verbindung.verbunden);

    await a.verbindung.profilbildSetzen(zwei);
    await warte(() => [b, c].every((h) => '${h.verbindung.profilbild(a.code)}' == '$zwei'));
    // Entfernt, während Clara nicht da ist: Sie erfährt es später.
    c.verbindung.stoppen();
    await a.verbindung.profilbildSetzen(null);
    await warte(() => b.verbindung.profilbild(a.code) == null);
    expect(c.verbindung.profilbild(a.code), zwei);
    c.verbindung.starten(c.konto, c.krypto);
    await warte(() => c.verbindung.profilbild(a.code) == null);

    final alles = spion.mitschnitt.toString();
    for (final bild in [eins, zwei]) {
      expect(alles, isNot(contains(base64Encode(bild))));
      for (final m in RegExp(r'"inhalt": ?"([^"]+)"').allMatches(alles)) {
        expect(enthaelt(base64Decode(m[1]!), bild.sublist(200, 220)), isFalse);
      }
    }
    expect(alles, isNot(contains('profilbild')));
    bericht.zeile('OK  Profilbild: bei allen Freunden, für den Spion unsichtbar');
  });

  test('Status: Freunde sehen ihn, der Spion nicht', () async {
    final (a, b) = await zweiFreunde();
    final c = await handy('Clara');
    await befreunden(a, c);
    await b.verbindung.blockieren(a.code, 'Anna');
    await a.verbindung.blockieren(c.code, 'Clara');
    await b.verbindung.statusSetzen(const Status(Lage.abwesend, 'GEHEIM im Kino'));
    expect(b.verbindung.meinStatus.text, 'GEHEIM im Kino');
    b.verbindung.freigeben(a.code);
    // Solange A blockiert war, bekam er nichts. Jetzt schon.
    await warte(() => a.verbindung.statusVon(b.code).lage == Lage.abwesend);
    expect(a.verbindung.statusVon(b.code).text, 'GEHEIM im Kino');
    expect(a.verbindung.ungelesen(b.code), 0);

    // Clara ist blockiert und erfährt meinen Status nicht.
    await a.verbindung.statusSetzen(const Status(Lage.nichtStoeren));
    await warte(() => b.verbindung.statusVon(a.code).lage == Lage.nichtStoeren);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(c.verbindung.statusVon(a.code).lage, Lage.da);

    // Zurückgenommen, während B nicht da ist
    b.verbindung.stoppen();
    await a.verbindung.statusSetzen(const Status());
    b.verbindung.starten(b.konto, b.krypto);
    await warte(() => b.verbindung.statusVon(a.code).lage == Lage.da);
    final alles = spion.mitschnitt.toString();
    for (final wort in ['GEHEIM', 'Kino', '"status"', 'abwesend']) {
      expect(alles, isNot(contains(wort)));
    }
    bericht.zeile('OK  Status: bei den Freunden, für den Spion unsichtbar');
  });

  test('Der Server erfindet einen Kontakt: Er bekommt kein Profilbild', () async {
    final (a, b) = await zweiFreunde();
    final fremd = await handy('Anna');
    await a.verbindung.profilbildSetzen(rauschen(1));
    await warte(() => b.verbindung.profilbild(a.code) != null);
    // Alles an dem Kontakt ist echt, nur hat A ihn nie bestätigt.
    spion.zurApp = (p) => p['typ'] == 'liste'
        ? [
            {
              ...p,
              'kontakte': [
                ...p['kontakte'] as List,
                {
                  'code': fremd.code,
                  'name': 'Anna',
                  'online': true,
                  'identitaet': base64Encode(fremd.krypto.identitaet),
                },
              ],
            },
          ]
        : [p];
    final anFremd = <String>[];
    spion.zumServer = (p) {
      if (p.contains(fremd.code) && !p.contains('"typ":"anmelden"')) anFremd.add(p);
      return true;
    };
    a.verbindung.stoppen();
    a.verbindung.starten(a.konto, a.krypto);
    await warte(() => a.verbindung.kontakt(fremd.code) != null);
    expect(a.verbindung.kontakt(fremd.code)!.geprueft, isTrue);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(anFremd, isEmpty);
    bericht.zeile('OK  Erfundener Kontakt bekommt kein Profilbild');
  });

  test('Namen ändern: alle erfahren es, und es steht nur 24 Stunden im Chat', () async {
    final (a, b) = await zweiFreunde();
    final c = await handy('Clara');
    await befreunden(a, c);
    // Clara kennt Freund nur aus der Gruppe.
    expect(await a.verbindung.gruppeAnlegen('Runde', a.verbindung.kontakte), isNull);
    final id = a.verbindung.gruppen.single.id;
    for (final h in [b, c]) {
      await warte(() => h.verbindung.einladungen.isNotEmpty);
      await h.verbindung.gruppeBeitreten(id);
    }
    expect(b.verbindung.meinName, 'Freund');
    b.verbindung.kontoSpeichern = (konto) async => expect(konto.name, 'Fuchs');
    expect(await b.verbindung.nameAendern('Fuchs'), isTrue);
    expect(b.verbindung.meinName, 'Fuchs');
    await warte(() => a.verbindung.kontakt(b.code)!.name == 'Fuchs');
    await warte(() => a.chatMit(b).isNotEmpty);
    expect(a.chatMit(b), ['[Freund heißt jetzt Fuchs.]']);
    expect(a.verbindung.ungelesen(b.code), 0);
    await warte(() =>
        c.verbindung.nameIn(c.verbindung.gruppe(id), b.code) == '~Fuchs');
    // Nach einem Neustart steht es noch da, nach 24 Stunden nicht mehr.
    final chat = Postfach(a.krypto).chat(b.code).single;
    expect((chat.istHinweis, chat.text), (true, 'Freund heißt jetzt Fuchs.'));
    final spaeter = DateTime.now().add(const Duration(hours: 24, seconds: 1));
    final morgen = Postfach(a.krypto, uhr: () => spaeter);
    expect(morgen.chat(b.code), isEmpty);
    await morgen.aufraeumen();
    expect(a.krypto.tresor.namen('chat/${b.code}/'), isEmpty);
    // Unsinn lehnt der Server ab.
    final meldungen = <String>[];
    b.verbindung.meldungen.listen(meldungen.add);
    expect(await b.verbindung.nameAendern('Fuchs\u202e'), isFalse);
    expect(b.verbindung.meinName, 'Fuchs');
    await warte(() => meldungen.isNotEmpty);
    expect(meldungen.single, contains('normale Zeichen'));
    bericht.zeile('OK  Neuer Name kommt überall an, der Hinweis löscht sich');

    // Auch die Gruppe kann umbenannt werden, aber nur vom Chef.
    await b.verbindung.gruppeAendern(id, name: 'Gekapert');
    expect(b.verbindung.gruppe(id)!.name, 'Runde');
    await a.verbindung.gruppeAendern(id, name: 'Rudel');
    for (final h in [a, b, c]) {
      await warte(() => h.verbindung.gruppe(id)!.name == 'Rudel');
      await warte(() => h.verbindung.chat(id).isNotEmpty);
      expect(h.verbindung.chat(id).single.text, '„Runde“ heißt jetzt „Rudel“.');
      expect(h.verbindung.ungelesen(id), 0);
      expect(Postfach(h.krypto).chat(id).single.istHinweis, isTrue);
    }
    // Neue Mitglieder sind keine Umbenennung.
    await a.verbindung.gruppeAendern(id, weg: {c.code});
    await warte(() => b.verbindung.gruppe(id)!.mitglieder.length == 2);
    expect(b.verbindung.chat(id), hasLength(1));
    bericht.zeile('OK  Neuer Gruppenname kommt an, nur der Chef darf das');
  });

  test('Schweigt der Server, sagt die App es', () async {
    final (_, b) = await zweiFreunde();
    final v = b.verbindung..geduld = const Duration(milliseconds: 300);
    final meldungen = <String>[];
    v.meldungen.listen(meldungen.add);
    // Ein alter Server übergeht, was er nicht kennt.
    spion.zumServer = (p) => !p.contains('"typ":"name"');
    expect(await v.nameAendern('Fuchs'), isFalse);
    expect(v.meinName, 'Freund');
    await warte(() => meldungen.isNotEmpty);
    expect(meldungen.single, contains('ältere Version'));
    meldungen.clear();
    v.stoppen();
    expect(await v.nameAendern('Fuchs'), isFalse);
    await warte(() => meldungen.isNotEmpty);
    expect(meldungen.single, contains('keine Verbindung'));
    bericht.zeile('OK  Klappt etwas am Server nicht, erfährt man es immer');
  });

  test('Blockieren: Der andere merkt nichts, und der Server kann nichts durchlassen',
      () async {
    final (a, b) = await zweiFreunde();
    await b.verbindung.nachrichtSenden(a.code, 'eins');
    await warte(() => a.chatMit(b).length == 1);
    await a.verbindung.profilbildSetzen(rauschen(1));
    await warte(() => b.verbindung.profilbild(a.code) != null);
    await a.verbindung.blockieren(b.code, 'Freund');
    expect(a.verbindung.kontakte, isEmpty);
    expect(a.verbindung.blockierte.single.name, 'Freund');
    await warte(() => !b.verbindung.kontakt(a.code)!.online);
    expect(await b.verbindung.nachrichtSenden(a.code, 'zwei'), isNull);
    await warte(() => b.verbindung.chat(a.code).last.stand == Stand.angenommen);
    await a.verbindung.profilbildSetzen(rauschen(2)); // geht nicht an B
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(b.verbindung.chat(a.code).last.stand, Stand.angenommen);
    expect(b.verbindung.profilbild(a.code), rauschen(1));
    expect(a.verbindung.ungelesenGesamt, 0);

    // Der Server hält sich nicht daran und behauptet, niemand sei blockiert.
    spion.zurApp = (p) => p['typ'] == 'liste' ? [{...p, 'blockiert': <String>[]}] : [p];
    spion.zumServer = (p) => !p.contains('"typ":"blockieren"');
    a.verbindung.stoppen();
    a.verbindung.starten(a.konto, a.krypto);
    await warte(() => a.verbindung.verbunden);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(a.verbindung.kontakte, isEmpty);
    expect(a.verbindung.istBlockiert(b.code), isTrue);
    spion.zurApp = (p) => [p];
    spion.zumServer = (_) => true;

    // Eine echte Nachricht, am Server vorbei zugestellt.
    final u = (await Postfach(b.krypto).stillSchicken(
            a.code, a.code, {'art': 'text'}))
        .single;
    final post = Postfach(a.krypto);
    expect(
      (await post.empfangen(b.code, u.art, base64Decode(u.inhalt), istKontakt: false)).$1,
      Eingang.unerlaubt,
    );

    // Freigeben: Er ist wieder da, und beide können schreiben.
    a.verbindung.stoppen();
    expect(a.verbindung.freigeben(b.code), isFalse); // ohne Verbindung nicht
    a.verbindung.starten(a.konto, a.krypto);
    await warte(() => a.verbindung.verbunden);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(a.verbindung.freigeben(b.code), isTrue);
    await warte(() => a.verbindung.kontakt(b.code) != null);
    expect(a.verbindung.blockierte, isEmpty);
    await b.verbindung.nachrichtSenden(a.code, 'drei');
    await warte(() => a.chatMit(b).contains('drei'));
    expect(a.chatMit(b), isNot(contains('zwei')));
    await a.verbindung.nachrichtSenden(b.code, 'vier');
    await warte(() => b.chatMit(a).contains('vier'));
    await warte(() => '${b.verbindung.profilbild(a.code)}' == '${rauschen(2)}');
    bericht.zeile('OK  Blockiert heißt blockiert, auch wenn der Server mogelt');
  });

  test('Blockieren, während man offline ist: Der Server erfährt es später', () async {
    final (a, b) = await zweiFreunde();
    a.verbindung.stoppen();
    await a.verbindung.blockieren(b.code, 'Freund');
    a.verbindung.starten(a.konto, a.krypto);
    await warte(() => spion.mitschnitt.toString().contains('"blockiert": ["${b.code}"]'));
    expect(a.verbindung.kontakte, isEmpty);
    await b.verbindung.nachrichtSenden(a.code, 'x');
    await warte(() => b.verbindung.chat(a.code).last.stand == Stand.angenommen);
  });

  test('Umzug: neues Gerät schreibt weiter, das alte ist draußen', () async {
    final (a, b) = await zweiFreunde();
    final c = await handy('Clara');
    await befreunden(a, c);
    await a.verbindung.nachrichtSenden(b.code, 'GEHEIMER CHAT');
    await warte(() => b.chatMit(a).length == 1);
    await b.verbindung.nachrichtSenden(a.code, 'Antwort');
    await warte(() => a.chatMit(b).length == 2);
    await b.verbindung.profilbildSetzen(rauschen(1));
    await warte(() => a.verbindung.profilbild(b.code) != null);
    // A ist Chef einer Gruppe mit beiden.
    await a.verbindung.gruppeAnlegen('Runde', a.verbindung.kontakte);
    final id = a.verbindung.gruppen.single.id;
    for (final h in [b, c]) {
      await warte(() => h.verbindung.einladungen.isNotEmpty);
      await h.verbindung.gruppeBeitreten(id);
    }
    await warte(() => a.verbindung.gruppe(id)!.empfaenger(a.code).length == 2);

    final passwort = Sicherung.neuesPasswort();
    Future<Uint8List> sichern() async {
      final s = a.verbindung.sicherungErstellen()!;
      expect(await a.verbindung.sicherungGilt(s), isTrue);
      return s.verschliessen(passwort);
    }

    final veraltet = await sichern();
    final datei = await sichern();
    // Danach passiert noch etwas: Clara fliegt raus, und Sachen ändern sich.
    await a.verbindung.gruppeAendern(id, weg: {c.code});
    await warte(() => c.verbindung.gruppe(id) == null);
    await a.verbindung.nameAendern('Fabian 2');
    await b.verbindung.profilbildSetzen(rauschen(2));
    await warte(() => '${a.verbindung.profilbild(b.code)}' == '${rauschen(2)}');

    Future<Konto> umziehen(Uint8List datei) =>
        Verbindung.umziehen(Sicherung.oeffnen(datei, passwort.toLowerCase()));
    // Nur die neueste gilt.
    await expectLater(umziehen(veraltet), throwsA(isA<VerbindungsFehler>()));
    final konto = await umziehen(datei);
    expect((konto.code, konto.name), (a.code, 'Fabian 2'));
    await warte(() => a.verbindung.angehalten);
    a.verbindung.neuVersuchen();
    await warte(() => a.verbindung.kontoUnbekannt);

    final krypto = Krypto.laden(
      Tresor.imSpeicher(Sicherung.oeffnen(datei, passwort).fuerNeuesGeraet),
    )!;
    expect(krypto.code, a.code);
    // B weiß noch nichts vom Umzug und schreibt mit der alten Sitzung.
    await b.verbindung.nachrichtSenden(a.code, 'noch mit alter Sitzung');
    final neu = await Handy.starten(konto, krypto);
    addTearDown(neu.verbindung.beenden);
    await warte(() => neu.verbindung.kontakte.length == 2);
    expect(neu.chatMit(b).where((t) => t.contains('GEHEIM')), isEmpty);
    await warte(() => krypto.gemerkteKontakte.length == 2);
    await Future<void>.delayed(const Duration(seconds: 1)); // neue Sitzungen
    expect(await b.verbindung.nachrichtSenden(neu.code, 'Bist du das?'), isNull);
    await warte(() => neu.chatMit(b).contains('Bist du das?'));
    expect(await neu.verbindung.nachrichtSenden(b.code, 'Ja, neues Handy'), isNull);
    await warte(() => b.chatMit(neu).contains('Ja, neues Handy'));
    expect(neu.verbindung.sicherheitsnummer(b.code),
        b.verbindung.sicherheitsnummer(a.code));

    // Die Gruppe geht weiter, aber Clara kommt nicht wieder hinein.
    await warte(() => neu.verbindung.gruppe(id)?.empfaenger(neu.code).length == 1);
    expect(await neu.verbindung.nachrichtSenden(id, 'an die Gruppe'), isNull);
    await warte(() => b.verbindung.chat(id).any((n) => n.text == 'an die Gruppe'));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(c.verbindung.gruppe(id), isNull);
    expect(c.verbindung.einladungen, isEmpty);
    bericht.zeile('OK  Umzug: neue Sitzungen, altes Gerät abgemeldet');
  });

  group('Zwei Geräte', () {
    /// Koppelt ein zweites Gerät, so wie es der Nutzer macht.
    Future<Handy> koppeln(Handy a) async {
      final koppler = await Koppler.beginnen(spion.adresse, spion.code);
      final kommt = koppler.warten();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await a.verbindung.koppeln(koppler.passwort), isTrue);
      final da = await kommt;
      final krypto = Krypto.laden(Tresor.imSpeicher(da.eintraege))!;
      final pc = await Handy.starten(da.konto, krypto);
      addTearDown(pc.verbindung.beenden);
      expect(krypto.istZweites, isTrue);
      expect(pc.code, a.code);
      await warte(() => a.verbindung.anderesDa && pc.verbindung.anderesDa);
      return pc;
    }

    /// Bis alles Verschickte überall verarbeitet ist.
    Future<void> ruhe() => Future<void>.delayed(const Duration(seconds: 1));

    bool enthaeltGeheimes() {
      final alles = spion.mitschnitt.toString();
      return alles.contains('GEHEIM') ||
          [
            for (final m in RegExp(r'"(?:inhalt|daten)": ?"([^"]+)"').allMatches(alles))
              base64Decode(m[1]!),
          ].any((b) => enthaelt(b, utf8.encode('GEHEIM')));
    }

    test('Alte und neue Nachrichten stehen auf beiden, der Spion sieht nichts',
        () async {
      final (a, b) = await zweiFreunde();
      await a.verbindung.nachrichtSenden(b.code, 'GEHEIM alt 1');
      await warte(() => b.chatMit(a).length == 1);
      await b.verbindung.nachrichtSenden(a.code, 'GEHEIM alt 2');
      await warte(() => a.chatMit(b).length == 2);
      await a.verbindung.fristSetzen(b.code, Frist.stunden4);
      final pc = await koppeln(a);
      await warte(() => pc.chatMit(b).length == 2);
      expect(pc.chatMit(b), ['GEHEIM alt 1', 'GEHEIM alt 2']);
      expect(pc.verbindung.chat(b.code).map((n) => n.eigene), [true, false]);
      expect(pc.verbindung.fristFuer(b.code), Frist.stunden4);
      expect(pc.verbindung.sicherheitsnummer(b.code),
          a.verbindung.sicherheitsnummer(b.code));
      await warte(() => b.krypto.sitzungDa('${a.code}/2'));

      // Vom Freund an beide, und von beiden an den Freund.
      expect(await b.verbindung.nachrichtSenden(a.code, 'GEHEIM an beide'), isNull);
      expect(await pc.verbindung.nachrichtSenden(b.code, 'GEHEIM vom PC'), isNull);
      expect(await a.verbindung.nachrichtSenden(b.code, 'GEHEIM vom Handy'), isNull);
      for (final h in [a, pc]) {
        await warte(() => h.chatMit(b).length == 5);
        expect(h.chatMit(b).toSet(), {
          'GEHEIM alt 1', 'GEHEIM alt 2', 'GEHEIM an beide', 'GEHEIM vom PC',
          'GEHEIM vom Handy', //
        });
        // Auch die Haken stimmen überall.
        await warte(() => h.verbindung
            .chat(b.code)
            .where((n) => n.eigene)
            .every((n) => n.stand == Stand.zugestellt));
      }
      await warte(() => b.chatMit(a).length == 5);
      await ruhe();
      expect(b.chatMit(a), hasLength(5)); // nichts doppelt
      expect(enthaeltGeheimes(), isFalse);
      expect(
        enthaelt(File('${ordner.path}/test.db').readAsBytesSync(),
            utf8.encode('GEHEIM')),
        isFalse,
      );
      bericht.zeile('OK  Zwei Geräte: gleicher Chat, der Spion sieht nichts');
    });

    test('Gelesen am Handy heißt gelesen am PC, und die Frist gilt für beide',
        () async {
      final (a, b) = await zweiFreunde();
      final pc = await koppeln(a);
      await warte(() => b.krypto.sitzungDa('${a.code}/2'));
      await b.verbindung.nachrichtSenden(a.code, 'normal');
      await b.verbindung.fristSetzen(a.code, Frist.nachLesen);
      await b.verbindung.nachrichtSenden(a.code, 'nach dem Lesen');
      await warte(() => pc.verbindung.ungelesen(b.code) == 2);
      await warte(() => a.verbindung.ungelesen(b.code) == 2);
      final kurz = pc.verbindung.chat(b.code).last;
      a.verbindung.chatGeoeffnet(b.code);
      for (final n in a.verbindung.chat(b.code)) {
        a.verbindung.angezeigt(b.code, n.id);
      }
      await warte(() => pc.verbindung.ungelesen(b.code) == 0);
      expect(pc.verbindung.nachricht(b.code, kurz.id)!.ablauf.isBefore(kurz.ablauf),
          isTrue); // Der Countdown läuft auch dort.
      await warte(() => b.chatMit(a).length == 1); // beim Absender schon weg

      // Am PC geschrieben, am Handy die Frist geändert.
      await pc.verbindung.nachrichtSenden(b.code, 'vom PC');
      await warte(() => a.chatMit(b).contains('vom PC'));
      await warte(() => b.chatMit(a).contains('vom PC'));
      final n = a.verbindung.chat(b.code).firstWhere((n) => n.text == 'vom PC');
      expect(n.eigene, isTrue);
      expect(await a.verbindung.fristAendern(b.code, {n.id}, Frist.stunde1), isNull);
      for (final (h, chat) in [(a, b.code), (pc, b.code), (b, a.code)]) {
        await warte(() =>
            h.verbindung.rest(h.verbindung.nachricht(chat, n.id)!) <=
            const Duration(hours: 1));
      }
      bericht.zeile('OK  Zwei Geräte: Gelesen und Löschfristen gelten für beide');
    });

    test('Bild: vom PC, vom Freund und schon vorhandene', () async {
      final (a, b) = await zweiFreunde();
      final bild = grossesBild(Tresor.zufall(200 * 1000));
      Nachricht? mitBild(Handy h, String chat, String text) => h.verbindung
          .chat(chat)
          .where((n) => n.text == text && (n.anhang?.da ?? false))
          .firstOrNull;
      await b.verbindung.bildSenden(a.code, 'alt', bild);
      await warte(() => mitBild(a, b.code, 'alt') != null);
      final pc = await koppeln(a);
      await warte(() => mitBild(pc, b.code, 'alt') != null);
      await warte(() => b.krypto.sitzungDa('${a.code}/2'));
      await b.verbindung.bildSenden(a.code, 'neu', bild);
      await pc.verbindung.bildSenden(b.code, 'vom PC', bild);
      await warte(() => mitBild(b, a.code, 'vom PC') != null);
      for (final h in [a, pc]) {
        for (final text in ['alt', 'neu', 'vom PC']) {
          await warte(() => mitBild(h, b.code, text) != null);
          final n = mitBild(h, b.code, text)!;
          expect(await h.verbindung.bildLesen(b.code, n), bild.bytes);
        }
      }
      // Am Handy angesehen: am PC sofort weg.
      final n = mitBild(a, b.code, 'neu')!;
      expect(await a.verbindung.bildAngesehen(b.code, n.id), isTrue);
      await warte(() => pc.verbindung.nachricht(b.code, n.id) == null);
      await warte(() => Directory('${ordner.path}/dateien').listSync().isEmpty);
      bericht.zeile('OK  Zwei Geräte: Bilder kommen überall an, Server ist leer');
    });

    // So war es: erst alles von mir, dann alles vom Freund. Und was ich am Handy
    // schon gelesen hatte, war am PC wieder neu, sogar Bilder.
    test('PC war aus: Reihenfolge stimmt, Gelesenes bleibt gelesen', () async {
      final (a, b) = await zweiFreunde();
      final pc = await koppeln(a);
      await warte(() => b.krypto.sitzungDa('${a.code}/2'));
      pc.verbindung.stoppen();
      await ruhe(); // bis es auch der Server merkt

      Future<void> schreiben(Handy von, Handy an, String text) async {
        expect(await von.verbindung.nachrichtSenden(an.code, text), isNull);
        await warte(() => an.chatMit(von).contains(text));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      for (var i = 1; i <= 3; i++) {
        await schreiben(b, a, 'Freund $i');
        await schreiben(a, b, 'ich $i');
      }
      final bild = grossesBild(Tresor.zufall(200 * 1000));
      await b.verbindung.bildSenden(a.code, 'Bild', bild);
      await warte(() => a.verbindung.chat(b.code).last.anhang?.da ?? false);
      await b.verbindung.fristSetzen(a.code, Frist.nachLesen);
      await schreiben(b, a, 'nach dem Lesen');

      // Am Handy alles gelesen und das Bild angesehen.
      final texte = a.verbindung.chat(b.code).where((n) => n.anhang == null).toList();
      final foto = a.verbindung.chat(b.code).singleWhere((n) => n.anhang != null);
      a.verbindung.chatGeoeffnet(b.code);
      for (final n in texte) {
        if (!n.eigene) a.verbindung.angezeigt(b.code, n.id);
      }
      await warte(() => texte.every(
          (n) => n.eigene || (a.verbindung.nachricht(b.code, n.id)?.gesehen ?? true)));
      expect(await a.verbindung.bildAngesehen(b.code, foto.id), isTrue);
      await b.verbindung.fristSetzen(a.code, Frist.stunden24);
      await schreiben(b, a, 'noch neu');

      pc.verbindung.starten(pc.konto, pc.krypto);
      await warte(() => pc.chatMit(b).contains('noch neu'));
      await ruhe();
      const reihe = [
        'Freund 1', 'ich 1', 'Freund 2', 'ich 2', 'Freund 3', 'ich 3', //
        'nach dem Lesen', 'noch neu',
      ];
      expect(pc.chatMit(b), reihe);
      final liste = pc.verbindung.chat(b.code);
      expect([for (final n in liste) if (!n.eigene && !n.gesehen) n.text], ['noch neu']);
      // Der Countdown läuft, seit ich es am Handy gelesen habe.
      final kurz = liste.firstWhere((n) => n.nachLesen);
      expect(pc.verbindung.rest(kurz), lessThanOrEqualTo(Frist.nachlesezeit));
      await warte(() => Directory('${ordner.path}/dateien').listSync().isEmpty);

      // Auch nach einem Neustart.
      final nachher = Postfach(pc.krypto);
      expect([for (final n in nachher.chat(b.code)) n.text], reihe);
      bericht.zeile('OK  Zwei Geräte: PC war aus, Reihenfolge und Gelesenes stimmen');
    });

    test('Beide Freunde haben zwei Geräte', () async {
      final (a, b) = await zweiFreunde();
      final pcA = await koppeln(a);
      final pcB = await koppeln(b);
      await warte(() => pcA.krypto.sitzungDa('${b.code}/2') &&
          pcB.krypto.sitzungDa('${a.code}/2'));
      var zahl = 0;
      for (final (h, an) in [(pcA, b), (pcB, a), (a, b), (b, a)]) {
        expect(await h.verbindung.nachrichtSenden(an.code, 'Nr. ${++zahl}'), isNull);
        for (final (g, chat) in [(a, b), (pcA, b), (b, a), (pcB, a)]) {
          await warte(() => g.chatMit(chat).length == zahl);
        }
      }
    });

    test('Gruppe: Chef am PC, Änderungen von beiden, Auflösen', () async {
      final a = await handy('Anna');
      final b = await handy('Ben');
      final c = await handy('Clara');
      await befreunden(a, b);
      await befreunden(a, c);
      final pc = await koppeln(a);
      await warte(() => pc.verbindung.kontakte.length == 2);
      await pc.verbindung.gruppeAnlegen('Am PC', [pc.verbindung.kontakt(b.code)!]);
      final id = pc.verbindung.gruppen.single.id;
      await warte(() => a.verbindung.gruppe(id)?.beigetreten ?? false);
      await warte(() => b.verbindung.einladungen.isNotEmpty);
      await b.verbindung.gruppeBeitreten(id);
      for (final h in [a, pc]) {
        await warte(() => h.verbindung.gruppe(id)!.empfaenger(a.code).length == 1);
      }
      await b.verbindung.nachrichtSenden(id, 'von Ben');
      await pc.verbindung.nachrichtSenden(id, 'vom PC');
      await a.verbindung.nachrichtSenden(id, 'vom Handy');
      for (final h in [a, pc, b]) {
        await warte(() => h.verbindung.chat(id).length == 3);
      }
      // Am Handy geändert: Der PC macht es nicht rückgängig.
      await a.verbindung.gruppeAendern(id,
          name: 'Am Handy', dazu: [a.verbindung.kontakt(c.code)!]);
      await warte(() => c.verbindung.einladungen.isNotEmpty);
      await c.verbindung.gruppeBeitreten(id);
      await ruhe();
      for (final h in [a, pc, b, c]) {
        expect(h.verbindung.gruppe(id)!.name, 'Am Handy');
        expect(h.verbindung.gruppe(id)!.hat(c.code), isTrue);
      }
      // Aufgelöst, während der PC aus ist: Er belebt sie nicht wieder.
      pc.verbindung.stoppen();
      await a.verbindung.gruppeVerlassen(id);
      await warte(() => b.verbindung.gruppe(id) == null);
      pc.verbindung.starten(pc.konto, pc.krypto);
      await warte(() => pc.verbindung.gruppe(id) == null);
      await ruhe();
      for (final h in [a, pc, b, c]) {
        expect(h.verbindung.gruppe(id), isNull);
        expect(h.verbindung.einladungen, isEmpty);
      }
      bericht.zeile('OK  Zwei Geräte: Gruppen bleiben auf beiden gleich');
    });

    test('Profilbild, Status, Name, Blockieren und Freigeben', () async {
      final (a, b) = await zweiFreunde();
      await a.verbindung.profilbildSetzen(rauschen(1));
      await warte(() => b.verbindung.profilbild(a.code) != null);
      final pc = await koppeln(a);
      await warte(() => pc.verbindung.profilbild(a.code) != null);
      await pc.verbindung.profilbildSetzen(rauschen(2));
      await a.verbindung.statusSetzen(const Status(Lage.abwesend));
      for (final h in [a, pc, b]) {
        await warte(() =>
            '${h.verbindung.profilbild(a.code)}' == '${rauschen(2)}');
      }
      await warte(() => pc.verbindung.meinStatus.lage == Lage.abwesend);
      await warte(() => b.verbindung.statusVon(a.code).lage == Lage.abwesend);
      expect(await pc.verbindung.nameAendern('Fabian vom PC'), isTrue);
      await warte(() => a.verbindung.meinName == 'Fabian vom PC');

      await a.verbindung.blockieren(b.code, 'Freund');
      await warte(() => pc.verbindung.istBlockiert(b.code));
      expect(pc.verbindung.freigeben(b.code), isTrue);
      for (final h in [a, pc]) {
        await warte(() => !h.verbindung.istBlockiert(b.code));
      }
      await ruhe();
      for (final h in [a, pc]) {
        expect(h.verbindung.istBlockiert(b.code), isFalse);
        expect(h.verbindung.kontakt(b.code), isNotNull);
      }
      bericht.zeile('OK  Zwei Geräte: Profil und Blockliste gleichen sich ab');
    });

    test('Anruf: Beide klingeln, der PC nimmt an', () async {
      final (a, b) = await zweiFreunde();
      final pc = await koppeln(b);
      await a.verbindung.nachrichtSenden(b.code, 'Hallo');
      await warte(() => pc.chatMit(a).length == 1);
      await a.verbindung.anrufen(b.code);
      await warte(() =>
          b.verbindung.anrufe.laufend != null && pc.verbindung.anrufe.laufend != null);
      await pc.verbindung.anrufe.annehmen();
      a.ton.mikrofon = ton(1);
      await warte(() => pc.ton.gehoert.any((t) => lautstaerke(t) > 20000));
      expect(b.verbindung.anrufe.laufend, isNull);
      expect(b.ton.gehoert, isEmpty);
      expect(b.ton.rufe, isNot(contains('starten')));
      a.verbindung.anrufe.auflegen();
      await warte(() => pc.verbindung.anrufe.laufend == null);
      expect(b.chatMit(a), ['Hallo']); // nichts verpasst
      bericht.zeile('OK  Anruf mit zwei Geräten: nur eines hört zu');
    });

    test('Abmelden: Der PC verliert alles, das Handy schreibt weiter', () async {
      final (a, b) = await zweiFreunde();
      final pc = await koppeln(a);
      await warte(() => b.krypto.sitzungDa('${a.code}/2'));
      var weg = 0;
      pc.verbindung.abgemeldet = () async => weg++;
      expect(a.verbindung.geraetAbmelden(), isTrue);
      await warte(() => weg > 0);
      await warte(() => !a.verbindung.anderesDa && !a.verbindung.zuZweit);
      await warte(() => !b.krypto.sitzungDa('${a.code}/2'));
      final vorher = spion.mitschnitt.length;
      await b.verbindung.nachrichtSenden(a.code, 'nur noch Handy');
      await a.verbindung.nachrichtSenden(b.code, 'ja');
      await warte(() => a.chatMit(b).length == 2 && b.chatMit(a).length == 2);
      expect(spion.mitschnitt.toString().substring(vorher),
          isNot(contains('"an":"${a.code}/2"')));
      // War er dabei aus, merkt er es beim nächsten Verbinden.
      weg = 0;
      pc.verbindung.starten(pc.konto, pc.krypto);
      await warte(() => weg == 1);
      // Und ein neues Gerät geht danach auch.
      final neu = await koppeln(a);
      await warte(() => neu.chatMit(b).length == 2);
      bericht.zeile('OK  Zwei Geräte: Abgemeldet heißt abgemeldet');
    });

    test('Angriffe auf das Koppeln', () async {
      final (a, b) = await zweiFreunde();
      final dieb = await Geraet.neu();
      final meldungen = <String>[];
      a.verbindung.meldungen.listen(meldungen.add);

      // Falsches Passwort: Unter der Kennung wartet niemand.
      expect(await a.verbindung.koppeln(Sicherung.neuesPasswort()), isFalse);
      expect(meldungen.last, contains('wartet nicht'));
      expect(a.verbindung.zuZweit, isFalse);

      // Der Server tauscht das Paket aus oder verändert ein Bit.
      final fremdes = Koppelung(a.konto, dieb.krypto.fuerZweites().eintraege)
          .verschliessen(Sicherung.neuesPasswort());
      for (final faelschen in <String Function(String)>[
        (_) => fremdes,
        (echt) => base64Encode(veraendert(base64Decode(echt), 40)),
        (_) => '',
      ]) {
        spion.zurApp = (p) => [
              if (p['typ'] == 'konto')
                {...p, 'inhalt': faelschen(p['inhalt'] as String)}
              else
                p,
            ];
        final koppler = await Koppler.beginnen(spion.adresse, spion.code);
        final kommt = expectLater(koppler.warten(), throwsA(isA<VerbindungsFehler>()));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await a.verbindung.koppeln(koppler.passwort);
        await kommt;
        a.verbindung.geraetAbmelden();
        await warte(() => !a.verbindung.zuZweit);
      }
      spion.zurApp = (p) => [p];
      // Kein Schlüssel und kein Passwort im Mitschnitt.
      final geheim = a.krypto.tresor.lesen('ich/schluessel')!;
      expect(spion.mitschnitt.toString(), isNot(contains(base64Encode(geheim))));

      // Der Server behauptet, es gäbe zweite Geräte, und reicht dafür die
      // Schlüssel eines Fremden heraus.
      spion.zurApp = (p) {
        if (p['typ'] == 'liste') {
          p['zweites'] = true;
          for (final k in p['kontakte'] as List) {
            (k as Map)['zweites'] = true;
          }
        }
        if (p['typ'] == 'buendel' && '${p['code']}'.endsWith('/2')) {
          return [
            {...dieb.buendel(mitEinmal: false), 'code': p['code']},
          ];
        }
        return [p];
      };
      await spion.trennen();
      await warte(() => !a.verbindung.verbunden);
      a.verbindung.neuVersuchen();
      await warte(() => a.verbindung.anderesDa);
      expect(await a.verbindung.nachrichtSenden(b.code, 'nur für dich'), isNull);
      await warte(() => b.chatMit(a).contains('nur für dich'));
      expect(a.verbindung.zuZweit, isFalse); // Das weiß a besser.
      expect(a.krypto.sitzungDa('${a.code}/2'), isFalse);
      expect(a.krypto.sitzungDa('${b.code}/2'), isFalse);
      expect(spion.mitschnitt.toString(),
          isNot(contains(RegExp(r'"typ":"nachricht","an":"[^"]*/2"'))));
      bericht.zeile('OK  Koppeln: Gefälschte Pakete und Geräte fallen auf');
    });

    test('Niemand anders kann sich als mein zweites Gerät ausgeben', () async {
      final (a, b) = await zweiFreunde();
      final pc = await koppeln(a);
      await warte(() => pc.verbindung.kontakte.isNotEmpty);
      await b.verbindung.nachrichtSenden(a.code, 'eins');
      await warte(() => pc.chatMit(b).length == 1);
      // B schickt echte, richtig verschlüsselte Befehle. Sie gelten nicht,
      // auch wenn der Server behauptet, sie kämen von meinem Handy.
      for (final alsIch in [false, true]) {
        spion.zurApp = (p) => [
              if (alsIch && p['typ'] == 'nachricht' && p['von'] == b.code)
                {...p, 'von': a.code}
              else
                p,
            ];
        for (final inhalt in <Map<String, dynamic>>[
          {'art': 'stand', 'daten': {'blockiert/${b.code}': null, 'frist/${b.code}': base64Encode(utf8.encode('stunde1'))}},
          {'art': 'kopie', 'chat': b.code, 'an': [b.code], 'inhalt': {
            'art': 'text', 'id': 'A' * 16, 'text': 'untergeschoben', 'frist': 60,
            'zeit': DateTime.now().millisecondsSinceEpoch, 'nachLesen': false,
          }},
          {'art': 'gesehen', 'chat': b.code, 'ids': [pc.verbindung.chat(b.code).first.id]},
          {'art': 'stand_bitte'},
        ]) {
          final post = Postfach(b.krypto);
          for (final u in await post.stillSchicken(a.code, a.code, inhalt)) {
            b.verbindung.schickenRoh(post.paket(u));
          }
        }
        await ruhe();
        for (final h in [a, pc]) {
          expect(h.verbindung.chat(b.code).where((n) => n.eigene), isEmpty);
          expect(h.verbindung.fristFuer(b.code), Frist.stunden24);
          expect(h.verbindung.ungelesen(b.code), 1);
        }
      }
      bericht.zeile('OK  Zwei Geräte: Freunde und Server können nichts befehlen');
    });

    test('Alte App beim Freund: Vom PC geht es noch nicht, vom Handy schon',
        () async {
      final (a, b) = await zweiFreunde();
      final pc = await koppeln(a);
      spion.zurApp = (p) {
        for (final k in (p['kontakte'] as List?) ?? const []) {
          (k as Map)['versteht'] = false;
        }
        return [p];
      };
      await spion.trennen();
      await warte(() => !pc.verbindung.verbunden && !a.verbindung.verbunden);
      pc.verbindung.neuVersuchen();
      a.verbindung.neuVersuchen();
      await warte(() => pc.verbindung.anderesDa &&
          pc.verbindung.verbunden && a.verbindung.verbunden);
      await ruhe();
      expect(await pc.verbindung.nachrichtSenden(b.code, 'x'), contains('neueste'));
      expect(await a.verbindung.nachrichtSenden(b.code, 'y'), isNull);
      await warte(() => pc.chatMit(b).contains('y'));
    });
  });

  group('Anrufe', () {
    /// Zwei, die miteinander sprechen.
    Future<(Handy, Handy)> gespraech() async {
      final (a, b) = await zweiFreunde();
      await a.verbindung.anrufen(b.code);
      await warte(() => a.verbindung.anrufe.laufend?.stand == AnrufStand.klingeltDort);
      expect(b.ton.rufe, ['klingeln laut']);
      await b.verbindung.anrufe.annehmen();
      await warte(() => [a, b].every(
          (h) => h.verbindung.anrufe.laufend?.stand == AnrufStand.spricht));
      return (a, b);
    }

    test('Der Spion sieht nur gleich große Pakete im selben Takt', () async {
      final (a, b) = await gespraech();
      Future<int> eineSekunde() async {
        spion.ton.clear();
        await Future<void>.delayed(const Duration(seconds: 1));
        for (final (_, p) in spion.ton) {
          expect(p, hasLength(348));
        }
        expect({for (final (leitung, _) in spion.ton) leitung}, hasLength(2));
        return spion.ton.length;
      }

      final still = await eineSekunde();
      a.ton.mikrofon = ton(1);
      await warte(() => b.ton.gehoert.any((t) => lautstaerke(t) > 20000));
      expect(a.ton.gehoert.any((t) => lautstaerke(t) > 100), isFalse);
      final laut = await eineSekunde();
      a.verbindung.anrufe.stummSetzen(true);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      b.ton.gehoert.clear();
      final stumm = await eineSekunde();
      // Stumm heißt wirklich stumm, aber die Pakete laufen weiter.
      expect(b.ton.gehoert.every((t) => lautstaerke(t) < 100), isTrue);
      expect(b.ton.gehoert.length, greaterThan(10));
      for (final anzahl in [still, laut, stumm]) {
        expect(anzahl, inInclusiveRange(30, 60)); // 2 mal 25 in der Sekunde
      }

      // Die Leitung für den Ton nennt weder Namen noch Codes.
      final zeilen = spion.mitschnitt.toString().split('\n');
      final anmeldungen =
          zeilen.where((z) => z.contains('"typ":"gespraech"')).toList();
      expect(anmeldungen, hasLength(2));
      for (final z in anmeldungen) {
        final paket = jsonDecode(z.substring(7)) as Map<String, dynamic>;
        expect(paket.keys, unorderedEquals(['typ', 'id', 'seite', 'karte']));
        expect(z, isNot(contains('FUX')));
      }
      expect(zeilen.join(), isNot(contains('anruf"'))); // nur die Karten
      expect(zeilen.join(), isNot(contains('klingelt')));
      final raum = (jsonDecode(anmeldungen[0].substring(7)) as Map)['id'] as String;
      final db = File('${ordner.path}/test.db').readAsBytesSync();
      expect(enthaelt(db, utf8.encode(raum)), isFalse);

      b.verbindung.anrufe.auflegen();
      await warte(() => a.verbindung.anrufe.laufend == null);
      expect(a.ton.an || b.ton.an, isFalse);
      spion.ton.clear();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(spion.ton, isEmpty);
      expect(a.chatMit(b) + b.chatMit(a), isEmpty);
      bericht.zeile('OK  Anruf: still $still, laut $laut, stumm $stumm Pakete in '
          'der Sekunde, alle 348 Bytes');
    });

    test('Der Spion fälscht, verdoppelt, vertauscht und spiegelt den Ton', () async {
      final (a, b) = await gespraech();
      a.ton.mikrofon = ton(1);
      await warte(() => b.ton.gehoert.any((t) => lautstaerke(t) > 20000));
      final zufall = Uint8List.fromList(List.generate(348, (i) => i * 7 % 256));
      // Nur Falsches: Niemand hört etwas.
      var alt = spion.ton.last.$2;
      for (final (name, falsch) in <(String, List<Uint8List> Function(Uint8List))>[
        ('verändert', (p) => [Uint8List.fromList(p)..[200] ^= 1]),
        ('Nummer erhöht', (p) => [Uint8List.fromList(p)..[7] ^= 0x80]),
        ('Müll', (p) => [zufall, Uint8List(348), Uint8List(0), Uint8List(9000)]),
        ('altes', (p) => [alt]),
      ]) {
        spion.tonZurApp = falsch;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        a.ton.gehoert.clear();
        b.ton.gehoert.clear();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(a.ton.gehoert.length + b.ton.gehoert.length, 0, reason: name);
      }
      // Alles doppelt, dazu Altes: Es ist trotzdem jedes nur einmal zu hören.
      spion.tonZurApp = (p) {
        final vorher = alt;
        alt = p;
        return [p, p, vorher];
      };
      spion.ton.clear();
      b.ton.gehoert.clear();
      a.ton.gehoert.clear();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(b.ton.gehoert.length + a.ton.gehoert.length,
          inInclusiveRange(20, spion.ton.length + 4));
      a.verbindung.anrufe.auflegen();
      await warte(() => b.verbindung.anrufe.laufend == null);
      bericht.zeile('OK  Gefälschter Ton ist nicht zu hören');
    });

    test('Kurz ohne Netz: Das Gespräch geht von selbst weiter', () async {
      final (a, b) = await gespraech();
      await spion.trennen();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      a.ton.gehoert.clear();
      b.ton.gehoert.clear();
      a.ton.mikrofon = ton(1);
      await warte(() =>
          a.ton.gehoert.length > 10 &&
          b.ton.gehoert.any((t) => lautstaerke(t) > 20000));
      expect(b.verbindung.anrufe.laufend?.stand, AnrufStand.spricht);
      a.verbindung.anrufe.auflegen();
      await warte(() => b.verbindung.anrufe.laufend == null);
    });

    test('Offline angerufen: Später steht „Verpasster Anruf“ im Chat', () async {
      final (a, b) = await zweiFreunde();
      b.verbindung.stoppen();
      await a.verbindung.anrufen(b.code);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(a.verbindung.anrufe.laufend!.stand, AnrufStand.waehlt);
      a.verbindung.anrufe.auflegen();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      b.verbindung.starten(b.konto, b.krypto);
      await warte(() => b.chatMit(a).isNotEmpty);
      expect(b.chatMit(a).single,
          matches(RegExp(r'^\[Verpasster Anruf um \d\d:\d\d Uhr\]$')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(b.verbindung.anrufe.laufend, isNull); // klingelt nicht mehr
      expect(a.chatMit(b), isEmpty);
    });

    test('Blockiert: Bei mir klingelt es nicht', () async {
      final (a, b) = await zweiFreunde();
      await b.verbindung.blockieren(a.code, 'Fabian');
      await a.verbindung.anrufen(b.code);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(b.ton.rufe, isEmpty);
      expect(b.verbindung.anrufe.laufend, isNull);
      a.verbindung.anrufe.auflegen();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(b.chatMit(a), isEmpty);
    });

    test('Während des Gesprächs blockiert: Es ist sofort zu Ende', () async {
      final (a, b) = await gespraech();
      await b.verbindung.blockieren(a.code, 'Fabian');
      expect(b.ton.an, isFalse);
      expect(b.verbindung.anrufe.laufend, isNull);
      a.verbindung.anrufe.auflegen();
    });
  });

  test('TikTok-Kurzlink: Nur der saubere Link verlässt das Gerät', () async {
    final (a, b) = await zweiFreunde();
    const sauber = 'https://www.tiktok.com/@scout2015/video/6718335390845095173';
    a.verbindung.aufloesen =
        (text) async => text.replaceFirst('https://vm.tiktok.com/ZM8GEHEIM/', '$sauber?_t=GEHEIM');
    await a.verbindung.nachrichtSenden(b.code, 'Schau https://vm.tiktok.com/ZM8GEHEIM/');
    await warte(() => b.chatMit(a).isNotEmpty);
    expect(b.chatMit(a), ['Schau $sauber']);
    // TikTok antwortet nicht: Die Nachricht kommt trotzdem an, mit Hinweis.
    final meldungen = <String>[];
    a.verbindung.meldungen.listen(meldungen.add);
    a.verbindung.aufloesen = (text) async => text;
    await a.verbindung.nachrichtSenden(b.code, 'https://vm.tiktok.com/ZM8PAbcdA/');
    await warte(() => b.chatMit(a).length == 2);
    expect(meldungen.single, contains('TikTok'));
  });

  test('Verlorene Sitzung heilt sich von selbst', () async {
    final (a, b) = await zweiFreunde();
    await a.verbindung.nachrichtSenden(b.code, 'eins');
    await warte(() => b.chatMit(a).length == 1);
    await b.verbindung.nachrichtSenden(a.code, 'zwei');
    await warte(() => a.chatMit(b).length == 2);
    // B verliert die Sitzung, A weiß nichts davon.
    await b.krypto.kontaktVergessen(a.code);
    await b.krypto.kontaktMerken(a.code, a.krypto.identitaet);
    await a.verbindung.nachrichtSenden(b.code, 'geht verloren');
    await warte(() => b.chatMit(a).last.startsWith('['));
    await Future<void>.delayed(const Duration(seconds: 1));
    await a.verbindung.nachrichtSenden(b.code, 'klappt wieder');
    await warte(() => b.chatMit(a).last == 'klappt wieder');
    bericht.zeile('OK  Verlorene Sitzung wird automatisch neu aufgebaut');
  });

  test('Fremder Server: Die App sendet kein einziges Byte', () async {
    final krypto = await Krypto.neu(Tresor.imSpeicher());
    final varianten = {
      'eigenes Zertifikat': fremd.kontext(),
      // Er schickt das echte Zertifikat einfach mit. Das ist ein bekannter
      // Trick gegen Apps, die nicht genau hinschauen.
      'echtes Zertifikat angehängt': fremd.kontext(dahinter: echt.pem),
    };
    for (final MapEntry(key: name, value: kontext) in varianten.entries) {
      final dieb = await Spion.starten(echt, alsFremder: kontext);
      addTearDown(dieb.stoppen);
      await expectLater(
        Verbindung.registrieren(
          dieb.adresse, echt.code, 'EIN-AAAA-BBBB-CCCC-DDDD', 'Fabian', krypto),
        throwsA(isA<FremderServer>()),
      );
      // Und auch nicht, wenn das Konto schon besteht.
      await expectLater(
        Leitung.oeffnen(dieb.adresse, Leitung.fingerabdruck(echt.der)),
        throwsA(isA<FremderServer>()),
      );
      final konto = Konto(
        name: 'Fabian',
        code: krypto.code,
        geheim: 'GEHEIM',
        adresse: dieb.adresse,
        serverCode: echt.code,
        fingerabdruck: Leitung.fingerabdruck(echt.der),
      );
      final v = Verbindung()..starten(konto, krypto);
      await warte(() => v.fremderServer);
      expect(v.verbunden, isFalse);
      v.beenden();
      expect(dieb.mitschnitt.toString(), isEmpty);
      bericht.zeile('OK  Fremder Server ($name): nichts gesendet');
    }
  });

  test('Echter Server, aber ein Zeichen im Server-Code falsch', () async {
    final uri = Uri.parse('wss://127.0.0.1:$serverPort');
    final ende = echt.code.endsWith('A') ? 'B' : 'A';
    final falsch = echt.code.substring(0, echt.code.length - 1) + ende;
    await expectLater(
      Leitung.pruefen(uri, falsch),
      throwsA(isA<FremderServer>()),
    );
    expect(await Leitung.pruefen(uri, echt.code),
        Leitung.fingerabdruck(echt.der));
    bericht.zeile('OK  Ein falsches Zeichen im Server-Code fällt auf');
  });

  test('Ohne TLS gibt es keine Verbindung', () async {
    final offen = await HttpServer.bind('127.0.0.1', 0);
    final gelesen = StringBuffer();
    offen.listen((a) => gelesen.write(a.uri), onError: (Object _) {});
    addTearDown(() => offen.close(force: true));
    await expectLater(
      Leitung.pruefen(Uri.parse('wss://127.0.0.1:${offen.port}'), echt.code),
      throwsA(isA<VerbindungsFehler>()),
    );
    expect(gelesen.toString(), isEmpty);

    // Klartext bekommt vom Server keine Antwort.
    final klar = await Socket.connect('127.0.0.1', serverPort);
    klar.write('GET / HTTP/1.1\r\nHost: x\r\n\r\n');
    final antwort = await klar
        .fold<List<int>>([], (alles, teil) => alles..addAll(teil))
        .timeout(const Duration(seconds: 15))
        .catchError((Object _) => <int>[]);
    klar.destroy();
    expect(String.fromCharCodes(antwort), isNot(contains('HTTP')));
    bericht.zeile('OK  Ohne TLS: keine Verbindung, keine Antwort');
  });

  test('Altes Konto ohne Server-Code verbindet sich nicht', () async {
    final krypto = await Krypto.neu(Tresor.imSpeicher());
    final konto = Konto.ausJson({
      'name': 'Alt',
      'code': krypto.code,
      'geheim': 'x',
      'adresse': 'ws://127.0.0.1:${spion.adresse.port}',
    });
    expect(konto.adresse.scheme, 'wss');
    final v = Verbindung()..starten(konto, krypto);
    addTearDown(v.beenden);
    expect(v.serverCodeFehlt, isTrue);
    v.neuVersuchen();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(v.verbunden, isFalse);
    expect(spion.mitschnitt.toString(), isEmpty);
  });

  test('Der Testfuchs schreibt verschlüsselt mit', () async {
    final ausgabe = StringBuffer();
    final fuchs = await Process.start(
      'dart',
      ['run', 'bin/testfuchs.dart'],
      runInShell: true,
      environment: {
        'FUCHSBAU_PORT': '$serverPort',
        'FUCHSBAU_TLS': '${ordner.path}/tls',
        'FUCHSBAU_TESTFUCHS': '${ordner.path}/fuchs',
        'FUCHSBAU_DB': '${ordner.path}/test.db',
      },
    );
    fuchs.stdout.transform(utf8.decoder).listen(ausgabe.write);
    fuchs.stderr.transform(utf8.decoder).listen(ausgabe.write);
    try {
      for (var i = 0; i < 900 && !ausgabe.toString().contains('beendet das'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final code = RegExp(r'FUX(-\w{4}){4}').stringMatch(ausgabe.toString())!;
      final a = await Handy.neu('Fabian', spion);
      addTearDown(a.verbindung.beenden);
      a.verbindung.anfrageSenden(code);
      await warte(() => a.verbindung.kontakt(code)?.online ?? false);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await a.verbindung.nachrichtSenden(code, 'Hallo Fuchs'), isNull);
      await warte(() => ausgabe.toString().contains('Fabian: Hallo Fuchs'));
      fuchs.stdin.writeln('Hallo Fabian');
      await fuchs.stdin.flush();
      await warte(() => a.verbindung.chat(code).any((n) => n.text == 'Hallo Fabian'));
      // Auch in einer Gruppe.
      await a.verbindung.gruppeAnlegen('Rudel', a.verbindung.kontakte);
      final id = a.verbindung.gruppen.single.id;
      await warte(() =>
          a.verbindung.gruppe(id)!.mitglied(code)!.dabei == Dabei.ja);
      expect(await a.verbindung.nachrichtSenden(id, 'Hallo Rudel'), isNull);
      await warte(() =>
          ausgabe.toString().contains('Fabian in „Rudel“: Hallo Rudel'));
      fuchs.stdin.writeln('Wuff');
      await fuchs.stdin.flush();
      await warte(() => a.verbindung.chat(id).any((n) => n.text == 'Wuff'));
      bericht.zeile('OK  Testfuchs: Nachricht hin und Antwort zurück');
    } catch (_) {
      bericht.zeile('!!  Ausgabe des Testfuchses:\n$ausgabe');
      rethrow;
    } finally {
      fuchs.stdin.writeln('ende');
      await fuchs.stdin.flush();
      await fuchs.exitCode.timeout(const Duration(seconds: 20));
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

/// Gibt sich als Video aus, ist aber nur Zufall.
class _Rauschen implements SauberesVideo {
  _Rauschen(int laenge, this._echt) : _bytes = Tresor.zufall(laenge);
  final Uint8List _bytes;
  final SauberesVideo _echt;

  @override
  int get laenge => _bytes.length;
  @override
  int get breite => _echt.breite;
  @override
  int get hoehe => _echt.hoehe;
  @override
  Duration get dauer => _echt.dauer;
  @override
  Future<Uint8List> lesen(int ab, int anzahl) async =>
      Uint8List.sublistView(_bytes, ab, ab + anzahl);
  @override
  Future<void> schliessen() => _echt.schliessen();

  @override
  dynamic noSuchMethod(Invocation aufruf) => super.noSuchMethod(aufruf);
}
