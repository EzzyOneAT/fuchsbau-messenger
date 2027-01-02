// Zeichnet jede Seite als Bild nach build\bilder\. So sieht man das Design,
// ohne die App zu starten. Nebenbei schlägt der Test fehl, wenn auf einem
// kleinen Handy mit großer Schrift irgendwo etwas über den Rand läuft.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/anruf.dart';
import 'package:fuchsbau_messenger/anruf_seite.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';
import 'package:fuchsbau_messenger/bild_seite.dart';
import 'package:fuchsbau_messenger/blockierte_seite.dart';
import 'package:fuchsbau_messenger/chat_seite.dart';
import 'package:fuchsbau_messenger/dateien.dart';
import 'package:fuchsbau_messenger/dokument.dart';
import 'package:fuchsbau_messenger/datenschutz_seite.dart';
import 'package:fuchsbau_messenger/design_seite.dart';
import 'package:fuchsbau_messenger/link_dialog.dart';
import 'package:fuchsbau_messenger/einladen_seite.dart';
import 'package:fuchsbau_messenger/einstellungen_seite.dart';
import 'package:fuchsbau_messenger/englisch.dart';
import 'package:fuchsbau_messenger/farben.dart';
import 'package:fuchsbau_messenger/film_seite.dart';
import 'package:fuchsbau_messenger/gruppe.dart';
import 'package:fuchsbau_messenger/gruppe_seite.dart';
import 'package:fuchsbau_messenger/hinzufuegen_seite.dart';
import 'package:fuchsbau_messenger/kontakte_seite.dart';
import 'package:fuchsbau_messenger/koppeln_seite.dart';
import 'package:fuchsbau_messenger/koppelung.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/modelle.dart';
import 'package:fuchsbau_messenger/mp4.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/neues.dart';
import 'package:fuchsbau_messenger/profil_seite.dart';
import 'package:fuchsbau_messenger/quelle.dart';
import 'package:fuchsbau_messenger/profilbilder.dart';
import 'package:fuchsbau_messenger/schrift_seite.dart';
import 'package:fuchsbau_messenger/server_seite.dart';
import 'package:fuchsbau_messenger/sicherung_seite.dart';
import 'package:fuchsbau_messenger/sperre.dart';
import 'package:fuchsbau_messenger/sprache.dart';
import 'package:fuchsbau_messenger/start_seite.dart';
import 'package:fuchsbau_messenger/status.dart';
import 'package:fuchsbau_messenger/stickersammlung.dart';
import 'package:fuchsbau_messenger/status_seite.dart';
import 'package:fuchsbau_messenger/ton.dart';
import 'package:fuchsbau_messenger/update.dart';
import 'package:fuchsbau_messenger/verbindung.dart';
import 'package:fuchsbau_messenger/zweites_geraet_seite.dart';
import 'package:libsignal/libsignal.dart';
import 'package:material_ui/material_ui.dart';

const anna = 'FUX-7TQH-34K5-AJRB-6Y92';
const ben = 'FUX-3N5C-VWB2-P733-UX88';
const clara = 'FUX-AAAA-BBBB-CCCC-DDDD';
const ich = 'FUX-9QXD-4TRW-H6PA-7K2M';
const bau = 'Gruppe_Fuchsbau1';

class _Einlader extends Verbindung {
  @override
  Future<String?> einladen() async => 'EIN-7K2M-9QXD-4TRW-H6PA';
}

class _Gekoppelt extends Verbindung {
  @override
  bool get zuZweit => true;
}

/// Ein neues Gerät, auf dessen Code niemand antwortet.
class _Wartender implements Koppler {
  @override
  String get passwort => '7K2M-9QXD-4TRW-H6PA-CCDD-EEFF';
  @override
  Future<Koppelung> warten() => Completer<Koppelung>().future;
  @override
  void abbrechen() {}
}

void main() => group('Bilder', _tests);

/// Ein buntes Profilbild.
Uint8List _verlauf(int farbe) {
  const k = Profilbilder.kante;
  return Profilbilder.packen(
    Uint8List.fromList([
      for (var y = 0; y < k; y++)
        for (var x = 0; x < k; x++) ...[farbe + x ~/ 2, 90 + y ~/ 2, 200 - farbe, 255],
    ]).buffer,
    k,
    k,
  );
}

void _tests() {
  setUpAll(() async {
    HttpOverrides.global = null;
    await LibSignal.init();
    // Echte Schriften laden. Ohne sie zeichnen Tests nur Kästchen.
    final liste = jsonDecode(await rootBundle.loadString('FontManifest.json'));
    for (final schrift in (liste as List).cast<Map<String, dynamic>>()) {
      final lader = FontLoader(schrift['family'] as String);
      for (final datei in schrift['fonts'] as List) {
        lader.addFont(rootBundle.load((datei as Map)['asset'] as String));
      }
      await lader.load();
    }
    final windows = File(r'C:\Windows\Fonts\segoeui.ttf');
    if (windows.existsSync()) {
      final daten = ByteData.sublistView(windows.readAsBytesSync());
      for (final name in ['Roboto', 'monospace']) {
        await (FontLoader(name)..addFont(Future.value(daten))).load();
      }
    }
  });

  final konto = Konto(
    name: 'Fabian',
    code: ich,
    geheim: 'x',
    adresse: Uri.parse('wss://192.168.8.20:8765'),
    serverCode: 'SRV-7K2M-9QXD-4TRW-H6PA',
    fingerabdruck: 'x',
  );

  Future<Verbindung> beispiel(
    WidgetTester tester, {
    bool leer = false,
    bool mitTon = false,
    bool neues = false,
    bool blockiert = false,
    bool smileys = false,
    bool dokumente = false,
    bool videos = false,
  }) async {
    final krypto = (await tester.runAsync(() {
      final jetzt = DateTime.now().toUtc();
      Nachricht n(int nr, bool eigene, String text, int minuten,
              {Stand stand = Stand.zugestellt,
              bool nachLesen = false,
              String? antwortAuf,
              Anhang? anhang}) =>
          Nachricht(
            id: 'nachricht-$nr',
            nr: nr,
            eigene: eigene,
            text: text,
            zeit: jetzt.subtract(Duration(minutes: minuten)),
            ablauf: jetzt.add(Duration(hours: 24, minutes: -minuten)),
            stand: stand,
            nachLesen: nachLesen,
            antwortAuf: antwortAuf,
            anhang: anhang,
          );
      Dokument dokument(String name, Dokumentart format, {bool da = true}) =>
          Dokument(
            schluessel: Uint8List(32),
            stuecke: 1,
            groesse: 1234567,
            da: da,
            name: name,
            format: format,
          );
      Videodatei video({required bool da}) => Videodatei(
            schluessel: Uint8List(32),
            stuecke: 767,
            groesse: 31410000,
            da: da,
            breite: 1920,
            hoehe: 1080,
            dauer: const Duration(seconds: 64),
          );
      Nachricht ton(int nr, bool eigene, {required bool da}) => Nachricht(
            id: 'nachricht-$nr',
            nr: nr,
            eigene: eigene,
            text: '',
            zeit: jetzt,
            ablauf: jetzt.add(const Duration(hours: 24)),
            stand: Stand.zugestellt,
            nachLesen: !da,
            anhang: Aufnahme(
              schluessel: Uint8List(32),
              stuecke: 1,
              groesse: 23 * Ton.bytesProSekunde,
              da: da,
              wellenform: Uint8List.fromList(
                [for (var i = 0; i < Ton.balken; i++) (i * 67 + nr * 31) % 256],
              ),
            ),
          );
      Uint8List alsBytes(Object json) =>
          Uint8List.fromList(utf8.encode(jsonEncode(json)));
      Gruppe gruppe(String id, String name, String chef) => Gruppe(
            id: id,
            name: name,
            chef: chef,
            nr: 1,
            beigetreten: chef == ich,
            mitglieder: const [
              Mitglied(ich, 'Fabian', Dabei.ja),
              Mitglied(anna, 'Anna', Dabei.ja),
              Mitglied(clara, 'Clara', Dabei.ja),
              Mitglied(ben, 'Ben'),
            ],
          );
      Nachricht inGruppe(int nr, String? von, String text) => Nachricht(
            id: 'gruppe-$nr',
            nr: nr,
            eigene: von == null,
            text: text,
            zeit: jetzt,
            ablauf: jetzt.add(const Duration(hours: 24)),
            von: von,
            stand: Stand.zugestellt,
          );
      return Krypto.neu(Tresor.imSpeicher({
        if (!leer) ...{
          'profilbild/ich': _verlauf(0),
          if (blockiert) ...{
            'blockiert/$clara': utf8.encode('Clara'),
            'blockiert/$anna': utf8.encode('Anna'),
          },
          if (!neues)
            'einstellung/neues_gesehen': utf8.encode(
              neuesLesen(File('assets/neues.txt').readAsStringSync()).first.version,
            ),
          'profilbild/$anna': _verlauf(120),
          'status/ich': Statusliste.packen(
              const Status(Lage.nichtStoeren, 'Prüfung bis 15 Uhr'))!,
          'status/$anna':
              Statusliste.packen(const Status(Lage.abwesend, 'Bin im Kino 🍿'))!,
          'gruppe/$bau': alsBytes(gruppe(bau, 'Fuchsbau-Runde', ich).zuJson()),
          'gruppe/Gruppe_Skiurlaub':
              alsBytes(gruppe('Gruppe_Skiurlaub', 'Skiurlaub', anna).zuJson()),
          for (final m in [
            inGruppe(1, anna, 'Schaut mal: https://youtu.be/dQw4w9WgXcQ '
                'und https://www.tiktok.com/@fuchs/video/6718335390845095173'),
            inGruppe(2, clara, 'Ich! Und ich bringe Kuchen mit.'),
            inGruppe(3, null, 'Perfekt, dann bis Samstag'),
          ])
            'chat/$bau/${m.id}': alsBytes(m.zuJson()),
        },
        if (!leer)
          for (final m in [
            n(1, false, 'Hey, bist du heute noch online? 🦊', 95),
            n(2, true, 'Ja, bis ca. 22 Uhr!', 90),
            n(3, false, 'Super. Ich schick dir später den Plan für morgen, dann '
                'können wir alles in Ruhe durchgehen.', 88),
            n(4, true, 'Passt :fuchs_cool: bis dann :taube_doof:', 12),
            if (smileys) ...[
              n(7, false, ':starr:', 2),
              n(8, true, ':messer_blut::himbeere:', 1),
              n(9, false, 'Kenne ich nicht: :einhorn:', 1),
            ],
            n(5, true, 'Das hier verschwindet nach dem Lesen', 3,
                stand: Stand.angenommen, nachLesen: true),
            n(6, true, 'Und das wartet noch', 1, stand: Stand.wartet),
            if (mitTon) ...[
              ton(7, false, da: true),
              ton(8, true, da: true),
              ton(9, false, da: false),
            ],
            if (videos) ...[
              n(7, false, 'Meine neue Tastatur', 2, anhang: video(da: false)),
              n(8, false, '', 1, anhang: video(da: true)),
              n(9, true, 'Das vom Ausflug', 1, anhang: video(da: true)),
            ],
            if (dokumente) ...[
              n(7, false, '', 3,
                  anhang: dokument('Einladung zum Fuchsbau.pdf', Dokumentart.pdf)),
              n(8, true, 'Danke, das drucke ich gleich aus!', 2,
                  antwortAuf: 'nachricht-7'),
              n(9, false, 'Ja, der Plan steht :fuchs_cool:', 2,
                  antwortAuf: 'nachricht-4'),
              n(10, false, '', 1,
                  anhang: dokument('Noch unterwegs.docx', Dokumentart.docx, da: false)),
            ],
          ])
            'chat/$anna/${m.id}':
                alsBytes(m.zuJson()),
      }));
    }))!;
    final v = Verbindung()..starten(konto, krypto);
    v.verbunden = true;
    if (!leer) {
      v.kontakte = const [
        Kontakt(code: anna, name: 'Anna', online: true, geprueft: true),
        Kontakt(code: ben, name: 'Ben', geprueft: true),
      ];
      v.anfragen = const [
        Kontakt(code: 'FUX-JJJJ-KKKK-MMMM-NNNN', name: 'David'),
      ];
      v.gesendet = ['FUX-EEEE-FFFF-GGGG-HHHH'];
    }
    return v;
  }

  final foto = bildSaeubern(
    File('assets/bilder/hintergrund_handy.png').readAsBytesSync(),
  );

  /// Ein Chat, in dem ein Bild da ist und eins noch heruntergeladen wird.
  Future<Verbindung> mitBildern(WidgetTester tester) async {
    final krypto = (await tester.runAsync(() async {
      final jetzt = DateTime.now().toUtc();
      final tresor = Tresor.imSpeicher();
      final krypto = await Krypto.neu(tresor);
      final dateien = Dateien(tresor.dateiOrdner);
      final d1 = await dateien.ablegen(anna, 'bild-1', foto.bytes);
      final d3 = await dateien.ablegen(anna, 'bild-3', foto.bytes);
      Nachricht n(int nr, bool eigene, String text, {required bool da}) =>
          Nachricht(
            id: 'bild-$nr',
            nr: -nr, // Das eigene Bild steht ganz unten.
            eigene: eigene,
            text: text,
            zeit: jetzt,
            ablauf: jetzt.add(const Duration(hours: 24)),
            anhang: Bild(
              schluessel: (nr == 1 ? d1 : d3).schluessel,
              stuecke: d1.stuecke,
              groesse: foto.bytes.length,
              breite: da ? foto.breite : 4000,
              hoehe: da ? foto.hoehe : 3000,
              da: da,
            ),
          );
      await tresor.transaktion(() async {
        for (final m in [
          n(1, true, 'Mein neues Hintergrundbild', da: true),
          n(2, false, '', da: false),
          n(3, false, 'Und das ist meins', da: true),
        ]) {
          tresor.schreiben('chat/$anna/${m.id}',
              Uint8List.fromList(utf8.encode(jsonEncode(m.zuJson()))));
        }
      });
      return krypto;
    }))!;
    addTearDown(() => krypto.tresor.dateiOrdner.deleteSync(recursive: true));
    return Verbindung()
      ..starten(konto, krypto)
      ..verbunden = true
      ..kontakte = const [
        Kontakt(code: anna, name: 'Anna', online: true, geprueft: true),
      ];
  }

  /// Zwei Sticker im Chat, einer davon noch unterwegs, und drei eigene.
  Future<Verbindung> mitStickern(WidgetTester tester) async {
    final krypto = (await tester.runAsync(() async {
      final jetzt = DateTime.now().toUtc();
      final tresor = Tresor.imSpeicher();
      final krypto = await Krypto.neu(tresor);
      final dateien = Dateien(tresor.dateiOrdner);
      Uint8List png(String name) =>
          File('assets/smileys/$name.png').readAsBytesSync();
      final sammlung = Stickersammlung(tresor, dateien);
      for (final name in ['taube_cool', 'axolotl_party', 'panik']) {
        await sammlung.hinzufuegen(png(name));
      }
      for (final (nr, name) in ['bekifft', 'hanfblatt', 'joint'].indexed) {
        final d = await dateien.ablegen(anna, 'sticker-$nr', png(name));
        await tresor.transaktion(() async => tresor.schreiben(
              'chat/$anna/sticker-$nr',
              utf8.encode(jsonEncode(Nachricht(
                id: 'sticker-$nr',
                nr: nr,
                eigene: nr == 1,
                text: '',
                zeit: jetzt,
                ablauf: jetzt.add(const Duration(hours: 24)),
                stand: Stand.zugestellt,
                anhang: Sticker(
                  schluessel: d.schluessel,
                  stuecke: d.stuecke,
                  groesse: png(name).length,
                  breite: 216,
                  hoehe: 216,
                  da: nr != 2,
                ),
              ).zuJson())),
            ));
      }
      return krypto;
    }))!;
    addTearDown(() => krypto.tresor.dateiOrdner.deleteSync(recursive: true));
    return Verbindung()
      ..starten(konto, krypto)
      ..verbunden = true
      ..kontakte = const [
        Kontakt(code: anna, name: 'Anna', online: true, geprueft: true),
      ];
  }

  late final Film film;
  setUpAll(() async {
    // Tut so, als hätte das kleine Testvideo Full HD.
    final roh = File('test/daten/hdr.mp4').readAsBytesSync();
    final d = ByteData.sublistView(roh);
    for (var i = 0; i + 36 < roh.length; i++) {
      if (d.getUint32(i) == 0x68766331 && d.getUint16(i + 28) == 192) {
        d
          ..setUint16(i + 28, 1920)
          ..setUint16(i + 30, 1080);
      }
    }
    film = await Film.lesen(BytesQuelle(roh));
  });

  Future<void> nichts() async {}
  final seiten = <String, Widget Function(Verbindung)>{
    'start': (_) => StartSeite(
          onAnlegen: (_, _, _, _) async {},
          onZurueckholen: (_, _) async {},
          onKoppeln: (_) async {},
        ),
    'koppeln': (_) => KoppelnSeite(onKoppeln: (_) async {}),
    'koppeln_code': (_) => KoppelnSeite(onKoppeln: (_) async {}),
    'zweites': (v) => ZweitesGeraetSeite(konto: konto, verbindung: v),
    'zweites_fremd': (v) =>
        ZweitesGeraetSeite(konto: konto, verbindung: v..anderesDa = true),
    'zweites_da': (_) => ZweitesGeraetSeite(
        konto: konto, verbindung: _Gekoppelt()..anderesDa = true),
    'kontakte': (v) => KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'neues': (v) => KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'update': (v) => KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'update_problem': (v) => KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'update_laedt': (v) => KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'leer': (v) => KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'chat': (v) => ChatSeite(verbindung: v, partner: anna),
    'chat_leer': (v) => ChatSeite(verbindung: v, partner: ben),
    'chat_gruppe': (v) => ChatSeite(verbindung: v, partner: bau),
    'smileys': (v) => ChatSeite(verbindung: v, partner: anna),
    'profil_blatt': (v) => ChatSeite(verbindung: v, partner: anna),
    'profil_blatt_fremd': (v) => ChatSeite(verbindung: v, partner: bau),
    'sticker': (v) => ChatSeite(verbindung: v, partner: anna),
    'markiert': (v) => ChatSeite(verbindung: v, partner: anna),
    'frist': (v) => ChatSeite(verbindung: v, partner: anna),
    'dokumente': (v) => ChatSeite(verbindung: v, partner: anna),
    'antworten': (v) => ChatSeite(verbindung: v, partner: anna),
    'videos': (v) => ChatSeite(verbindung: v, partner: anna),
    'kamera': (v) => ChatSeite(verbindung: v, partner: anna),
    for (final geht in [true, false])
      'video_senden${geht ? '' : '_alt'}': (_) => FilmSeite(
            film: film,
            verkleinerbar: geht,
            empfaenger: 'Anna',
            senden: (_, _, _) async => null,
          ),
    for (final stand in [AnrufStand.klingelt, AnrufStand.spricht])
      'anruf_${stand.name}': (v) {
        v.anrufe.empfangen(anna, {
          'was': 'start',
          'id': 'ab' * 16,
          'salz': base64Encode(Uint8List(32)),
        });
        final anruf = v.anrufe.laufend!..stand = stand;
        return AnrufSeite(verbindung: v, anruf: anruf);
      },
    'gruppe': (v) => GruppeSeite(verbindung: v, id: bau),
    'gruppe_neu': (v) => GruppeBearbeitenSeite(verbindung: v),
    'chat_ton': (v) => ChatSeite(verbindung: v, partner: anna),
    'chat_bild': (v) => ChatSeite(verbindung: v, partner: anna),
    'bild_voll': (v) => BildSeite(
          verbindung: v,
          partner: anna,
          nachricht: v.nachricht(anna, 'bild-1')!,
        ),
    'bild_einmal': (v) => BildSeite(
          verbindung: v,
          partner: anna,
          nachricht: v.nachricht(anna, 'bild-3')!,
        ),
    'vorschau': (_) => VorschauSeite(bild: foto, empfaenger: 'Anna'),
    'einstellungen': (v) => EinstellungenSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'schrift': (v) => SchriftSeite(verbindung: v),
    'farben': (v) => DesignSeite(verbindung: v),
    for (final s in Farbschema.values.skip(1)) ...{
      'chat_${s.name}': (v) => ChatSeite(verbindung: v, partner: anna),
      'einstellungen_${s.name}': (v) => EinstellungenSeite(
            konto: konto,
            verbindung: v,
            onKontoGeaendert: (_) => nichts(),
            onAbmelden: nichts,
          ),
    },
    'link': (_) => Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => linkFragen(
                context,
                Uri.parse('http://xn--sparkasse-o8a.example.org/anmelden/konto'
                    '?seite=eine-ziemlich-lange-adresse-mit-vielen-angaben'),
              ),
              child: const Text('Link'),
            ),
          ),
        ),
    'datenschutz': (_) => const DatenschutzSeite(),
    'profil': (v) => ProfilSeite(konto: konto, verbindung: v),
    'profil_neu': (v) => ProfilSeite(konto: konto, verbindung: v),
    'status': (v) => StatusSeite(verbindung: v),
    'sichern': (v) => SicherungSeite(verbindung: v),
    'sichern_passwort': (v) => SicherungSeite(verbindung: v),
    'zurueckholen': (_) => WiederherstellenSeite(onHolen: (_, _) async {}),
    'blockiert': (v) => BlockierteSeite(verbindung: v),
    'blockiert_leer': (v) => BlockierteSeite(verbindung: v),
    'menue': (v) => KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) => nichts(),
          onAbmelden: nichts,
        ),
    'sperre': (_) => SperreSeite(onEntsperren: () {}),
    'server': (_) => ServerSeite(
          konto: konto,
          onKontoGeaendert: (_) => nichts(),
        ),
    'einladen': (_) => EinladenSeite(konto: konto, verbindung: _Einlader()),
    'hinzufuegen': (v) =>
        HinzufuegenSeite(verbindung: v, meinCode: konto.code),
  };

  const normal = Size(1080, 2340), klein = Size(640, 1280);
  for (final (art, groesse, dichte, schrift, sprache) in [
    ('', normal, 3.0, 1.0, Sprache.deutsch),
    ('_klein', klein, 2.0, 2.0, Sprache.deutsch),
    ('_en', normal, 3.0, 1.0, Sprache.englisch),
    ('_en_klein', klein, 2.0, 2.0, Sprache.englisch),
  ]) {
    for (final MapEntry(key: name, value: bauen) in seiten.entries) {
      testWidgets('$name$art', (tester) async {
        tester.view
          ..physicalSize = groesse
          ..devicePixelRatio = dichte;
        tester.platformDispatcher.textScaleFactorTestValue = schrift;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        spracheWechseln(sprache, 'de');
        addTearDown(() => spracheWechseln(Sprache.deutsch, 'de'));

        final v = name.contains('bild')
            ? await mitBildern(tester)
            : name == 'sticker'
            ? await mitStickern(tester)
            : await beispiel(
                tester,
                leer: name == 'leer',
                mitTon: name == 'chat_ton',
                neues: name == 'neues',
                blockiert: name == 'blockiert',
                smileys: name == 'smileys',
                dokumente: name == 'dokumente',
                videos: name == 'videos',
              );
        if (name.contains('update')) {
          v.updater.neu = const UpdateAngaben(12, '0.10.2', 'Schönere Farben', {});
          if (name == 'update_laedt') v.updater.fortschritt = 0.42;
          if (name == 'update_problem') {
            v.updater.installieren = (_) async =>
                throw PlatformException(code: 'blockiert', message: 'INSTALL_FAILED_ABORTED');
            await v.updater.starten(File('x'));
          }
        }
        Farben.schema = Farbschema.values.firstWhere(
          (s) => name.endsWith('_${s.name}'),
          orElse: () => Farbschema.fuchsbau,
        );
        addTearDown(() => Farben.schema = Farbschema.fuchsbau);
        rootBundle.clear(); // sonst hängt der nächste Test am alten
        final rahmen = GlobalKey();
        await tester.pumpWidget(RepaintBoundary(
          key: rahmen,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: fuchsbauDesign(),
            home: bauen(v),
          ),
        ));
        if (name == 'menue') {
          await tester.pump();
          await tester.scrollUntilVisible(find.text('Ben'), 100,
              scrollable: find.byType(Scrollable).first);
          await tester.drag(find.byType(ListView), const Offset(0, -150));
          await tester.pump();
          await tester.longPress(find.text('Ben'));
          await tester.pump();
          expect(find.text(tr('Kontakt löschen')), findsOneWidget);
        }
        if (name == 'link') {
          await tester.tap(find.text('Link'));
          await tester.pump();
          expect(find.textContaining(tr('Achtung: {1}', ['']).trim()), findsNWidgets(2));
        }
        if (name == 'kamera') {
          await tester.pump();
          await tester.tap(find.byTooltip(tr('Foto oder Video aufnehmen')));
          await tester.pump();
        }
        if (name == 'smileys') {
          await tester.pump();
          await tester.tap(find.byTooltip(tr('Smileys')));
          await tester.pump();
        }
        if (name == 'sticker') {
          await tester.pump();
          await tester.tap(find.byTooltip(tr('Smileys')));
          await tester.pump();
          await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        }
        if (name.startsWith('profil_blatt')) {
          await tester.pump();
          final wer = find.text(name == 'profil_blatt' ? 'Anna' : '~Clara').first;
          await tester.ensureVisible(wer);
          await tester.pump();
          await tester.tap(wer);
          await tester.pump();
        }
        if (name == 'markiert' || name == 'frist') {
          await tester.pump();
          await tester.longPress(find.textContaining('verschwindet nach dem',
              findRichText: true));
          await tester.pump();
        }
        if (name == 'antworten') {
          await tester.pump();
          await tester.fling(
            find.textContaining('verschwindet nach dem', findRichText: true),
            const Offset(150, 0),
            1000,
          );
          await tester.pump();
        }
        if (name == 'frist') {
          await tester.tap(find.byTooltip(tr('Löschfrist der markierten ändern')));
          await tester.pump();
        }
        if (name == 'sichern_passwort') {
          const kanal = MethodChannel('fuchsbau/sperre');
          final bote = tester.binding.defaultBinaryMessenger;
          bote.setMockMethodCallHandler(kanal, (_) async => 'ja');
          addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
          await tester.ensureVisible(find.text(tr('Sicherung erstellen')));
          await tester.tap(find.text(tr('Sicherung erstellen')));
        }
        if (name == 'koppeln_code') {
          final echt = KoppelnSeite.beginnen;
          KoppelnSeite.beginnen = (_, _) async => _Wartender();
          addTearDown(() => KoppelnSeite.beginnen = echt);
          await tester.enterText(find.byType(TextField).first, 'chat.example.org:8765');
          await tester.enterText(find.byType(TextField).last, konto.serverCode);
          await tester.ensureVisible(find.text(tr('Weiter')));
          await tester.tap(find.text(tr('Weiter')));
          await tester.pump();
          expect(find.byType(SelectableText), findsOneWidget);
        }
        if (name == 'profil_neu') {
          const kanal = MethodChannel('fuchsbau/bilder');
          final bote = tester.binding.defaultBinaryMessenger;
          bote.setMockMethodCallHandler(kanal, (_) async => foto.bytes);
          addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
          await tester.pump();
          await tester.ensureVisible(find.text(tr('Bild auswählen')));
          await tester.tap(find.text(tr('Bild auswählen')));
        }
        // Jedes Stück eines Bildes braucht eine eigene Runde.
        for (var i = 0; i < (name.contains(RegExp('bild|profil|sticker')) ? 60 : 8); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        if (name.contains('bild')) {
          // Das entschlüsselte Bild muss wirklich gezeichnet sein.
          final gezeichnet = tester
              .widgetList<RawImage>(find.byType(RawImage))
              .where((bild) => bild.image != null);
          expect(gezeichnet, isNotEmpty);
        }
        await tester.runAsync(() async {
          final flaeche = rahmen.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final bild = await flaeche.toImage(pixelRatio: 1.5);
          final png = await bild.toByteData(format: ui.ImageByteFormat.png);
          File('build/bilder/$name$art.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(png!.buffer.asUint8List());
        });
        if (sprache == Sprache.englisch) _nichtsAufDeutsch(tester, name);
        await tester.pumpWidget(const SizedBox());
        v.beenden();
        await tester.pump(const Duration(seconds: 40));
      });
    }
  }
}

/// Steht irgendwo noch ein deutscher Text, für den es einen englischen gibt?
void _nichtsAufDeutsch(WidgetTester tester, String name) {
  final da = <String>{
    for (final t in tester.widgetList<RichText>(find.byType(RichText)))
      t.text.toPlainText(),
    for (final t in tester.widgetList<Tooltip>(find.byType(Tooltip))) ?t.message,
    for (final t in tester.widgetList<Semantics>(find.byType(Semantics)))
      ?t.properties.label,
  };
  final deutsch = {
    for (final MapEntry(:key, :value) in englisch.entries)
      if (key != value && !englisch.containsValue(key))
        // Bei Lücken zählt nur, was davor oder dahinter steht.
        ...key.split(RegExp(r'\{\d\}')).map((s) => s.trim()).where((s) => s.length > 7),
  };
  // Das haben Anna und ich selbst geschrieben.
  final eigenes = RegExp('Bin im Kino|^Das hier verschwindet nach dem Lesen');
  final funde = [
    for (final text in da)
      for (final d in deutsch)
        if (text.replaceAll(eigenes, '').contains(d)) '„$text“ enthält „$d“',
  ];
  expect(funde, isEmpty, reason: name);
}
