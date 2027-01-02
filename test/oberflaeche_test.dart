// Prüft Startseite und Chat: Was gilt als gelesen, klappt die Fristauswahl?
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuchsbau_messenger/anruf_seite.dart';
import 'package:fuchsbau_messenger/anrufgeraet.dart';
import 'package:fuchsbau_messenger/bausteine.dart';
import 'package:fuchsbau_messenger/bild_saeubern.dart';
import 'package:fuchsbau_messenger/bild_seite.dart';
import 'package:fuchsbau_messenger/blockierte_seite.dart';
import 'package:fuchsbau_messenger/chat_seite.dart';
import 'package:fuchsbau_messenger/code.dart';
import 'package:fuchsbau_messenger/dateien.dart';
import 'package:fuchsbau_messenger/design_seite.dart';
import 'package:fuchsbau_messenger/dokument.dart';
import 'package:fuchsbau_messenger/datenschutz_seite.dart';
import 'package:fuchsbau_messenger/einstellungen_seite.dart';
import 'package:fuchsbau_messenger/schrift.dart';
import 'package:fuchsbau_messenger/farben.dart';
import 'package:fuchsbau_messenger/film_seite.dart';
import 'package:fuchsbau_messenger/frist.dart';
import 'package:fuchsbau_messenger/geraetesprache.dart';
import 'package:fuchsbau_messenger/gruppe.dart';
import 'package:fuchsbau_messenger/koppeln_seite.dart';
import 'package:fuchsbau_messenger/koppelung.dart';
import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/kontakte_seite.dart';
import 'package:fuchsbau_messenger/leitung.dart';
import 'package:fuchsbau_messenger/qr_bild.dart';
import 'package:fuchsbau_messenger/quelle.dart';
import 'package:fuchsbau_messenger/melder.dart';
import 'package:fuchsbau_messenger/modelle.dart';
import 'package:fuchsbau_messenger/mp4.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/neues.dart';
import 'package:fuchsbau_messenger/profil_seite.dart';
import 'package:fuchsbau_messenger/profilbilder.dart';
import 'package:fuchsbau_messenger/scanner.dart';
import 'package:fuchsbau_messenger/sicherung.dart';
import 'package:fuchsbau_messenger/sicherung_seite.dart';
import 'package:fuchsbau_messenger/smiley_auswahl.dart';
import 'package:fuchsbau_messenger/smiley_text.dart';
import 'package:fuchsbau_messenger/sperre.dart';
import 'package:fuchsbau_messenger/sprache.dart';
import 'package:fuchsbau_messenger/start_seite.dart';
import 'package:fuchsbau_messenger/status.dart';
import 'package:fuchsbau_messenger/ton.dart';
import 'package:fuchsbau_messenger/update.dart';
import 'package:fuchsbau_messenger/update_leiste.dart';
import 'package:fuchsbau_messenger/updater.dart';
import 'package:fuchsbau_messenger/verbindung.dart';
import 'package:fuchsbau_messenger/zweites_geraet_seite.dart';
import 'package:libsignal/libsignal.dart';
import 'package:material_ui/material_ui.dart';

import 'anruf_hilfe.dart';

const partner = 'FUX-7TQH-34K5-AJRB-6Y92';

/// Tut so, als wäre er verbunden.
class _MitServer extends Verbindung {
  bool antwortet = false;
  final gekoppelt = <String>[];
  @override
  Future<bool> koppeln(String passwort) async {
    gekoppelt.add(passwort);
    return true;
  }

  @override
  Future<bool> sicherungGilt(Sicherung sicherung) async => antwortet;
  @override
  Future<bool> nameAendern(String name) async =>
      antwortet || await super.nameAendern(name);
}

class _Koppler implements Koppler {
  final kommt = Completer<Koppelung>();
  bool abgebrochen = false;
  @override
  String get passwort => '7K2M-9QXD-4TRW-H6PA-CCDD-EEFF';
  @override
  Future<Koppelung> warten() => kommt.future;
  @override
  void abbrechen() => abgebrochen = true;
}

/// Hat einen Kontakt, dessen Schlüssel geprüft ist.
class _MitKontakt extends Verbindung {
  final gesendetes = <String>[];
  String? fehler;
  @override
  Future<String?> nachrichtSenden(
    String chat,
    String text, {
    String? antwortAuf,
  }) async {
    gesendetes.add(antwortAuf == null ? text : '$text -> $antwortAuf');
    return fehler;
  }

  final stickerNummern = <String>[];
  @override
  Future<String?> stickerSenden(
    String chat,
    String id, {
    String? antwortAuf,
  }) async {
    stickerNummern.add(id);
    return null;
  }

  final dokumente = <SauberesDokument>[];
  @override
  Future<String?> dokumentSenden(
    String chat,
    SauberesDokument dokument, {
    String? antwortAuf,
  }) async {
    dokumente.add(dokument);
    return null;
  }

  final videos = <({Uint8List bytes, Duration dauer, String text})>[];
  @override
  Future<String?> videoSenden(
    String chat,
    String text,
    SauberesVideo video, {
    String? antwortAuf,
    void Function(double wert)? fortschritt,
  }) async {
    fortschritt?.call(0.5);
    if (fehler != null) return fehler;
    videos.add((
      bytes: await video.lesen(0, video.laenge),
      dauer: video.dauer,
      text: text,
    ));
    return null;
  }

  final geholt = <String>[];
  @override
  Future<void> videoHolen(String code, Nachricht n) async => geholt.add(n.id);

  final gesehen = <String>[];
  @override
  void angezeigt(String code, String id) => gesehen.add(id);

  final geaendert = <String>[];
  @override
  Future<String?> fristAendern(String chat, Set<String> ids, Frist frist) async {
    geaendert.add('${ids.join(',')} ${frist.name}');
    return null;
  }

  @override
  Kontakt? kontakt(String code) =>
      Kontakt(code: code, name: 'Anna', online: true, geprueft: true);
}

void main() {
  group('Oberfläche', _tests);
}

void _tests() {
  setUpAll(() async {
    // Flutters Netz-Attrappe aus: Es soll sich verhalten wie „Server aus“.
    HttpOverrides.global = null;
    await LibSignal.init();
  });

  Konto testKonto(Krypto krypto) => Konto(
        name: 'Test',
        code: krypto.code,
        geheim: 'x',
        adresse: Uri.parse('wss://127.0.0.1:1'),
        serverCode: 'SRV-7K2M-9QXD-4TRW-H6PA',
        fingerabdruck: 'x',
      );

  /// Eine App ohne Server, in deren Tresor schon Nachrichten liegen.
  Future<Verbindung> mitNachrichten(WidgetTester tester, int anzahl) async {
    final krypto = (await tester.runAsync(() async {
      final jetzt = DateTime.now().toUtc();
      final tresor = Tresor.imSpeicher({
        for (var i = 0; i < anzahl; i++)
          'chat/$partner/nachricht-$i': Uint8List.fromList(
            utf8.encode(jsonEncode(Nachricht(
              id: 'nachricht-$i',
              nr: i,
              eigene: false,
              text: 'Text $i',
              zeit: jetzt,
              ablauf: jetzt.add(Frist.laengste),
              nachLesen: true,
            ).zuJson())),
          ),
      });
      return Krypto.neu(tresor);
    }))!;
    return Verbindung()..starten(testKonto(krypto), krypto);
  }

  /// Lässt Zeit vergehen: Die Oberfläche hat im Test eine künstliche Uhr,
  /// der Tresor speichert in echter Zeit. Darum immer abwechselnd.
  Future<void> warten(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump();
  }

  Future<void> aufhoeren(WidgetTester tester, Verbindung v) async {
    await tester.pumpWidget(const SizedBox());
    v.beenden();
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('Ohne Namen kommt eine Fehlermeldung', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: StartSeite(
        onAnlegen: (_, _, _, _) async {},
        onZurueckholen: (_, _) async {},
        onKoppeln: (_) async {},
      )),
    );
    expect(find.text('Fuchsbau Messenger'), findsOneWidget);

    await tester.ensureVisible(find.text('Konto anlegen'));
    await tester.tap(find.text('Konto anlegen'));
    await tester.pump();

    expect(find.text('Bitte gib einen Namen ein.'), findsOneWidget);
  });

  testWidgets('Koppeln am neuen Gerät: Code zeigen, warten, Fehler melden',
      (tester) async {
    final echt = KoppelnSeite.beginnen;
    addTearDown(() => KoppelnSeite.beginnen = echt);
    final koppler = <_Koppler>[];
    KoppelnSeite.beginnen = (_, _) async {
      koppler.add(_Koppler());
      return koppler.last;
    };
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final koppelung = Koppelung(testKonto(krypto), krypto.fuerZweites().eintraege);
    Koppelung? da;
    await tester.pumpWidget(MaterialApp(
      home: StartSeite(
        onAnlegen: (_, _, _, _) async {},
        onZurueckholen: (_, _) async {},
        onKoppeln: (k) async => da = k,
        abgemeldet: true,
      ),
    ));
    expect(find.textContaining('wurde abgemeldet'), findsOneWidget);
    await tester.ensureVisible(find.text('Mit meinem Handy koppeln'));
    await tester.tap(find.text('Mit meinem Handy koppeln'));
    await tester.pumpAndSettle();
    // Ohne Server-Code geht es nicht los.
    await tester.tap(find.text('Weiter'));
    await tester.pump();
    expect(koppler, isEmpty);
    expect(find.textContaining('SRV-7K2M'), findsOneWidget);

    Future<void> weiter() async {
      await tester.enterText(find.byType(TextField).last, 'srv-7k2m-9qxd-4trw-h6pa');
      await tester.ensureVisible(find.text('Weiter'));
      await tester.tap(find.text('Weiter'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(QrBild), findsOneWidget);
    }

    await weiter();
    koppler.last.kommt.completeError(const VerbindungsFehler('Die Zeit ist um.'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Die Zeit ist um.'), findsOneWidget);
    expect(find.byType(QrBild), findsNothing); // Der alte Code gilt nicht mehr.

    await weiter();
    koppler.last.kommt.complete(koppelung);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(da, koppelung);
    expect(find.text('Konto anlegen'), findsOneWidget);

    // Wer die Seite verlässt, wartet auch am Server nicht weiter.
    await tester.ensureVisible(find.text('Mit meinem Handy koppeln'));
    await tester.tap(find.text('Mit meinem Handy koppeln'));
    await tester.pumpAndSettle();
    await weiter();
    await tester.pageBack();
    await tester.pumpAndSettle(const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(koppler.last.abgebrochen, isTrue);
  });

  testWidgets('Koppeln am ersten Gerät: nur mit Warnung und Entsperren',
      (tester) async {
    var entsperrt = 'nein';
    const kanal = MethodChannel('fuchsbau/sperre');
    final bote = tester.binding.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (_) async => entsperrt);
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = _MitServer()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(MaterialApp(
      home: ZweitesGeraetSeite(konto: testKonto(krypto), verbindung: v),
    ));
    final knopf = find.widgetWithText(OutlinedButton, 'Koppeln');
    Future<void> tippen(Finder was) async {
      await tester.ensureVisible(was);
      await tester.tap(was);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), 'zu kurz');
    await tippen(knopf);
    expect(find.textContaining('24 Zeichen'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '7k2m9qxd4trwh6paccddeeff');
    await tippen(knopf);
    expect(find.textContaining('Betrug'), findsOneWidget);
    await tippen(find.text('Abbrechen'));
    expect(v.gekoppelt, isEmpty);
    await tippen(knopf);
    await tippen(find.text('Mein Gerät'));
    expect(v.gekoppelt, isEmpty); // nicht entsperrt
    entsperrt = 'ja';
    await tippen(knopf);
    await tippen(find.text('Mein Gerät'));
    expect(v.gekoppelt, ['7K2M-9QXD-4TRW-H6PA-CCDD-EEFF']);

    // Der Server behauptet, da wäre eins. Gekoppelt habe ich aber keins.
    v
      ..anderesDa = true
      ..neuVersuchen();
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: ZweitesGeraetSeite(konto: testKonto(krypto), verbindung: v),
    ));
    expect(find.textContaining('nicht gekoppelt hast'), findsOneWidget);
    await tippen(find.text('Zweites Gerät abmelden'));
    await tippen(find.text('Abmelden'));
    expect(find.textContaining('keine Verbindung'), findsOneWidget);
    await aufhoeren(tester, v);
  });

  testWidgets('Am zweiten Gerät: abmelden statt löschen und sichern',
      (tester) async {
    final krypto = (await tester.runAsync(() async {
      final erstes = await Krypto.neu(Tresor.imSpeicher());
      return Krypto.laden(Tresor.imSpeicher(erstes.fuerZweites().eintraege))!;
    }))!;
    final v = _MitServer()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(MaterialApp(
      home: EinstellungenSeite(
        konto: testKonto(krypto),
        verbindung: v,
        onKontoGeaendert: (_) async {},
        onAbmelden: () async {},
      ),
    ));
    await tester.pump();
    expect(find.text('Konto sichern'), findsNothing);
    expect(find.text('Zweites Gerät'), findsNothing);
    await tester.scrollUntilVisible(find.text('Dieses Gerät abmelden'), 200);
    expect(find.text('Konto löschen'), findsNothing);
    await tester.tap(find.text('Dieses Gerät abmelden'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Auf deinem ersten Gerät'), findsOneWidget);
    await tester.tap(find.text('Abmelden'));
    await tester.pumpAndSettle();
    expect(find.textContaining('mit dem Server verbunden sein'), findsOneWidget);
    await aufhoeren(tester, v);
  });

  testWidgets('Leerer Chat: wer ihn lesen kann', (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    expect(find.textContaining('könnt nur ihr beide lesen'), findsOneWidget);
    await aufhoeren(tester, v);
  });

  testWidgets('Links: antippen, Warnung, öffnen oder kopieren', (tester) async {
    const text = 'Schau :fuchs: https://example.org/a?b=1. '
        'Nicht javascript:alert(1) oder https://bank.at@boese.ru/x';
    final krypto = (await tester.runAsync(() {
      final jetzt = DateTime.now().toUtc();
      return Krypto.neu(Tresor.imSpeicher({
        'chat/$partner/nachricht-0': Uint8List.fromList(utf8.encode(jsonEncode(
          Nachricht(
            id: 'nachricht-0',
            nr: 0,
            eigene: false,
            text: text,
            zeit: jetzt,
            ablauf: jetzt.add(Frist.laengste),
          ).zuJson(),
        ))),
      }));
    }))!;
    final geoeffnet = <Object?>[];
    final kopiert = <Object?>[];
    final bote = tester.binding.defaultBinaryMessenger;
    const kanal = MethodChannel('fuchsbau/melder');
    bote
      ..setMockMethodCallHandler(kanal, (ruf) async {
        if (ruf.method == 'webseite') geoeffnet.add(ruf.arguments);
        return ruf.method == 'webseite';
      })
      ..setMockMethodCallHandler(SystemChannels.platform, (ruf) async {
        if (ruf.method == 'Clipboard.setData') {
          kopiert.add((ruf.arguments as Map)['text']);
        }
        return null;
      });
    addTearDown(() => bote
      ..setMockMethodCallHandler(kanal, null)
      ..setMockMethodCallHandler(SystemChannels.platform, null));
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);

    final link = find.textRange.ofSubstring('https://example.org/a?b=1');
    await tester.tapOnText(link);
    await tester.pumpAndSettle();
    expect(find.text('example.org'), findsOneWidget);
    expect(find.textContaining('Achtung:'), findsNothing);
    expect(geoeffnet, isEmpty); // erst nach dem Ja
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect([...geoeffnet, ...kopiert], isEmpty);

    await tester.tapOnText(link);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link kopieren'));
    await tester.pumpAndSettle();
    expect(kopiert, ['https://example.org/a?b=1']);
    expect(geoeffnet, isEmpty);

    await tester.tapOnText(link);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Öffnen'));
    await tester.pumpAndSettle();
    expect(geoeffnet, ['https://example.org/a?b=1']);

    // Auf allem anderen passiert nichts.
    for (final anderes in ['Schau', 'javascript', 'boese.ru']) {
      await tester.tapOnText(find.textRange.ofSubstring(anderes));
      await tester.pumpAndSettle();
      expect(find.text('Du verlässt den Fuchsbau'), findsNothing, reason: anderes);
    }
    await aufhoeren(tester, v);
  });

  testWidgets('Farben: wählen, gilt sofort überall und bleibt', (tester) async {
    addTearDown(() => Farben.schema = Farbschema.fuchsbau);
    tester.view
      ..physicalSize = const Size(800, 1600) // Alle auf einmal zu sehen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final konto = testKonto(krypto);
    final v = _MitKontakt()..starten(konto, krypto);
    final farben = ValueNotifier(Farben.schema);
    // Dasselbe macht main.dart.
    v.addListener(() {
      if (farbenWechseln(v.design)) farben.value = Farben.schema;
    });
    await tester.pumpWidget(ValueListenableBuilder(
      valueListenable: farben,
      builder: (_, _, _) => MaterialApp(
        theme: fuchsbauDesign(),
        home: ChatSeite(verbindung: v, partner: partner),
      ),
    ));
    await warten(tester);
    bool leiste(Farbschema schema) => tester
        .widgetList<Container>(find.byType(Container, skipOffstage: false))
        .any((c) => c.color == schema.leiste);
    expect(leiste(Farbschema.fuchsbau), isTrue);
    unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(builder: (_) => DesignSeite(verbindung: v)),
        ));
    await tester.pumpAndSettle();
    for (final schema in Farbschema.values.reversed) {
      await tester.tap(find.text(schema.text));
      await warten(tester);
      await tester.pumpAndSettle();
      expect(v.design, schema);
      // Auch die Seite darunter hat schon die neuen Farben.
      expect(leiste(schema), isTrue, reason: schema.text);
      final design = Theme.of(tester.element(find.byType(DesignSeite)));
      expect(design.colorScheme.primary, schema.akzent);
      expect(design.scaffoldBackgroundColor, schema.hintergrund);
    }
    await v.designSetzen(Farbschema.axolotl);
    final danach = Verbindung()..starten(konto, krypto);
    expect(danach.design, Farbschema.axolotl);
    danach.allesVergessen();
    expect(danach.design, Farbschema.fuchsbau);
    danach.beenden();
    await aufhoeren(tester, v);
  });

  testWidgets('Sprache: wählen, gilt sofort überall und bleibt', (tester) async {
    addTearDown(() => spracheAnwenden(Sprache.deutsch));
    final gesagt = <Object?>[];
    const kanal = MethodChannel('fuchsbau/sprache');
    final bote = tester.binding.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      gesagt.add(ruf.arguments);
      return null;
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.platformDispatcher.localeTestValue = const Locale('de');
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final konto = testKonto(krypto);
    final v = _MitKontakt()..starten(konto, krypto);
    void anwenden() => spracheAnwenden(v.sprache); // Dasselbe macht main.dart.
    v.addListener(anwenden);
    addTearDown(() => v.removeListener(anwenden));
    anwenden();
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(
            builder: (_) => EinstellungenSeite(
              konto: konto,
              verbindung: v,
              onKontoGeaendert: (_) async {},
              onAbmelden: () async {},
            ),
          ),
        ));
    await tester.pumpAndSettle();
    Future<void> waehlen(String zeile, Sprache wahl) async {
      await tester.scrollUntilVisible(find.text(zeile), 100,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text(zeile));
      await tester.pumpAndSettle();
      await tester.tap(find.text(zeile));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(RadioListTile<Sprache>, wahl.text));
      await tester.pumpAndSettle();
      await warten(tester);
      expect(v.sprache, wahl);
    }

    await waehlen('Sprache', Sprache.englisch);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Sprache'), findsNothing);
    // Auch der Chat darunter.
    expect(find.text('Message', skipOffstage: false), findsOneWidget);
    expect(find.text('Nachricht', skipOffstage: false), findsNothing);
    await waehlen('Language', Sprache.deutsch);
    expect(find.text('Nachricht', skipOffstage: false), findsOneWidget);
    await waehlen('Sprache', Sprache.automatisch);
    expect(aufEnglisch, isFalse);
    // Jemand stellt das Handy um.
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    anwenden();
    await tester.pump();
    expect(find.text('Language'), findsOneWidget);
    await warten(tester);
    // Android und Windows wissen Bescheid, auch gleich nach dem Start.
    expect(gesagt, [false, true, false, true]);

    await v.spracheSetzen(Sprache.deutsch);
    final danach = Verbindung()..starten(konto, krypto);
    expect(danach.sprache, Sprache.deutsch);
    danach.allesVergessen();
    expect(danach.sprache, Sprache.automatisch);
    danach.beenden();
    v.removeListener(anwenden);
    await aufhoeren(tester, v);
  });

  test('Farben: Jede Schrift ist gut zu lesen', () {
    double kontrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
      return x > y ? x / y : y / x;
    }

    for (final s in Farbschema.values) {
      for (final (schrift, grund) in [
        (Colors.white, s.eigeneBlase),
        (Colors.white, s.fremdeBlase),
        (s.akzent, s.hintergrund),
        (s.akzent, s.leiste),
        (s.akzent, s.karte),
        (s.akzent, s.fremdeBlase),
        (s.aufAkzent, s.akzent),
        for (final grund in [s.hintergrund, s.leiste, s.karte]) ...[
          (Farben.leise, grund),
          (Farben.warnung, grund),
          (Farben.minze, grund),
        ],
      ]) {
        expect(kontrast(schrift, grund), greaterThan(4.5),
            reason: '${s.text}: $schrift auf $grund');
      }
    }
  });

  testWidgets('Schriftgröße: wählen, gilt überall und bleibt', (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final konto = testKonto(krypto);
    final v = Verbindung()..starten(konto, krypto);
    final schrift = ValueNotifier(v.schrift);
    v.addListener(() => schrift.value = v.schrift);
    await tester.pumpWidget(MaterialApp(
      builder: (_, app) => SchriftSchicht(schrift: schrift, child: app!),
      home: EinstellungenSeite(
        konto: konto,
        verbindung: v,
        onKontoGeaendert: (_) async {},
        onAbmelden: () async {},
      ),
    ));
    double hoehe(String text) => tester.getSize(find.text(text)).height;
    final vorher = hoehe('Einstellungen');
    await tester.scrollUntilVisible(find.text('Schriftgröße'), 100);
    expect(find.text('Normal'), findsOneWidget);
    await tester.tap(find.text('Schriftgröße'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopRight(find.byType(Slider)) + const Offset(-25, 20));
    await warten(tester);
    await tester.pumpAndSettle();
    expect(find.text('Sehr groß'), findsOneWidget);
    expect(v.schrift, Schrift.sehrGross);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Sehr groß'), findsOneWidget);
    expect(hoehe('Einstellungen'), greaterThan(vorher * 1.2));
    // Auch nach einem Neustart.
    final danach = Verbindung()..starten(konto, krypto);
    expect(danach.schrift, Schrift.sehrGross);
    danach.allesVergessen();
    expect(danach.schrift, Schrift.normal);
    danach.beenden();
    await aufhoeren(tester, v);
  });

  test('Schriftgröße: höchstens doppelt, außer das Gerät will mehr', () {
    double mal(Schrift s, double geraet) =>
        s.anwenden(TextScaler.linear(geraet)).scale(10) / 10;
    expect(mal(Schrift.normal, 1.3), closeTo(1.3, 0.001));
    expect(mal(Schrift.gross, 1), closeTo(1.3, 0.001));
    expect(mal(Schrift.klein, 2), closeTo(1.7, 0.001));
    expect(mal(Schrift.sehrGross, 1.8), closeTo(2, 0.001));
    expect(mal(Schrift.sehrGross, 3), closeTo(3, 0.001));
  });

  testWidgets('Datenschutz: schon vor dem Konto lesbar', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: StartSeite(
        onAnlegen: (_, _, _, _) async {},
        onZurueckholen: (_, _) async {},
        onKoppeln: (_) async {},
      ),
    ));
    await tester.ensureVisible(find.text('Datenschutz'));
    await tester.tap(find.text('Datenschutz'));
    await tester.pumpAndSettle();
    expect(find.text('Was der Server speichert'), findsOneWidget);
    String? kopiert;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (aufruf) async {
      if (aufruf.method == 'Clipboard.setData') {
        kopiert = (aufruf.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.scrollUntilVisible(find.text(DatenschutzSeite.kontakt), 300);
    await tester.pumpAndSettle();
    await tester.tap(find.text(DatenschutzSeite.kontakt));
    await tester.pump();
    expect(kopiert, 'fuchsbau.chat@gmail.com');
  });

  testWidgets('Eingefügte Einladung füllt alle Felder', (tester) async {
    (Uri, String, String, String)? angelegt;
    await tester.pumpWidget(MaterialApp(
      home: StartSeite(
        onAnlegen: (a, s, e, n) async => angelegt = (a, s, e, n),
        onZurueckholen: (_, _) async {},
        onKoppeln: (_) async {},
      ),
    ));
    final felder = find.byType(TextField);
    await tester.enterText(felder.at(0), 'Fabian');
    await tester.tap(find.text('Konto anlegen'), warnIfMissed: false);
    await tester.pump();
    expect(angelegt, isNull); // ohne Einladung geht nichts
    await tester.enterText(
      felder.at(1),
      'fuchsbau://chat.example.org:8765/SRV-7K2M-9QXD-4TRW-H6PA/EIN-AAAA-BBBB-CCCC-DDDD',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Konto anlegen'));
    await tester.pump();
    await tester.tap(find.text('Konto anlegen'));
    await tester.pump();
    expect(angelegt, (
      Uri.parse('wss://chat.example.org:8765'),
      'SRV-7K2M-9QXD-4TRW-H6PA',
      'EIN-AAAA-BBBB-CCCC-DDDD',
      'Fabian',
    ));
  });

  testWidgets('Bild: erst nach dem Antippen zu sehen, danach weg', (tester) async {
    final krypto = (await tester.runAsync(() async {
      final jetzt = DateTime.now().toUtc();
      final foto = bildSaeubern(
        File('assets/bilder/hintergrund_handy.png').readAsBytesSync(),
      );
      final tresor = Tresor.imSpeicher();
      final d = await Dateien(tresor.dateiOrdner)
          .ablegen(partner, 'bild', foto.bytes);
      final krypto = await Krypto.neu(tresor);
      await tresor.transaktion(() async => tresor.schreiben(
            'chat/$partner/bild',
            utf8.encode(jsonEncode(Nachricht(
              id: 'bild',
              nr: 1,
              eigene: false,
              text: '',
              zeit: jetzt,
              ablauf: jetzt.add(Frist.laengste),
              anhang: Bild(
                schluessel: d.schluessel,
                stuecke: d.stuecke,
                groesse: foto.bytes.length,
                da: true,
                breite: foto.breite,
                hoehe: foto.hoehe,
              ),
            ).zuJson())),
          ));
      return krypto;
    }))!;
    addTearDown(() => krypto.tresor.dateiOrdner.deleteSync(recursive: true));
    final v = Verbindung()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    final gemalt = find.byWidgetPredicate((w) => w is RawImage && w.image != null);
    // Im Chat ist weder das Bild zu sehen, noch gilt es als gelesen.
    expect(find.byType(BildAnzeige), findsNothing);
    expect(v.ungelesen(partner), 1);

    await tester.tap(find.text('Bild ansehen'));
    for (var i = 0; i < 100 && gemalt.evaluate().isEmpty; i++) {
      // Nie zu sehen, ohne dass die Zeit schon läuft.
      await warten(tester);
    }
    expect(gemalt, findsOneWidget);
    expect(v.chat(partner).single.gesehen, isTrue);
    expect(find.textContaining('Löscht sich in'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await warten(tester);
    expect(v.chat(partner), isEmpty);
    expect(find.text('Bild ansehen'), findsNothing);
    expect(krypto.tresor.dateiOrdner.listSync(), isEmpty);
    await aufhoeren(tester, v);
  });

  testWidgets('Profilbild: aussuchen, zuschneiden, entfernen', (tester) async {
    final antworten = <Object?>[
      null, // nichts ausgesucht
      Uint8List.fromList(utf8.encode('kein Bild')),
      File('assets/bilder/hintergrund_handy.png').readAsBytesSync(),
    ];
    const kanal = MethodChannel('fuchsbau/bilder');
    final bote = tester.binding.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (_) async => antworten.removeAt(0));
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final konto = testKonto(krypto);
    final v = Verbindung()..starten(konto, krypto);
    Future<void> oeffnen() => tester.pumpWidget(MaterialApp(
          key: UniqueKey(),
          home: ProfilSeite(konto: konto, verbindung: v),
        ));

    await oeffnen();
    expect(find.text('Bild entfernen'), findsNothing);
    await tester.tap(find.text('Bild auswählen'));
    await warten(tester);
    expect(find.text('Übernehmen'), findsNothing);
    await tester.tap(find.text('Bild auswählen'));
    await warten(tester);
    expect(find.textContaining('Format geht noch nicht'), findsOneWidget);
    await tester.tap(find.text('Bild auswählen'));
    for (var i = 0; i < 30 && find.text('Übernehmen').evaluate().isEmpty; i++) {
      await warten(tester);
    }
    // Das Hochformat lässt sich nach oben schieben, aber nicht aus dem Rahmen.
    final foto = find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage);
    final rahmen = tester.getRect(find.byType(InteractiveViewer));
    final vorher = tester.getRect(foto);
    expect(vorher.width, closeTo(rahmen.width, 0.01));
    await tester.drag(find.byType(InteractiveViewer), const Offset(0, 5000));
    await tester.pumpAndSettle();
    expect(tester.getRect(foto).top, closeTo(rahmen.top, 0.01));
    expect(vorher.top, lessThan(rahmen.top));

    // Zeichnen und Speichern passieren in echter Zeit.
    await tester.tap(find.text('Übernehmen'));
    for (var i = 0; i < 30 && v.profilbild(konto.code) == null; i++) {
      await warten(tester);
    }
    final bild = bildSaeubern(v.profilbild(konto.code)!);
    expect((bild.breite, bild.hoehe), (160, 160));

    await oeffnen();
    await tester.tap(find.text('Bild entfernen'));
    await warten(tester);
    expect(v.profilbild(konto.code), isNull);
    await aufhoeren(tester, v);
  });

  testWidgets('Name: Der Haken sagt immer, was passiert ist', (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final konto = testKonto(krypto);
    final v = _MitServer()..starten(konto, krypto);
    // Wie in echt: Die Hauptseite liegt darunter und zeigt die Meldungen.
    await tester.pumpWidget(MaterialApp(
      home: KontakteSeite(
        konto: konto,
        verbindung: v,
        onKontoGeaendert: (_) async {},
        onAbmelden: () async {},
      ),
    ));
    await warten(tester);
    if (find.text('Alles klar').evaluate().isNotEmpty) {
      await tester.tap(find.text('Alles klar'));
      await tester.pumpAndSettle();
    }
    unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(
            builder: (_) => ProfilSeite(konto: konto, verbindung: v),
          ),
        ));
    await tester.pumpAndSettle();

    Future<void> tippen(String name, String meldung) async {
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.byTooltip('Namen speichern'));
      await warten(tester);
      expect(find.textContaining(meldung), findsOneWidget);
      await tester.pump(const Duration(seconds: 5)); // Die Meldung geht wieder.
      await tester.pumpAndSettle();
    }

    await tippen('  ', 'Bitte gib einen Namen ein.');
    await tippen('Test', 'So heißt du schon.');
    await tippen('Fuchs', 'keine Verbindung');
    v.antwortet = true;
    await tippen(' Fuchs ', 'Du heißt jetzt Fuchs.');
    await aufhoeren(tester, v);
  });

  testWidgets('Status einstellen und im Chat sehen', (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher({
          'status/$partner':
              Statusliste.packen(const Status(Lage.nichtStoeren, 'Prüfung'))!,
        }))))!;
    final konto = testKonto(krypto);
    final v = _MitKontakt()..starten(konto, krypto);
    await tester.pumpWidget(MaterialApp(
      home: EinstellungenSeite(
        konto: konto,
        verbindung: v,
        onKontoGeaendert: (_) async {},
        onAbmelden: () async {},
      ),
    ));
    expect(find.text('online'), findsOneWidget);
    await tester.tap(find.text('Status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('abwesend'));
    await tester.enterText(find.byType(TextField), 'Im Kino');
    await tester.pump();
    await tester.ensureVisible(find.text('Speichern'));
    await tester.tap(find.text('Speichern'));
    await warten(tester);
    await tester.pumpAndSettle();
    expect(find.text('abwesend · Im Kino'), findsOneWidget);
    expect(v.meinStatus.lage, Lage.abwesend);

    // Ohne Browser wird die Adresse kopiert.
    await tester.scrollUntilVisible(find.text('Quellcode'), 100);
    await tester.ensureVisible(find.text('Quellcode'));
    await tester.pump();
    await tester.tap(find.text('Quellcode'));
    await warten(tester);
    expect(find.textContaining('Adresse ist kopiert'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    v.verbunden = true;
    await v.fristSetzen(partner, Frist.stunden24);
    await warten(tester);
    expect(find.text('nicht stören · Prüfung'), findsOneWidget);
    await aufhoeren(tester, v);
  });

  testWidgets('Smileys: aussuchen, löschen, abschicken', (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await tester.enterText(find.byType(TextField), 'Hallo ');
    await tester.pump();
    expect(find.byTooltip('Bild, Video oder Dokument senden'), findsNothing); // macht Platz
    await tester.tap(find.byTooltip('Smileys'));
    await tester.pumpAndSettle();
    Finder smiley(String name) => find.descendant(
          of: find.byType(GridView),
          matching: find.bySemanticsLabel('Smiley $name'),
        );
    final gitter = find.descendant(
      of: find.byType(GridView),
      matching: find.byType(Scrollable),
    );
    await tester.tap(smiley('fuchs cool'));
    await tester.tap(smiley('fuchs cool'));
    await tester.scrollUntilVisible(smiley('revolver'), 40, scrollable: gitter);
    await tester.ensureVisible(smiley('revolver'));
    await tester.pump();
    await tester.tap(smiley('revolver'));
    await tester.pump();
    // Im Feld ist jeder ein Bild und mit einem Druck wieder weg.
    final imFeld = find.descendant(
      of: find.byType(TextField),
      matching: find.byType(SmileyBild),
    );
    expect(imFeld, findsNWidgets(3));
    await tester.tap(find.byTooltip('Löschen'));
    await tester.pump();
    expect(imFeld, findsNWidgets(2));
    // Die gewöhnlichen gibt es auch.
    await tester.tap(find.text('👍'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('👎'));
    await tester.pump();

    v.fehler = 'Gerade geht es nicht.';
    await tester.tap(find.byTooltip('Senden'));
    await tester.pump();
    expect(v.gesendetes, ['Hallo :fuchs_cool::fuchs_cool:👎']);
    expect(imFeld, findsNWidgets(2)); // Es ging nichts verloren.
    v.fehler = null;
    await tester.tap(find.byTooltip('Senden'));
    await tester.pump();
    expect(v.gesendetes, hasLength(2));
    expect(imFeld, findsNothing);

    // „Zurück“ schließt zuerst die Auswahl, und die Tastatur verdrängt sie.
    expect(find.byType(SmileyAuswahl), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(SmileyAuswahl), findsNothing);
    await tester.tap(find.byTooltip('Smileys'));
    await tester.pump();
    await tester.showKeyboard(find.byType(TextField));
    await tester.pump();
    expect(find.byType(SmileyAuswahl), findsNothing);
    await aufhoeren(tester, v);
  });

  testWidgets('Eigene Nachrichten markieren und die Löschfrist ändern',
      (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher({
          for (final (i, eigene) in [true, true, false].indexed)
            'chat/$partner/nachricht-$i': utf8.encode(jsonEncode(Nachricht(
              id: 'nachricht-$i',
              nr: i,
              eigene: eigene,
              text: 'Text $i',
              zeit: DateTime.now().toUtc(),
              ablauf: DateTime.now().toUtc().add(Frist.laengste),
              stand: Stand.zugestellt,
            ).zuJson())),
        }))))!;
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    // Bei einer fremden kann man nur antworten, nicht die Frist ändern.
    await tester.longPress(find.text('Text 2', findRichText: true));
    await tester.pump();
    expect(find.byTooltip('Antworten'), findsOneWidget);
    expect(find.byTooltip('Löschfrist der markierten ändern'), findsNothing);
    await tester.tap(find.byTooltip('Nichts markieren'));
    await tester.pump();
    expect(find.textContaining('markiert'), findsNothing);
    await tester.showKeyboard(find.byType(TextField));
    await tester.longPress(find.text('Text 0', findRichText: true));
    await tester.pump();
    expect(find.text('1 markiert'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse); // keine Tastatur mehr
    // Jetzt reicht antippen, auch zum Abwählen, und „Zurück“ hört auf.
    await tester.tap(find.text('Text 1', findRichText: true), warnIfMissed: false);
    await tester.pump();
    expect(find.text('2 markiert'), findsOneWidget);
    expect(find.byTooltip('Antworten'), findsNothing); // geht nur auf eine
    await tester.tap(find.text('Text 0', findRichText: true), warnIfMissed: false);
    await tester.pump();
    expect(find.text('1 markiert'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Anna'), findsOneWidget);
    // Am PC geht auch die rechte Maustaste.
    await tester.tap(find.text('Text 1', findRichText: true),
        buttons: kSecondaryButton);
    await tester.pump();
    await tester.tap(find.byTooltip('Löschfrist der markierten ändern'));
    await tester.pumpAndSettle();
    final schon = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '24 Stunden nach dem Absenden'),
    );
    expect(schon.enabled, isFalse); // So ist es ja schon.
    await tester.tap(find.text('Nach 1 Stunde'));
    await tester.pump();
    expect(find.text('Anna'), findsOneWidget);
    await warten(tester);
    expect(v.geaendert, ['nachricht-1 stunde1']);
    expect(find.text('Löschfrist geändert.'), findsOneWidget);
    await aufhoeren(tester, v);
  });

  /// Räumt die Meldung unten weg. Sie liegt über dem Eingabefeld.
  Future<void> meldungWeg(WidgetTester tester) async {
    ScaffoldMessenger.of(tester.element(find.byType(ChatSeite)))
        .clearSnackBars();
    await tester.pumpAndSettle();
  }

  Uint8List eintrag(Nachricht n) => utf8.encode(jsonEncode(n.zuJson()));
  Nachricht nachricht(
    int nr, {
    bool eigene = false,
    bool nachLesen = false,
    Anhang? anhang,
    String? antwortAuf,
  }) =>
      Nachricht(
        id: 'nachricht-$nr',
        nr: nr,
        eigene: eigene,
        text: anhang == null ? 'Text $nr' : '',
        zeit: DateTime.now().toUtc(),
        ablauf: DateTime.now().toUtc().add(Frist.laengste),
        stand: Stand.zugestellt,
        nachLesen: nachLesen,
        anhang: anhang,
        antwortAuf: antwortAuf,
      );

  testWidgets('Antworten: wischen, senden, abbrechen, Fehler', (tester) async {
    tester.view.physicalSize = const Size(2400, 4800); // Platz für alle
    addTearDown(tester.view.reset);
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher({
          for (final n in [
            nachricht(0),
            nachricht(1, eigene: true),
            nachricht(2, antwortAuf: 'nachricht-1'),
            nachricht(3, antwortAuf: 'gibt-es-nicht-mehr'),
            nachricht(4, nachLesen: true),
            nachricht(5, eigene: true, antwortAuf: 'nachricht-4'),
          ])
            'chat/$partner/${n.id}': eintrag(n),
        }))))!;
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    Finder text(String t) => find.text(t, findRichText: true);
    // Das Zitat in Nachricht 2 zeigt, wer was geschrieben hat.
    expect(find.text('Du'), findsOneWidget);
    expect(text('Text 1'), findsNWidgets(2));
    expect(text('Diese Nachricht hat sich schon gelöscht.'), findsOneWidget);
    // Was noch nicht als gelesen gilt, verrät auch das Zitat nicht.
    expect(text('Noch nicht gelesen'), findsOneWidget);
    expect(text('Text 4'), findsOneWidget);

    // Nach links wischen macht nichts, nach rechts antwortet.
    await tester.fling(text('Text 0'), const Offset(-200, 0), 1000);
    await tester.pump();
    expect(find.byTooltip('Nicht antworten'), findsNothing);
    await tester.fling(text('Text 0'), const Offset(200, 0), 1000);
    await tester.pump();
    expect(find.byTooltip('Nicht antworten'), findsOneWidget);
    expect(text('Text 0'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Nicht antworten'));
    await tester.pump();
    expect(text('Text 0'), findsOneWidget);

    // Über das Markieren geht es auch. Klappt das Senden nicht, bleibt alles.
    await tester.longPress(text('Text 0'));
    await tester.pump();
    await tester.tap(find.byTooltip('Antworten'));
    await tester.pumpAndSettle();
    expect(find.text('Anna'), findsWidgets); // nichts mehr markiert
    expect(tester.testTextInput.isVisible, isTrue);
    v.fehler = 'Kein Netz.';
    await tester.enterText(find.byType(TextField), 'Ja');
    await tester.pump();
    await tester.tap(find.byTooltip('Senden'));
    await tester.pump();
    expect(find.text('Kein Netz.'), findsOneWidget);
    expect(find.byTooltip('Nicht antworten'), findsOneWidget);
    v.fehler = null;
    await meldungWeg(tester);
    await tester.tap(find.byTooltip('Senden'));
    await tester.pump();
    expect(find.byTooltip('Nicht antworten'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Und noch was');
    await tester.pump();
    await tester.tap(find.byTooltip('Senden'));
    await tester.pump();
    expect(v.gesendetes, [
      'Ja -> nachricht-0',
      'Ja -> nachricht-0',
      'Und noch was',
    ]);
    await aufhoeren(tester, v);
  });

  testWidgets('Dokument: auswählen, prüfen, senden, speichern', (tester) async {
    final bote = tester.binding.defaultBinaryMessenger;
    const kanal = MethodChannel('fuchsbau/datei');
    final pdf = File('test/daten/latex.pdf').readAsBytesSync();
    final antworten = <Object?>[
      null, // nichts ausgesucht
      PlatformException(code: 'datei'),
      {'name': 'spiel.exe', 'inhalt': utf8.encode('MZ Programm')},
      {
        'name': 'x.pdf',
        'inhalt': latin1.encode('%PDF-1.7 1 0 obj << /S /JavaScript >> endobj'),
      },
      {'name': 'Mein Plan.PDF', 'inhalt': pdf},
      {'name': 'Mein Plan.PDF', 'inhalt': pdf},
    ];
    final gespeichert = <Map<Object?, Object?>>[];
    var speichern = false;
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      final was = ruf.arguments as Map<Object?, Object?>;
      if (ruf.method == 'speichern') {
        if (speichern) gespeichert.add(was);
        return speichern;
      }
      expect(was['sorte'], ['PDF, Word oder Excel', '*.pdf;*.docx;*.xlsx']);
      final a = antworten.removeAt(0);
      if (a is PlatformException) throw a;
      return a;
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));

    final krypto = (await tester.runAsync(() async {
      final tresor = Tresor.imSpeicher();
      final krypto = await Krypto.neu(tresor);
      for (final (nr, inhalt) in [
        (0, pdf),
        (1, latin1.encode('%PDF-1.7 1 0 obj << /S /Launch >> endobj')),
      ]) {
        final d = await Dateien(tresor.dateiOrdner)
            .ablegen(partner, 'nachricht-$nr', inhalt);
        final n = nachricht(
          nr,
          nachLesen: true,
          anhang: Dokument(
            schluessel: d.schluessel,
            stuecke: d.stuecke,
            groesse: inhalt.length,
            da: true,
            name: 'Datei $nr.pdf',
            format: Dokumentart.pdf,
          ),
        );
        await tresor.transaktion(
          () async => tresor.schreiben('chat/$partner/${n.id}', eintrag(n)),
        );
      }
      return krypto;
    }))!;
    addTearDown(() => krypto.tresor.dateiOrdner.deleteSync(recursive: true));
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    expect(v.gesehen, isEmpty); // erst nach dem Speichern

    for (final (meldung, knopf) in [
      (null, null),
      ('konnte nicht geöffnet werden', null),
      ('Erlaubt sind PDF', null),
      ('JavaScript', null),
      (null, 'Abbrechen'),
      (null, 'Senden'),
    ]) {
      await meldungWeg(tester);
      await tester.tap(find.byTooltip('Bild, Video oder Dokument senden'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dokument (PDF, Word, Excel)'));
      await tester.pump(const Duration(seconds: 1));
      await warten(tester);
      if (meldung != null) expect(find.textContaining(meldung), findsOneWidget);
      if (knopf == null) {
        expect(find.byType(AlertDialog), findsNothing);
      } else {
        for (var i = 0; i < 20 && find.text(knopf).evaluate().isEmpty; i++) {
          await warten(tester);
        }
        expect(find.textContaining('Mein Plan.pdf'), findsOneWidget);
        expect(v.dokumente, isEmpty);
        await tester.tap(find.text(knopf));
        await tester.pumpAndSettle();
      }
    }
    expect(v.dokumente.single.name, 'Mein Plan.pdf');
    expect(v.dokumente.single.bytes, pdf);

    Future<void> sichern(String name) async {
      await meldungWeg(tester);
      await tester.ensureVisible(find.text(name));
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.textContaining('NICHT mehr von selbst'), findsOneWidget);
      await tester.tap(find.text('Speichern'));
      // Nicht zu lange: Die Meldung verschwindet nach vier Sekunden wieder.
      for (var i = 0; i < 5 && find.byType(SnackBar).evaluate().isEmpty; i++) {
        await warten(tester);
      }
    }

    await sichern('Datei 1.pdf');
    expect(find.textContaining('gesperrt'), findsOneWidget);
    await sichern('Datei 0.pdf'); // im Fenster dann doch abgebrochen
    expect((gespeichert, v.gesehen).toString(), '([], [])');
    speichern = true;
    await sichern('Datei 0.pdf');
    expect(find.text('Gespeichert.'), findsOneWidget);
    expect(gespeichert.single['name'], 'Datei 0.pdf');
    expect(gespeichert.single['inhalt'], pdf);
    expect(v.gesehen, ['nachricht-0']);
    await aufhoeren(tester, v);
  });

  testWidgets('Video: auswählen, kürzen, senden', (tester) async {
    final bote = tester.binding.defaultBinaryMessenger;
    const kanal = MethodChannel('fuchsbau/film');
    final film = File('test/daten/geheim.mp4').readAsBytesSync();
    Object? wahl;
    final rufe = <String>[];
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      rufe.add(ruf.method);
      switch (ruf.method) {
        case 'waehlen':
          final w = wahl;
          if (w is PlatformException) throw w;
          return w;
        case 'lesen':
          final [ab as int, anzahl as int] = ruf.arguments as List;
          return Uint8List.sublistView(film, ab, ab + anzahl);
      }
      return null;
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));

    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);

    Future<void> waehlen() async {
      await meldungWeg(tester);
      await tester.tap(find.byTooltip('Bild, Video oder Dokument senden'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Video'));
      await tester.pump(const Duration(seconds: 1));
      await warten(tester);
    }

    await waehlen(); // doch nicht
    expect(find.byType(FilmSeite), findsNothing);
    wahl = PlatformException(code: 'x', message: 'Liegt es nur in der Cloud?');
    await waehlen();
    expect(find.textContaining('in der Cloud'), findsOneWidget);
    wahl = {'laenge': 1000, 'verkleinerbar': true}; // abgeschnitten
    await waehlen();
    expect(find.byType(FilmSeite), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(rufe.where((r) => r == 'freigeben'), hasLength(3));

    // Unverändert, aber erst klappt das Senden nicht.
    wahl = {'laenge': film.length, 'verkleinerbar': true};
    await waehlen();
    expect(find.text('Video an Anna'), findsOneWidget);
    expect(find.text('Länge 0:04'), findsOneWidget);
    expect(find.textContaining('Ort, Datum'), findsOneWidget);
    v.fehler = 'Gerade ist niemand da.';
    await tester.enterText(find.byType(TextField), ' Schau ');
    await tester.tap(find.byTooltip('Video senden'));
    await warten(tester);
    expect(find.byType(FilmSeite), findsOneWidget); // noch nichts verloren
    expect(find.text('Gerade ist niemand da.'), findsOneWidget);
    v.fehler = null;

    // Den Anfang nach rechts ziehen: Er springt zu einer möglichen Stelle.
    final leiste = tester.getRect(find.byType(RangeSlider));
    await tester.dragFrom(
      Offset(leiste.left + 24, leiste.center.dy),
      Offset((leiste.width - 48) * 0.45, 0),
    );
    await warten(tester);
    expect(find.text('Von 0:02'), findsOneWidget);
    expect(find.text('Länge 0:02'), findsOneWidget);
    expect(rufe, contains('standbild'));
    ScaffoldMessenger.of(tester.element(find.byType(FilmSeite))).clearSnackBars();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Video senden'));
    for (var i = 0; i < 5; i++) {
      await warten(tester);
    }
    await tester.pumpAndSettle();
    expect(find.byType(FilmSeite), findsNothing);
    expect(v.videos.single.text, 'Schau');
    expect(v.videos.single.dauer, const Duration(seconds: 2));
    expect(latin1.decode(v.videos.single.bytes), isNot(contains('GEHEIM')));
    expect(rufe, isNot(contains('verkleinern')));
    await aufhoeren(tester, v);
  });

  testWidgets('Video verkleinern: Auftrag stimmt, der Ton bleibt', (tester) async {
    final bote = tester.binding.defaultBinaryMessenger;
    const kanal = MethodChannel('fuchsbau/film');
    Map<Object?, Object?>? auftrag;
    final bereit = Completer<int?>();
    late Uint8List klein;
    final gesendet = <SauberesVideo>[];
    final film = (await tester.runAsync(() async {
      // Tut so, als wäre es ein großes Video.
      final roh = File('test/daten/geheim.mp4').readAsBytesSync();
      final d = ByteData.sublistView(roh);
      for (var i = 0; i + 82 < roh.length; i++) {
        if (latin1.decode(roh.sublist(i, i + 4)) == 'avc1' && d.getUint16(i + 28) == 192) {
          d
            ..setUint16(i + 28, 3840)
            ..setUint16(i + 30, 2160);
        }
      }
      final f = await Film.lesen(BytesQuelle(roh));
      final s = await f.saeubern();
      klein = await s.lesen(0, s.laenge);
      return f;
    }))!;
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      if (ruf.method == 'verkleinern') {
        auftrag = ruf.arguments as Map<Object?, Object?>;
        return bereit.future;
      }
      if (ruf.method == 'kleinLesen') {
        final [ab as int, anzahl as int] = ruf.arguments as List;
        return Uint8List.sublistView(klein, ab, ab + anzahl);
      }
      return null;
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    await tester.pumpWidget(MaterialApp(
      home: FilmSeite(
        film: film,
        verkleinerbar: true,
        empfaenger: 'Anna',
        senden: (video, _, _) async {
          gesendet.add(video);
          return null;
        },
      ),
    ));
    await tester.pump();
    final fullHd = find.textContaining('Full HD');
    await tester.scrollUntilVisible(fullHd, 100, scrollable: find.byType(Scrollable).first);
    await tester.tap(fullHd);
    await tester.pump();
    await tester.tap(find.byTooltip('Video senden'));
    await tester.pump();
    expect(find.textContaining('Wird verkleinert'), findsOneWidget);
    expect(find.text('Abbrechen'), findsOneWidget);
    // Hochkant gefilmt liegt das Bild trotzdem quer in der Datei.
    expect((auftrag!['breite'], auftrag!['hoehe']), (1920, 1080));
    expect((auftrag!['von'], auftrag!['bis']), (0, 4000000));
    bereit.complete(klein.length);
    await warten(tester);
    expect(gesendet.single.dauer, const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Video ansehen: erst laden, zählt erst, wenn es läuft', (tester) async {
    final bote = tester.binding.defaultBinaryMessenger;
    const kanal = MethodChannel('fuchsbau/film');
    final film = File('test/daten/geheim.mp4').readAsBytesSync();
    late int laenge;
    late Nachricht n;
    final krypto = (await tester.runAsync(() async {
      final tresor = Tresor.imSpeicher();
      final d = await Dateien(tresor.dateiOrdner).ablegen(partner, 'nachricht-1', film);
      // Ein Absender mit veränderter App: Das Video ist nicht gesäubert.
      n = nachricht(
        1,
        anhang: Videodatei(
          schluessel: d.schluessel,
          stuecke: d.stuecke,
          groesse: film.length,
          da: true,
          breite: 108,
          hoehe: 192,
          dauer: const Duration(seconds: 4),
        ),
      );
      final fehlt = nachricht(2, anhang: n.anhang!.fehlend());
      final krypto = await Krypto.neu(tresor);
      await tresor.transaktion(() async {
        for (final x in [n, fehlt]) {
          tresor.schreiben('chat/$partner/${x.id}', eintrag(x));
        }
      });
      laenge = (await (await Film.lesen(BytesQuelle(film))).saeubern()).laenge;
      return krypto;
    }))!;
    addTearDown(() => krypto.tresor.dateiOrdner.deleteSync(recursive: true));
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);

    /// Spielt das Gerät nach: fragt Dart und wartet auf die Antwort.
    Future<Object?> fragen(String was, [Object? mit]) async {
      final fertig = Completer<Object?>();
      await bote.handlePlatformMessage(
        kanal.name,
        kanal.codec.encodeMethodCall(MethodCall(was, mit)),
        (a) => fertig.complete(a == null ? null : kanal.codec.decodeEnvelope(a)),
      );
      return fertig.future;
    }

    Completer<void>? zu;
    final laengen = <Object?>[];
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      if (ruf.method == 'abspielen') {
        laengen.add(ruf.arguments);
        zu = Completer();
        await zu!.future;
      }
      if (ruf.method == 'schliessen' && !(zu?.isCompleted ?? true)) zu!.complete();
      return null;
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    expect(v.gesehen, isEmpty);
    expect(find.textContaining('0:04 · 56 KB'), findsNWidgets(2));

    await tester.tap(find.text('Video laden'));
    await warten(tester);
    expect(v.geholt, ['nachricht-2']);

    // Das Gerät kann es nicht: Dann ist nichts verloren.
    await tester.tap(find.text('Video ansehen'));
    await warten(tester);
    expect(laengen, [laenge]); // die gesäuberte Fassung
    zu!.completeError(PlatformException(code: 'film', message: 'Geht hier nicht.'));
    await warten(tester);
    expect(find.text('Geht hier nicht.'), findsOneWidget);
    expect(v.nachricht(partner, n.id)!.gesehen, isFalse);

    await meldungWeg(tester);
    await tester.tap(find.text('Video ansehen'));
    await warten(tester);
    final bytes = await tester.runAsync(() => fragen('daten', [0, laenge]));
    expect(latin1.decode(bytes! as Uint8List), isNot(contains('GEHEIM')));
    expect(v.nachricht(partner, n.id)!.gesehen, isFalse);
    expect(await tester.runAsync(() => fragen('bereit')), isTrue);
    await warten(tester);
    final jetzt = v.nachricht(partner, n.id)!;
    expect(jetzt.gesehen, isTrue);
    // Fünf Minuten und die Länge des Videos
    expect(v.rest(jetzt).inSeconds, inInclusiveRange(295, 304));

    // Löscht es sich, geht auch das Fenster zu.
    await tester.runAsync(() => v.chatGeschlossen());
    await warten(tester);
    expect(v.nachricht(partner, n.id), isNull);
    expect(zu!.isCompleted, isTrue);
    await aufhoeren(tester, v);
  });

  testWidgets('Sticker: anlegen, verschicken, löschen', (tester) async {
    final antworten = <Object?>[
      null, // nichts ausgesucht
      Uint8List.fromList(utf8.encode('kein Bild')),
      File('assets/bilder/hintergrund_handy.png').readAsBytesSync(),
    ];
    const kanal = MethodChannel('fuchsbau/bilder');
    final bote = tester.binding.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (_) async => antworten.removeAt(0));
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    addTearDown(() => krypto.tresor.dateiOrdner.deleteSync(recursive: true));
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await tester.tap(find.byTooltip('Smileys'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
    await tester.pumpAndSettle();
    final meiner = find.bySemanticsLabel('Eigener Sticker');
    for (final meldung in [null, 'Format geht noch nicht']) {
      await tester.tap(find.byTooltip('Neuer Sticker'));
      await warten(tester);
      expect(meiner, findsNothing);
      if (meldung != null) expect(find.textContaining(meldung), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Neuer Sticker'));
    for (var i = 0; i < 40 && meiner.evaluate().isEmpty; i++) {
      await warten(tester);
    }
    expect(meiner, findsOneWidget);

    await tester.tap(meiner);
    await warten(tester);
    expect(v.stickerNummern, v.sticker!.alle);

    await tester.longPress(meiner);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(meiner, findsOneWidget);
    await tester.longPress(meiner);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen'));
    await tester.pumpAndSettle();
    await warten(tester);
    expect(meiner, findsNothing);
    expect(v.sticker!.alle, isEmpty);
    await aufhoeren(tester, v);
  });

  testWidgets('Profil klappt auf, wenn man auf den Namen tippt', (tester) async {
    const fremder = 'FUX-3N5C-VWB2-P733-UX88';
    const id = 'Gruppe_AAAA-0001';
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final bild = Profilbilder.packen(
        Uint8List(160 * 160 * 4).buffer, 160, 160);
    await tester.runAsync(() => krypto.tresor.transaktion(() async {
          final jetzt = DateTime.now().toUtc();
          void schreiben(String name, Object json) => krypto.tresor
              .schreiben(name, utf8.encode(jsonEncode(json)));
          krypto.tresor.schreiben('profilbild/$partner', bild);
          schreiben('gruppe/$id', Gruppe(
            id: id,
            name: 'Runde',
            chef: partner,
            nr: 1,
            beigetreten: true,
            mitglieder: [
              const Mitglied(partner, 'Anna', Dabei.ja),
              Mitglied(krypto.code, 'Test', Dabei.ja),
              const Mitglied(fremder, 'Ben', Dabei.ja),
            ],
          ).zuJson());
          schreiben('chat/$id/nachricht-1', Nachricht(
            id: 'nachricht-1',
            nr: 1,
            eigene: false,
            text: 'Hallo',
            zeit: jetzt,
            ablauf: jetzt.add(Frist.laengste),
            von: fremder,
          ).zuJson());
        }));
    final v = Verbindung()..starten(testKonto(krypto), krypto);
    v.kontakte = const [
      Kontakt(code: partner, name: 'Anna', online: true, geprueft: true),
    ];
    final gross = find.byWidgetPredicate((w) => w is Profilbild && w.groesse > 200);
    Future<void> oeffnen(String chat) => tester.pumpWidget(MaterialApp(
          home: ChatSeite(key: ValueKey(chat), verbindung: v, partner: chat),
        ));

    await oeffnen(partner);
    await tester.tap(find.text('Anna'));
    await tester.pumpAndSettle();
    expect(tester.widget<Profilbild>(gross).bild, bild);
    expect(find.text(partner), findsOneWidget);
    expect(find.text('Kontaktanfrage senden'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(gross, findsNothing);

    // In einer Gruppe: Von Fremden gibt es kein Bild, aber eine Anfrage.
    await oeffnen(id);
    await tester.tap(find.text('~Ben'));
    await tester.pumpAndSettle();
    expect(tester.widget<Profilbild>(gross).bild, isNull);
    expect(find.text('Nicht in deinen Kontakten'), findsOneWidget);
    await tester.tap(find.text('Kontaktanfrage senden'));
    await tester.pumpAndSettle();
    expect(gross, findsNothing);
    expect(find.text('Gerade keine Verbindung zum Server.'), findsOneWidget);

    // Oben steht die Gruppe: Dort geht es zu den Mitgliedern.
    await tester.tap(find.text('Runde'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Du'));
    await tester.pumpAndSettle();
    expect(find.text('Das bist du'), findsOneWidget);
    expect(find.text('Kontaktanfrage senden'), findsNothing);
    await aufhoeren(tester, v);
  });

  testWidgets('Wischen: nach links in die Einstellungen, nach rechts zurück',
      (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final konto = testKonto(krypto);
    final v = Verbindung()..starten(konto, krypto);
    await tester.pumpWidget(MaterialApp(
      home: KontakteSeite(
        konto: konto,
        verbindung: v,
        onKontoGeaendert: (_) async {},
        onAbmelden: () async {},
      ),
    ));
    await warten(tester);
    if (find.text('Alles klar').evaluate().isNotEmpty) {
      await tester.tap(find.text('Alles klar'));
      await tester.pumpAndSettle();
    }
    Future<void> wischen(double x, double y) async {
      await tester.flingFrom(const Offset(400, 300), Offset(x, y), 1000);
      await tester.pumpAndSettle();
    }

    await wischen(200, 0);
    await wischen(0, -200);
    expect(find.text('Einstellungen'), findsNothing);
    await wischen(-200, 0);
    expect(find.text('Einstellungen'), findsOneWidget);
    await wischen(-200, 0);
    await wischen(0, -200);
    expect(find.text('Einstellungen'), findsOneWidget);
    await wischen(200, 0);
    expect(find.text('Einstellungen'), findsNothing);
    expect(find.byType(KontakteSeite), findsOneWidget);
    await aufhoeren(tester, v);
  });

  testWidgets('Foto aufnehmen: abbrechen, dann eines in die Vorschau', (tester) async {
    final antworten = <Object?>[
      null,
      File('assets/bilder/hintergrund_handy.png').readAsBytesSync(),
    ];
    const kanal = MethodChannel('fuchsbau/bilder');
    final bote = tester.binding.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      expect(ruf.method, 'aufnehmen');
      return antworten.removeAt(0);
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    Future<void> aufnehmen() async {
      await tester.tap(find.byTooltip('Foto oder Video aufnehmen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Foto aufnehmen'));
      await warten(tester);
    }

    await aufnehmen();
    expect(antworten, hasLength(1)); // Das Fenster ging wirklich auf.
    expect(find.byType(VorschauSeite), findsNothing);
    await aufnehmen();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(VorschauSeite), findsOneWidget);
    await aufhoeren(tester, v);
  });

  testWidgets('Video aufnehmen: abbrechen, Fehler, verwerfen, senden', (tester) async {
    final bote = tester.binding.defaultBinaryMessenger;
    const kanal = MethodChannel('fuchsbau/film');
    final film = File('test/daten/geheim.mp4').readAsBytesSync();
    final da = {'laenge': film.length, 'verkleinerbar': true};
    final antworten = <Object?>[
      null, // Zurück gedrückt
      PlatformException(code: 'zu_alt', message: 'Erst ab Android 11.'),
      da,
      da,
    ];
    final rufe = <String>[];
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      rufe.add(ruf.method);
      switch (ruf.method) {
        case 'aufnehmen':
          final a = antworten.removeAt(0);
          if (a is PlatformException) throw a;
          return a;
        case 'lesen':
          final [ab as int, anzahl as int] = ruf.arguments as List;
          return Uint8List.sublistView(film, ab, ab + anzahl);
      }
      return null;
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = _MitKontakt()..starten(testKonto(krypto), krypto);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);
    int freigegeben() => rufe.where((r) => r == 'freigeben').length;
    Future<void> aufnehmen() async {
      await tester.tap(find.byTooltip('Foto oder Video aufnehmen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Video aufnehmen'));
      await tester.pump(const Duration(seconds: 1));
      await warten(tester);
    }

    await aufnehmen();
    expect((find.byType(FilmSeite).evaluate().length, freigegeben()), (0, 1));
    await aufnehmen();
    expect(find.text('Erst ab Android 11.'), findsOneWidget);
    expect((find.byType(FilmSeite).evaluate().length, freigegeben()), (0, 2));

    // Sie ist sonst nirgends gespeichert. Darum fragt „Zurück“ erst nach.
    await meldungWeg(tester);
    await aufnehmen();
    expect(find.byType(FilmSeite), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Aufnahme löschen?'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect((find.byType(FilmSeite).evaluate().length, freigegeben()), (1, 2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen'));
    await tester.pumpAndSettle();
    await warten(tester);
    expect((find.byType(FilmSeite).evaluate().length, freigegeben()), (0, 3));
    expect(v.videos, isEmpty);

    await aufnehmen();
    await tester.tap(find.byTooltip('Video senden'));
    for (var i = 0; i < 5; i++) {
      await warten(tester);
    }
    await tester.pumpAndSettle();
    expect((find.byType(FilmSeite).evaluate().length, freigegeben()), (0, 4));
    expect(v.videos.single.dauer, const Duration(seconds: 4));
    expect(latin1.decode(v.videos.single.bytes), isNot(contains('GEHEIM')));
    expect(rufe, isNot(contains('waehlen')));
    await aufhoeren(tester, v);
  });

  // Am PC gibt es das Kamerafenster nicht.
  testWidgets('Foto und Video aufnehmen fehlen am PC', (tester) async {
    final v = await mitNachrichten(tester, 0);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    expect(find.byTooltip('Bild, Video oder Dokument senden'), findsOneWidget);
    expect(find.byTooltip('Foto oder Video aufnehmen'), findsNothing);
    expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
    await aufhoeren(tester, v);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Neuigkeiten: einmal nach dem Update, dann nicht mehr',
      (tester) async {
    final neueste = neuesLesen(File('assets/neues.txt').readAsStringSync()).first;
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final konto = testKonto(krypto);
    final v = Verbindung()..starten(konto, krypto);
    Future<void> oeffnen() async {
      rootBundle.clear();
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: KontakteSeite(
          konto: konto,
          verbindung: v,
          onKontoGeaendert: (_) async {},
          onAbmelden: () async {},
        ),
      ));
      await warten(tester);
    }

    await oeffnen();
    expect(find.text('Version ${neueste.version}'), findsOneWidget);
    // Ohne „Alles klar“ kommt es beim nächsten Start wieder.
    await oeffnen();
    expect(find.text('Was ist neu?'), findsOneWidget);
    await tester.tap(find.text('Alles klar'));
    await tester.pumpAndSettle();
    await warten(tester);
    expect(v.neuesGesehen, neueste.version);
    await oeffnen();
    expect(find.text('Was ist neu?'), findsNothing);
    await aufhoeren(tester, v);
  });

  testWidgets('Sicherung: speichern, zurückholen, falsches Passwort', (tester) async {
    final bote = tester.binding.defaultBinaryMessenger;
    void kanal(String name, Future<Object?> Function(MethodCall) tun) {
      bote.setMockMethodCallHandler(MethodChannel(name), tun);
      addTearDown(() => bote.setMockMethodCallHandler(MethodChannel(name), null));
    }

    var entsperrt = 'nein';
    kanal('fuchsbau/sperre', (_) async => entsperrt);
    Uint8List? gespeichert;
    kanal('fuchsbau/datei', (ruf) async {
      final was = ruf.arguments as Map;
      if (ruf.method == 'oeffnen') {
        expect(was['sorte'], ['Fuchsbau-Sicherung', '*.fuchsbau']);
        return {'name': 'a.fuchsbau', 'inhalt': gespeichert};
      }
      expect(was['name'], matches(r'^Fuchsbau-Sicherung-\d{4}-\d\d-\d\d\.fuchsbau$'));
      gespeichert = was['inhalt'] as Uint8List;
      return true;
    });
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = _MitServer()..starten(testKonto(krypto), krypto);
    v.verbunden = true;
    await tester.pumpWidget(MaterialApp(home: SicherungSeite(verbindung: v)));
    // Ohne Entsperren gibt es kein Passwort.
    await tester.tap(find.text('Sicherung erstellen'));
    await tester.pumpAndSettle();
    expect(find.text('Datei speichern'), findsNothing);
    entsperrt = 'ja';
    await tester.tap(find.text('Sicherung erstellen'));
    await tester.pumpAndSettle();
    final passwort = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!
        .replaceAll('\n', '-');
    expect(Sicherung.passwortLesen(passwort), passwort);
    // Der Server antwortet nicht: Das muss man merken.
    await tester.ensureVisible(find.text('Datei speichern'));
    await tester.tap(find.text('Datei speichern'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('gilt noch nicht'), findsOneWidget);
    v.antwortet = true;
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.ensureVisible(find.text('Datei speichern'));
    await tester.tap(find.text('Datei speichern'));
    await tester.pumpAndSettle();
    expect(find.textContaining('gilt ab jetzt'), findsOneWidget);

    Sicherung? geholt;
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: WiederherstellenSeite(
        onHolen: (datei, eingabe) async =>
            geholt = Sicherung.oeffnen(datei, eingabe),
      ),
    ));
    await tester.tap(find.text('Datei auswählen'));
    await tester.pumpAndSettle();
    final knopf = find.widgetWithText(FilledButton, 'Konto zurückholen');
    await tester.tap(knopf);
    await tester.pumpAndSettle();
    expect(find.textContaining('24 Zeichen'), findsOneWidget);
    await tester.enterText(find.byType(TextField), Sicherung.neuesPasswort());
    await tester.tap(knopf);
    await tester.pumpAndSettle();
    expect(find.textContaining('Passwort ist falsch'), findsOneWidget);
    await tester.enterText(find.byType(TextField), passwort.toLowerCase());
    await tester.tap(knopf);
    await tester.pump();
    expect(geholt?.konto.code, krypto.code);
    await aufhoeren(tester, v);
  });

  testWidgets('Blockieren im Chat und in der Liste wieder freigeben', (tester) async {
    final v = await mitNachrichten(tester, 1);
    v
      ..verbunden = true
      ..kontakte = const [
        Kontakt(code: partner, name: 'Anna', online: true, geprueft: true),
      ];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => ChatSeite(verbindung: v, partner: partner),
            ),
          ),
          child: const Text('Chat'),
        ),
      ),
    ));
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blockieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Blockieren'));
    await warten(tester);
    await tester.pumpAndSettle();
    expect(find.byType(ChatSeite), findsNothing); // von selbst geschlossen
    expect(v.kontakte, isEmpty);
    expect(v.ungelesenGesamt, 0);

    await tester.pumpWidget(MaterialApp(home: BlockierteSeite(verbindung: v)));
    expect(find.text('Anna'), findsOneWidget);
    expect(find.text(partner), findsOneWidget);
    // Der Server bestätigt nie: Dann bleibt sie zur Sicherheit blockiert.
    await tester.tap(find.byTooltip('Freigeben'));
    await tester.pump();
    expect(v.istBlockiert(partner), isTrue);
    await aufhoeren(tester, v);
  });

  test('Scanner: fremde QR-Codes werden übergangen', () async {
    const name = 'fuchsbau/scanner';
    const kanal = MethodChannel(name);
    final bote = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final zu = Completer<void>();
    bote.setMockMethodCallHandler(kanal, (ruf) => zu.future);
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    Future<Object?> gelesen(String text) async {
      final antwort = await bote.handlePlatformMessage(
        name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('gelesen', text)),
        null,
      );
      return const StandardMethodCodec().decodeEnvelope(antwort!);
    }

    final ergebnis = Scanner.scannen('Titel', codeLesen);
    expect(await gelesen('https://example.org'), isFalse);
    expect(await gelesen(partner), isTrue);
    expect(await gelesen('FUX-AAAA-BBBB-CCCC-DDDD'), isTrue); // zu spät
    zu.complete();
    expect(await ergebnis, partner);
    expect(await Scanner.scannen('Titel', codeLesen), isNull); // gleich zu
  });

  testWidgets('Update: Man erfährt, wenn das Handy es verhindert', (tester) async {
    const kanal = MethodChannel('fuchsbau/update');
    final bote = tester.binding.defaultBinaryMessenger;
    var antwort = Completer<Object?>();
    bote.setMockMethodCallHandler(
      kanal,
      (ruf) => ruf.method == 'erlaubt' ? Future.value(true) : antwort.future,
    );
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    Object? fehler;
    void installieren() {
      fehler = null;
      Updater.android(File('x')).then<void>((_) => fehler = 'keiner',
          onError: (Object f) => fehler = f);
    }

    void stand(AppLifecycleState s) =>
        tester.binding.handleAppLifecycleStateChanged(s);
    stand(AppLifecycleState.resumed);

    // 1. Android sagt gar nichts. So war es auf dem Samsung.
    installieren();
    await tester.pump(const Duration(minutes: 5)); // Nutzer überlegt noch
    expect(fehler, isNull);
    stand(AppLifecycleState.inactive);
    stand(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 19));
    stand(AppLifecycleState.inactive); // Da kommt noch ein Fenster.
    await tester.pump(const Duration(minutes: 1));
    expect(fehler, isNull);
    stand(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 21));
    expect((fehler! as PlatformException).code, 'blockiert');

    // 2. Android meldet den Abbruch, danach kommt nichts mehr hinterher.
    antwort = Completer();
    installieren();
    await tester.pump();
    stand(AppLifecycleState.inactive);
    stand(AppLifecycleState.resumed);
    antwort.completeError(PlatformException(code: 'blockiert', message: 'INSTALL_X'));
    await tester.pump(const Duration(minutes: 1));
    expect((fehler! as PlatformException).message, 'INSTALL_X');

    // 3. So sieht es der Nutzer.
    final updater = Updater((_) => true, () {}, (_) {})
      ..neu = const UpdateAngaben(12, '1.0.0', 'Neu', {})
      ..problem = 'Automatische Sperre';
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: UpdateLeiste(updater: updater))),
    );
    expect(find.text('Automatische Sperre'), findsOneWidget);
    expect(find.text('Ansehen'), findsOneWidget); // noch einmal versuchen
  });

  testWidgets('Nur was wirklich zu sehen ist, gilt als gelesen', (tester) async {
    final v = await mitNachrichten(tester, 40);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    await warten(tester);

    final fenster = tester.getRect(find.byType(ListView));
    var sichtbar = 0;
    for (var i = 0; i < 40; i++) {
      final text = find.text('Text $i');
      if (text.evaluate().isEmpty) continue;
      if (tester.getRect(text).overlaps(fenster)) sichtbar++;
    }
    expect(sichtbar, inInclusiveRange(3, 20));
    // Eine Blase kann mit dem Rand hineinragen, ohne dass man den Text sieht.
    expect(v.ungelesen(partner), inInclusiveRange(39 - sichtbar, 40 - sichtbar));
    await aufhoeren(tester, v);
  });

  testWidgets('Liegt etwas darüber, gilt nichts als gelesen',
      (tester) async {
    final v = await mitNachrichten(tester, 3);
    await tester.pumpWidget(MaterialApp(
      onGenerateInitialRoutes: (_) => [
        MaterialPageRoute<void>(
          builder: (_) => ChatSeite(verbindung: v, partner: partner),
        ),
        // Durchsichtig wie ein Menü: Der Chat wird darunter weiter gezeichnet.
        PageRouteBuilder<void>(
          opaque: false,
          pageBuilder: (_, _, _) => const Text('Etwas darüber'),
        ),
      ],
      onGenerateRoute: (_) => null,
    ));
    await warten(tester);
    expect(find.text('Text 0'), findsOneWidget);
    expect(v.ungelesen(partner), 3);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await warten(tester);
    expect(v.ungelesen(partner), 0);
    expect(v.chat(partner), hasLength(3));

    // Gelesen: Jetzt sieht man die letzte Minute ablaufen.
    expect(find.textContaining(RegExp(r'noch 5\d Sek')), findsNWidgets(3));

    // Chat verlassen: Gelesenes ist sofort weg.
    await tester.pumpWidget(const SizedBox());
    await warten(tester);
    expect(v.chat(partner), isEmpty);
    await aufhoeren(tester, v);
  });

  testWidgets('Frist wählen, auch auf kleinem Handy mit großer Schrift',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    final v = await mitNachrichten(tester, 2);
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    expect(find.textContaining('nach 24 Stunden'), findsOneWidget);
    await tester.tap(find.textContaining('nach 24 Stunden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nach 1 Stunde'));
    await warten(tester);
    expect(v.fristFuer(partner), Frist.stunde1);
    expect(find.textContaining('löschen sich nach 1 Stunde'), findsOneWidget);
    await aufhoeren(tester, v);
  });

  group('App-Sperre', () {
    late DateTime jetzt;
    late Sperre sperre;
    late List<String> antworten; // was das Gerät der Reihe nach sagt
    late int gefragt;

    void kanal(Future<Object?> Function(MethodCall)? tun) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('fuchsbau/sperre'), tun);

    /// Zeigt einen Chat mit Sperre darüber, die gleich zuschnappt.
    Future<Verbindung> gesperrterChat(WidgetTester tester, List<String> sagt) async {
      jetzt = DateTime(2026, 12, 26);
      antworten = [...sagt];
      gefragt = 0;
      kanal((_) async {
        gefragt++;
        return antworten.removeAt(0);
      });
      addTearDown(() => kanal(null));
      final v = await mitNachrichten(tester, 2);
      sperre = Sperre(uhr: () => jetzt)..aktiv = () => true;
      tester.binding.addObserver(sperre);
      addTearDown(() => tester.binding.removeObserver(sperre));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // Dasselbe macht main.dart: Gesperrt gilt nichts als gelesen.
      sperre.addListener(() => v.vordergrundSetzen(!sperre.gesperrt));
      sperre.sperren();
      await tester.pumpWidget(MaterialApp(
        builder: (_, app) => SperreSchicht(sperre: sperre, child: app!),
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(builder: (_) => const Text('Hauptseite')),
          MaterialPageRoute<void>(
            builder: (_) => ChatSeite(verbindung: v, partner: partner),
          ),
        ],
        onGenerateRoute: (_) => null,
      ));
      await warten(tester);
      return v;
    }

    void wegFuer(WidgetTester tester, Duration dauer) {
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      jetzt = jetzt.add(dauer);
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    testWidgets('Gesperrt ist nichts zu sehen und nichts gilt als gelesen',
        (tester) async {
      final v = await gesperrterChat(tester, ['nein', 'nein', 'unsinn', 'ja']);
      expect(find.text('Der Fuchsbau ist gesperrt'), findsOneWidget);
      expect(find.text('Text 0'), findsNothing);
      expect(v.ungelesen(partner), 2);
      expect(gefragt, 1); // einmal von selbst, dann erst wieder per Knopf

      // Die Zurück-Taste kommt nicht dahinter.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // Auch nicht die Tastatur.
      final feld = tester.widget<EditableText>(
        find.byType(EditableText, skipOffstage: false),
      );
      feld.focusNode.requestFocus();
      await tester.pump();
      expect(feld.focusNode.hasFocus, isFalse);

      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('Entsperren'));
        await tester.pumpAndSettle();
        expect(sperre.gesperrt, isTrue); // abgebrochen, unbekannte Antwort
      }
      await tester.tap(find.text('Entsperren'));
      await warten(tester);
      expect(find.text('Text 0'), findsOneWidget); // noch im selben Chat
      expect(v.ungelesen(partner), 0);
      await aufhoeren(tester, v);
    });

    testWidgets('Geht nur nach 30 Sekunden wieder zu', (tester) async {
      final v = await gesperrterChat(tester, ['ja', 'nein', 'ja', 'nein', 'ja', 'nein']);
      expect(sperre.gesperrt, isFalse);
      wegFuer(tester, const Duration(seconds: 29));
      await warten(tester);
      expect((sperre.gesperrt, gefragt), (false, 1));
      wegFuer(tester, const Duration(seconds: 30));
      await warten(tester);
      expect((sperre.gesperrt, gefragt), (true, 2));
      await sperre.entsperren();
      // Uhr zurückgestellt
      wegFuer(tester, const Duration(hours: -5));
      await warten(tester);
      expect((sperre.gesperrt, gefragt), (true, 4));
      await sperre.entsperren();
      // Weggewischt: sofort zu, aber gefragt wird erst, wenn man zurück ist.
      wegFuer(tester, Duration.zero);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      expect((sperre.gesperrt, gefragt), (true, 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await warten(tester);
      expect((sperre.gesperrt, gefragt), (true, 6));
      await aufhoeren(tester, v);
    });

    testWidgets('Ein Fehler im Gerät öffnet nichts', (tester) async {
      final v = await gesperrterChat(tester, ['nein']);
      kanal((_) async => throw PlatformException(code: 'kaputt'));
      await sperre.entsperren();
      expect(sperre.gesperrt, isTrue);
      kanal((_) async => throw MissingPluginException());
      await sperre.entsperren();
      expect(sperre.gesperrt, isTrue);
      kanal((_) async => 'fehlt'); // Gerät ganz ohne Bildschirmsperre
      await sperre.entsperren();
      expect(sperre.gesperrt, isFalse);
      await tester.pump();
      await aufhoeren(tester, v);
    });
  });

  test('Melder: nur Neues im Hintergrund, und er räumt hinter sich auf',
      () async {
    final rufe = <String>[];
    const kanal = MethodChannel('fuchsbau/melder');
    final bote = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      rufe.add('${ruf.method} ${ruf.arguments ?? ''}'.trim());
      return null;
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    final melder = Melder();
    Future<void> stand(
      int n, {
      bool vorne = false,
      bool erlaubt = true,
      bool update = false,
    }) =>
        melder.pruefen(
          nachrichten: n,
          anfragen: 0,
          update: update,
          vordergrund: vorne,
          erlaubt: erlaubt,
        );

    await stand(1, vorne: true); // App ist offen: keine Meldung
    await stand(1); // im Hintergrund, aber nichts Neues
    expect(rufe, isEmpty);
    await stand(2);
    await stand(2); // nicht zweimal dasselbe
    expect(rufe, ['melden 2 neue Nachrichten']);
    await stand(0); // im Hintergrund gelöscht: Meldung muss weg
    expect(rufe.last, 'weg');
    await stand(1);
    await stand(1, vorne: true);
    expect(rufe.sublist(2), ['melden Neue Nachricht', 'weg']);
    await stand(5, erlaubt: false); // abgeschaltet
    expect(rufe, hasLength(4));
    await stand(0);
    await stand(0, update: true);
    await stand(0, update: true); // Der Server sagt es bei jedem Verbinden.
    expect(rufe.sublist(4), ['melden Neue Version verfügbar']);
  });

  testWidgets('Neue Version: gilt als neu, bis die App einmal vorne war',
      (tester) async {
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = Verbindung()..starten(testKonto(krypto), krypto);
    expect(v.updateUngesehen, isFalse);
    v.vordergrundSetzen(false);
    v.updater.neu = const UpdateAngaben(50, '9.0.0', 'Neu', {});
    await warten(tester);
    expect(v.updateUngesehen, isTrue);
    v.vordergrundSetzen(true);
    await warten(tester);
    expect(v.updateUngesehen, isFalse);
    // Das merkt sie sich auch nach einem Neustart. Die übernächste ist neu.
    final danach = Verbindung()..starten(testKonto(krypto), krypto);
    danach.updater.neu = const UpdateAngaben(50, '9.0.0', 'Neu', {});
    expect(danach.updateUngesehen, isFalse);
    danach.updater.neu = const UpdateAngaben(51, '9.0.1', 'Neu', {});
    expect(danach.updateUngesehen, isTrue);
    danach.beenden();
    await aufhoeren(tester, v);
  });

  testWidgets('Hauptseite: Wer gerade geschrieben hat, steht oben', (tester) async {
    String code(String z) => 'FUX-${[for (var i = 0; i < 4; i++) z * 4].join('-')}';
    final (anna, ben, clara, dora) = (code('A'), code('B'), code('C'), code('D'));
    const bau = 'Gruppe_Fuchsbau1';
    final jetzt = DateTime.now().toUtc();
    final krypto = (await tester.runAsync(() {
      Uint8List bytes(Object json) => utf8.encode(jsonEncode(json));
      Uint8List n(
        String id,
        int minuten, {
        bool gesehen = true,
        bool hinweis = false,
      }) =>
          bytes(
            Nachricht(
              id: id,
              nr: 1,
              eigene: false,
              text: id,
              zeit: jetzt.subtract(Duration(minutes: minuten)),
              ablauf: jetzt.add(const Duration(hours: 1)),
              gesehen: gesehen,
              istHinweis: hinweis,
            ).zuJson(),
          );
      return Krypto.neu(Tresor.imSpeicher({
        'einstellung/neues_gesehen': utf8.encode(
          neuesLesen(File('assets/neues.txt').readAsStringSync()).first.version,
        ),
        'gruppe/$bau': bytes(Gruppe(
          id: bau,
          name: 'Runde',
          chef: ben,
          nr: 1,
          beigetreten: true,
          mitglieder: [Mitglied(ben, 'Ben', Dabei.ja)],
        ).zuJson()),
        'chat/$clara/c1': n('c1', 30),
        // Nur technisch: Anna hat sich nie gemeldet. Ben hat angerufen.
        'chat/$anna/a1': n('Eine Nachricht war ungültig.', 1, hinweis: true),
        'chat/$ben/e1': n('Verpasster Anruf um 12:00 Uhr', 25, hinweis: true),
        'chat/$bau/b1': n('b1', 20),
        // Kam gerade erst an, geschrieben wurde es schon vor Stunden.
        'chat/$dora/d1': n('d1', 300, gesehen: false),
      }));
    }))!;
    final konto = testKonto(krypto);
    final v = Verbindung()..starten(konto, krypto);
    v.kontakte = [
      for (final (c, name) in [
        (anna, 'Anna'), (ben, 'Ben'), (clara, 'Clara'), (dora, 'Dora'), //
      ])
        Kontakt(code: c, name: name, geprueft: true),
    ];
    await tester.pumpWidget(MaterialApp(
      home: KontakteSeite(
        konto: konto,
        verbindung: v,
        onKontoGeaendert: (_) async {},
        onAbmelden: () async {},
      ),
    ));
    await warten(tester);
    List<String> reihe() {
      final texte = ['Aktuell', 'Gruppen', 'Kontakte', 'Runde'] +
          [for (final k in v.kontakte) k.name];
      final da = {
        for (final t in texte)
          if (find.text(t).evaluate().isNotEmpty) t: tester.getTopLeft(find.text(t)).dy,
      };
      return da.keys.toList()..sort((a, b) => da[a]!.compareTo(da[b]!));
    }

    expect(reihe(), ['Aktuell', 'Dora', 'Runde', 'Ben', 'Clara', 'Kontakte', 'Anna']);
    // Gelöscht: Dann verrät auch die Reihenfolge nichts mehr.
    await tester.runAsync(() => krypto.tresor.transaktion(() async {
          for (final name in krypto.tresor.namen('chat/')) {
            krypto.tresor.schreiben(name, null);
          }
        }));
    final danach = Verbindung()..starten(konto, krypto);
    danach.kontakte = v.kontakte;
    expect(danach.aktuelleChats, isEmpty);
    danach.beenden();
    await aufhoeren(tester, v);
  });

  testWidgets('Anrufen und angerufen werden', (tester) async {
    final ton = FalschesGeraet();
    final krypto = (await tester.runAsync(() => Krypto.neu(Tresor.imSpeicher())))!;
    final v = Verbindung(anrufGeraet: ton)..starten(testKonto(krypto), krypto);
    v.kontakte = const [
      Kontakt(code: partner, name: 'Anna', online: true, geprueft: true),
    ];
    Future<void> ruhig() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.pumpWidget(MaterialApp(
      home: KontakteSeite(
        konto: testKonto(krypto),
        verbindung: v,
        onKontoGeaendert: (_) async {},
        onAbmelden: () async {},
      ),
    ));
    await ruhig();
    await tester.tap(find.text('Anna'));
    await ruhig();

    // Ohne Verbindung sagt es die App und ruft nicht an.
    await tester.tap(find.byTooltip('Anrufen'));
    await ruhig();
    expect(find.textContaining('keine Verbindung'), findsOneWidget);
    expect(ton.rufe, isEmpty);

    v.verbunden = true;
    await tester.tap(find.byTooltip('Anrufen'));
    await ruhig();
    expect(find.text('Ruft an …'), findsOneWidget);
    expect(find.text('Annehmen'), findsNothing);
    await tester.tap(find.byIcon(Icons.mic));
    await tester.pump();
    expect(v.anrufe.laufend!.stumm, isTrue);
    expect(find.byIcon(Icons.mic_off), findsOneWidget);
    // Die Zurück-Taste legt nicht aus Versehen auf.
    await tester.binding.handlePopRoute();
    await ruhig();
    expect(find.text('Ruft an …'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.call_end));
    await ruhig();
    expect(find.byType(AnrufSeite), findsNothing);
    expect(find.byType(ChatSeite), findsOneWidget);
    expect(ton.rufe.last, 'stopp');

    void klingeln(int nr) => v.anrufe.empfangen(partner, {
          'was': 'start',
          'id': '$nr' * 32,
          'salz': base64Encode(Uint8List(32)),
        });
    klingeln(1);
    await ruhig();
    expect(find.text('Eingehender Anruf'), findsOneWidget);
    expect(find.text('Stumm'), findsNothing);
    await tester.tap(find.byIcon(Icons.call_end));
    await ruhig();
    expect(find.byType(AnrufSeite), findsNothing);

    klingeln(2);
    await ruhig();
    await tester.tap(find.byIcon(Icons.call));
    await ruhig();
    expect(find.text('Verbindet …'), findsOneWidget);
    expect(ton.rufe.last, 'erlauben');
    v.anrufe.empfangen(partner, {'was': 'ende', 'id': '2' * 32});
    await ruhig();
    expect(find.byType(AnrufSeite), findsNothing);

    // Konto weg, während es klingelt.
    klingeln(3);
    await ruhig();
    await aufhoeren(tester, v);
    expect(v.anrufe.laufend, isNull);
  });

  testWidgets('Verspäteter Ton stört den nächsten Anruf nicht', (tester) async {
    const kanal = MethodChannel('fuchsbau/anruf');
    final bote = tester.binding.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (_) async => null);
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));
    Future<void> vomGeraet(String was, [Object? wert]) =>
        bote.handlePlatformMessage(kanal.name,
            kanal.codec.encodeMethodCall(MethodCall(was, wert)), (_) {});

    final geraet = AnrufGeraet();
    var gehoert = 0;
    var abgelehnt = 0;
    await geraet.starten((ton) => gehoert += ton.length);
    await vomGeraet('ton', Uint8List(1280));
    expect(gehoert, 640);
    await geraet.stopp();
    await vomGeraet('ton', Uint8List(1280));
    await vomGeraet('ablehnen');
    await geraet.klingeln(
        ton: true, melden: true, ablehnen: () => abgelehnt++);
    await vomGeraet('ton', Uint8List(1280));
    expect(abgelehnt, 0);
    expect(gehoert, 640);
    await vomGeraet('ablehnen');
    expect(abgelehnt, 1);
  });

  testWidgets('Aufnehmen, anhören, verwerfen: Mikrofon geht immer aus',
      (tester) async {
    final rufe = <String>[];
    final aufnahme = Uint8List(2 * Ton.bytesProSekunde);
    var stelle = 0;
    const kanal = MethodChannel('fuchsbau/ton');
    final bote = tester.binding.defaultBinaryMessenger;
    bote.setMockMethodCallHandler(kanal, (ruf) async {
      if (!['stand', 'stelle'].contains(ruf.method)) rufe.add(ruf.method);
      return switch (ruf.method) {
        'stand' => [aufnahme.length, 9000],
        'stopp' => aufnahme,
        'stelle' => (stelle += 48000) < aufnahme.length ? stelle : null,
        _ => null,
      };
    });
    addTearDown(() => bote.setMockMethodCallHandler(kanal, null));

    final v = await mitNachrichten(tester, 1);
    v.kontakte = const [
      Kontakt(code: partner, name: 'Anna', online: true, geprueft: true),
    ];
    await tester.pumpWidget(
      MaterialApp(home: ChatSeite(verbindung: v, partner: partner)),
    );
    // Mit Text wird aus dem Mikrofon „Senden“.
    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    expect(find.byTooltip('Senden'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();

    await tester.tap(find.byTooltip('Sprachnachricht aufnehmen'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('0:02'), findsOneWidget);
    await tester.tap(find.byTooltip('Aufnahme anhalten'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(rufe, ['aufnehmen', 'stopp']);

    await tester.tap(find.byTooltip('Abspielen'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(rufe.last, 'abspielen');
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2)); // bis zum Ende
    await tester.pump();
    expect(find.byTooltip('Abspielen'), findsOneWidget);
    await tester.tap(find.byTooltip('Aufnahme löschen'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(TextField), findsOneWidget);

    // Chat verlassen, während aufgenommen wird.
    rufe.clear();
    await tester.tap(find.byTooltip('Sprachnachricht aufnehmen'));
    await tester.pump(const Duration(milliseconds: 200));
    await aufhoeren(tester, v);
    expect(rufe, ['aufnehmen', 'verwerfen']);
  });
}
