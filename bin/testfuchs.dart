// Ein Chat-Partner für die Eingabeaufforderung. Er benutzt dieselbe
// Verschlüsselung wie die App und nimmt jede Kontaktanfrage und jede
// Einladung in eine Gruppe an.
//
// Seine Schlüssel liegen in server/testfuchs/ einfach so auf der
// Festplatte. Für einen Testfuchs ist das in Ordnung, für echte Chats nicht.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fuchsbau_messenger/code.dart';
import 'package:fuchsbau_messenger/gruppenpflege.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/leitung.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/postfach.dart';
import 'package:fuchsbau_messenger/ton.dart';
import 'package:libsignal/libsignal.dart';

// Die Umgebungs-Werte benutzen nur die automatischen Tests.
final adresse =
    Uri.parse('wss://127.0.0.1:${Platform.environment['FUCHSBAU_PORT'] ?? 8765}');
final tlsOrdner = Platform.environment['FUCHSBAU_TLS'] ?? 'server/tls';
final ordnerName = Platform.environment['FUCHSBAU_TESTFUCHS'] ?? 'server/testfuchs';

/// Auch die Einladung holt er sich direkt beim Server-Programm.
Future<String> einladung() async {
  final ergebnis = await Process.run(
    Platform.isWindows ? r'server\.venv\Scripts\python.exe' : 'server/.venv/bin/python',
    ['server/messenger_server.py', '--einladung'],
  );
  return RegExp(r'EIN(-\w{4}){4}').stringMatch('${ergebnis.stdout}') ?? '';
}

/// Der Testfuchs läuft auf demselben PC wie der Server und liest dessen
/// Zertifikat direkt aus der Datei. Die App braucht dafür den Server-Code.
String serverFingerabdruck() {
  final pem = File('$tlsOrdner/zertifikat.pem').readAsLinesSync();
  final base64 = pem.where((zeile) => !zeile.startsWith('-----')).join();
  return Leitung.fingerabdruck(base64Decode(base64));
}

Future<void> main() async {
  if (!File('$tlsOrdner/zertifikat.pem').existsSync()) {
    stdout.writeln('Starte zuerst server_starten.bat.');
    return;
  }
  await LibSignal.init();
  final fingerabdruck = serverFingerabdruck();
  final ordner = Directory(ordnerName)..createSync(recursive: true);
  final schluesselDatei = File('${ordner.path}/schluessel.txt');
  final geheimDatei = File('${ordner.path}/geheim.txt');
  if (!schluesselDatei.existsSync()) {
    schluesselDatei.writeAsStringSync(base64Encode(Tresor.zufall(32)));
  }
  final tresor = await Tresor.oeffnen(
    File('${ordner.path}/tresor.bin'),
    base64Decode(schluesselDatei.readAsStringSync()),
  );
  final krypto = Krypto.laden(tresor) ?? await Krypto.neu(tresor);

  try {
    if (!geheimDatei.existsSync()) {
      final geheim = base64UrlEncode(Tresor.zufall(32));
      final neu = await Leitung.oeffnen(adresse, fingerabdruck);
      neu.add(jsonEncode({
        'typ': 'registrieren',
        'einladung': await einladung(),
        'name': 'Testfuchs',
        'geheim': geheim,
        'identitaet': base64Encode(krypto.identitaet),
        'reg_id': krypto.regId,
      }));
      final antwort = jsonDecode(await neu.first as String) as Map;
      if (antwort['typ'] != 'konto') {
        stdout.writeln(antwort['text']);
        await stdout.flush();
        exit(1); // return reicht nicht: libsignal hält das Programm offen.
      }
      geheimDatei.writeAsStringSync(geheim);
    }
    final socket = await Leitung.oeffnen(adresse, fingerabdruck);
    await Testfuchs(krypto, socket, ordner).laufen(geheimDatei.readAsStringSync());
  } on VerbindungsFehler catch (fehler) {
    stdout.writeln(fehler.text);
  }
  exit(0);
}

class Testfuchs {
  Testfuchs(this.krypto, this.socket, this.ordner) : postfach = Postfach(krypto);
  final Krypto krypto;
  final Postfach postfach;
  final WebSocket socket;
  final Directory ordner;
  final namen = <String, String>{};
  Set<String> zweite = {}; // Kontakte mit zwei Geräten
  final buendel = <String, Completer<Map<String, dynamic>>>{};
  String? partner; // Code eines Kontakts oder Nummer einer Gruppe

  late final pflege = Gruppenpflege(
    postfach,
    senden: (paket) {
      senden(paket);
      return true;
    },
    schicken: (an, gruppe, inhalt) => unawaited(
      schreiben([an], (_) => postfach.stillSchicken(gruppe, an, inhalt)),
    ),
    melden: (text) => stdout.writeln('  * $text'),
    warten: () async {},
  );

  void senden(Map<String, dynamic> paket) => socket.add(jsonEncode(paket));

  void kopf() {
    stdout.writeln('\nMein Code:  ${krypto.code}\n');
    stdout.writeln('Gib diesen Code in der App ein. Danach kannst du hier schreiben.');
    stdout.writeln('  /neu FUX-...   schickt selbst eine Anfrage');
    stdout.writeln('  ende           beendet das Programm\n');
  }

  // Bilder und Ton kann ein Textfenster nicht wiedergeben.
  String zeile(Nachricht n) => switch (n.anhang) {
        null => n.text,
        final Bild b => '[Bild ${b.breite} x ${b.hoehe}] ${n.text}'.trim(),
        final Videodatei v =>
          '[Video ${v.dauer.inSeconds} Sekunden] ${n.text}'.trim(),
        Sticker() => '[Sticker]',
        final Dokument d => '[Dokument ${d.name}]',
        final Aufnahme a =>
          '[Sprachnachricht ${Ton.text(Ton.dauer(a.groesse))}]',
      };

  String absender(String chat, Nachricht n) {
    final gruppe = postfach.gruppen[chat];
    if (gruppe == null) return namen[chat] ?? '?';
    final name = namen[n.von] ?? gruppe.mitglied(n.von!)?.name;
    return '$name in „${gruppe.name}“';
  }

  String ziel(String chat) => namen[chat] ?? postfach.gruppen[chat]?.name ?? '?';

  /// Leert das Fenster und schreibt nur hin, was noch nicht gelöscht ist.
  /// Sonst bliebe Gelöschtes als alter Text im Fenster stehen.
  void neuZeichnen() {
    if (!stdout.hasTerminal || !stdout.supportsAnsiEscapes) return;
    stdout.write('\x1B[2J\x1B[3J\x1B[H'); // Fenster, Verlauf, nach oben
    kopf();
    for (final chat in [
      ...namen.keys,
      for (final g in postfach.gruppen.alle) g.id,
    ]) {
      for (final n in postfach.chat(chat)) {
        final wer = n.eigene ? 'Ich an ${ziel(chat)}' : absender(chat, n);
        stdout.writeln('$wer: ${zeile(n)}');
      }
    }
  }

  Future<void> laufen(String geheim) async {
    senden({'typ': 'anmelden', 'code': krypto.code, 'geheim': geheim, 'zweite': true});
    kopf();

    final eingabe = stdin
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(tippen);
    // Auch der Testfuchs löscht pünktlich, auch aus dem Fenster.
    final putzer = Timer.periodic(
      const Duration(seconds: 1),
      (_) async {
        if (await postfach.aufraeumen()) neuZeichnen();
      },
    );
    await for (final roh in socket) {
      try {
        await empfangen(jsonDecode(roh as String) as Map<String, dynamic>);
      } on KryptoFehler catch (fehler) {
        stdout.writeln('  * ${fehler.text}');
      }
    }
    putzer.cancel();
    pflege.zuruecksetzen();
    await eingabe.cancel();
    stdout.writeln('  * Verbindung beendet.');
  }

  Future<void> empfangen(Map<String, dynamic> p) async {
    switch (p['typ']) {
      case 'liste':
        namen.clear();
        for (final k in (p['kontakte'] as List).cast<Map<String, dynamic>>()) {
          final code = k['code'] as String;
          final echt = await krypto.kontaktMerken(
            code,
            base64Decode(k['identitaet'] as String),
          );
          if (echt) namen[code] = k['name'] as String;
        }
        zweite = {
          for (final k in (p['kontakte'] as List).cast<Map<String, dynamic>>())
            if (k['zweites'] == true) k['code'] as String,
        };
        await pflege.liste(p['gruppen'] as List);
        if (!namen.containsKey(partner) && postfach.gruppen[partner ?? ''] == null) {
          partner = namen.keys.firstOrNull;
          if (partner != null) stdout.writeln('  * Du schreibst mit ${namen[partner]}');
        }
        for (final a in (p['anfragen'] as List).cast<Map<String, dynamic>>()) {
          stdout.writeln('  * Anfrage von ${a['name']} angenommen');
          senden({'typ': 'annehmen', 'code': a['code']});
        }
      case 'vorrat':
        final neue = await krypto.schluesselNachfuellen(
          einmal: p['einmal'] as int,
          dauer: p['dauer'] as int,
        );
        if (neue != null) senden(neue);
      case 'buendel':
        buendel.remove(p['code'])?.complete(p);
      case 'wartend':
        postfach.ausgang.map(postfach.paket).forEach(senden);
      case 'nachricht':
        await nachrichtEmpfangen(p);
      case 'angenommen':
        await postfach.rueckmeldung(p['id'] as String, Stand.angenommen);
      case 'zugestellt':
        await postfach.rueckmeldung(p['id'] as String, Stand.zugestellt);
      case 'abgelehnt':
        await postfach.rueckmeldung(p['id'] as String, Stand.abgelehnt);
        stdout.writeln('  * Nicht gesendet: ${p['text']}');
      case 'fehler':
        stdout.writeln('  * ${p['text']}');
        if (p['art'] == 'konto') {
          ordner.deleteSync(recursive: true);
          stdout.writeln('  * Starte den Testfuchs neu, dann bekommt er ein neues Konto.');
        }
    }
  }

  Future<void> nachrichtEmpfangen(Map<String, dynamic> p) async {
    final von = p['von'] as String;
    try {
      final (eingang, nachricht, chat) = await postfach.empfangen(
        von,
        p['art'] as int,
        base64Decode(p['inhalt'] as String),
        istKontakt: namen.containsKey(kontoVon(von)),
      );
      if (nachricht != null) {
        partner = chat;
        stdout.writeln('${absender(chat, nachricht)}: ${zeile(nachricht)}');
        if (nachricht.anhang != null) {
          // Er lädt es nicht herunter. Der Server darf es also löschen.
          senden({'typ': 'datei_fertig', 'von': von, 'id': nachricht.id});
        }
        (await postfach.gesehen(chat, {nachricht.id}))
            .map(postfach.paket)
            .forEach(senden);
      } else if (eingang == Eingang.lesebestaetigung) {
        neuZeichnen();
        stdout.writeln('  * Deine Nachricht an ${ziel(chat)} wurde gelesen');
      } else if (eingang == Eingang.gruppe) {
        await pflege.abgleichen();
        for (final g in postfach.gruppen.alle.where((g) => !g.beigetreten)) {
          await pflege.beitreten(g.id);
          partner = g.id;
          stdout.writeln('  * Der Gruppe „${g.name}“ beigetreten');
        }
      }
    } on SchonVerarbeitet {
      // Kam schon einmal an.
    } on KryptoFehler catch (fehler) {
      stdout.writeln('  * ${fehler.text}');
    }
    senden({'typ': 'erhalten', 'nr': p['nr']});
  }

  Future<void> tippen(String zeile) async {
    final text = zeile.trim();
    if (text.isEmpty) return;
    if (text == 'ende') {
      await socket.close();
      return;
    }
    if (text.startsWith('/neu ')) {
      final code = codeLesen(text.substring(5));
      if (code == null) {
        stdout.writeln('  * Das ist kein gültiger Code.');
      } else {
        senden({'typ': 'anfrage', 'code': code});
      }
      return;
    }
    final chat = partner;
    if (chat == null) {
      stdout.writeln('  * Noch kein Kontakt.');
      return;
    }
    final an = postfach.gruppen[chat]?.empfaenger(krypto.code) ?? [chat];
    await schreiben(an, (an) => postfach.schreiben(chat, an, text));
  }

  /// Holt fehlende Schlüssel, verschlüsselt und schickt ab.
  Future<void> schreiben(
    List<String> an,
    Future<List<Umschlag>> Function(List<String> an) verschluesseln,
  ) async {
    try {
      for (final code in [...an, ...an.where(zweite.contains).map(zweitesVon)]) {
        if (await krypto.hatSitzung(code)) continue;
        final wartet = buendel[code] = Completer();
        senden({'typ': 'buendel', 'code': code});
        final antwort = await wartet.future.timeout(const Duration(seconds: 8));
        await krypto.sitzungAufbauen(code, antwort);
      }
      (await verschluesseln(an)).map(postfach.paket).forEach(senden);
    } on KryptoFehler catch (fehler) {
      stdout.writeln('  * ${fehler.text}');
    } on TimeoutException {
      stdout.writeln('  * Der Server antwortet nicht.');
    }
  }
}
