import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'sprache.dart';
import 'update.dart';
import 'update_schluessel.dart';
import 'version.dart';

/// Holt eine neue Version vom Server, prüft sie und startet die Installation.
///
/// Der Gegenpart steht in Installateur.kt und windows/runner/ersetzen.cpp.
class Updater {
  Updater(this._senden, this._geaendert, this._melden);

  final bool Function(Map<String, dynamic> paket) _senden;
  final VoidCallback _geaendert;
  final void Function(String text) _melden;

  // Diese Werte ändern nur die Tests. Eine App aus Android Studio sucht nicht
  // nach Updates: Dort ist der Code ja schon neuer.
  int nummer = kDebugMode ? 1 << 30 : versionsNummer;
  String schluessel = updateSchluessel;
  String geraet = Platform.isWindows ? 'windows' : 'android';
  Future<Directory> Function() ordner = _updateOrdner;
  late Future<void> Function(File datei) installieren =
      Platform.isWindows ? _windows : android;

  /// Die neue Version, oder null, wenn wir schon die neueste haben.
  UpdateAngaben? neu;

  /// Warum die letzte Installation nicht geklappt hat.
  String? problem;

  /// 0 bis 1, solange heruntergeladen wird.
  double? fortschritt;

  bool _gewollt = false; // Der Nutzer hat „Installieren“ gedrückt.
  int _naechstes = 0; // dieses Stück erwarten wir als nächstes
  int _gebeten = 0; // bis hierher haben wir Stücke bestellt

  static const _stueck = 256 * 1024; // genau wie am Server
  static const _aufEinmal = 4;
  static const _kanal = MethodChannel('fuchsbau/update');

  static Future<Directory> _updateOrdner() async => Directory(
        '${(await getApplicationSupportDirectory()).path}'
        '${Platform.pathSeparator}update',
      );

  Future<File> _teil() async =>
      File('${(await ordner()).path}${Platform.pathSeparator}${neu!.nummer}.teil');

  /// Nach einem Verbindungsabbruch. Beim nächsten Mal geht es weiter.
  void zuruecksetzen() => fortschritt = null;

  /// Der Server meldet, welche Version die neueste ist.
  Future<void> angebot(Map<String, dynamic> paket) async {
    final angaben = UpdateAngaben.pruefen(paket, schluessel);
    if (angaben == null ||
        angaben.nummer <= nummer ||
        !angaben.dateien.containsKey(geraet)) {
      neu = null;
      return _aufraeumen();
    }
    if (angaben.nummer != neu?.nummer) {
      _gewollt = false;
      fortschritt = null;
    }
    neu = angaben;
    if (_gewollt) await laden();
  }

  /// Nach einem Update bleibt sonst die heruntergeladene Datei liegen.
  Future<void> _aufraeumen() async {
    try {
      final alt = await ordner();
      if (await alt.exists()) await alt.delete(recursive: true);
    } on FileSystemException {
      // Wird gerade noch benutzt. Beim nächsten Mal.
    }
  }

  /// Der Nutzer möchte die neue Version.
  Future<void> laden() async {
    final angaben = neu;
    if (angaben == null || fortschritt != null) return;
    _gewollt = true;
    problem = null;
    fortschritt = 0;
    try {
      final teil = await _teil();
      await teil.parent.create(recursive: true);
      // Reste von älteren Versionen wegräumen.
      await for (final alt in teil.parent.list()) {
        if (alt.path != teil.path) await alt.delete(recursive: true);
      }
      final da = await teil.exists() ? await teil.length() : 0;
      _naechstes = da ~/ _stueck;
      if (da == angaben.dateien[geraet]!.groesse) return await _fertig();
      final offen = await teil.open(mode: FileMode.append);
      await offen.truncate(_naechstes * _stueck);
      await offen.close();
      _bitten();
      _geaendert();
    } on FileSystemException {
      _abbrechen(tr(
        'Das Update kann nicht gespeichert werden. Ist genug Platz frei?',
      ));
    }
  }

  void _bitten() {
    _gebeten = _naechstes + _aufEinmal;
    final ok = _senden({
      'typ': 'update_holen',
      'geraet': geraet,
      'nummer': neu!.nummer,
      'ab': _naechstes,
    });
    if (!ok) fortschritt = null; // Geht nach dem Verbinden weiter.
  }

  Future<void> stueck(int nr, Uint8List daten) async {
    final datei = neu?.dateien[geraet];
    if (datei == null || fortschritt == null || nr != _naechstes) return;
    final rest = datei.groesse - nr * _stueck;
    if (daten.length != (rest < _stueck ? rest : _stueck)) return;
    try {
      await (await _teil()).writeAsBytes(daten, mode: FileMode.append);
    } on FileSystemException {
      return _abbrechen(tr(
        'Das Update kann nicht gespeichert werden. Ist genug Platz frei?',
      ));
    }
    _naechstes++;
    fortschritt = (_naechstes * _stueck / datei.groesse).clamp(0, 1);
    if (_naechstes * _stueck >= datei.groesse) {
      await _fertig();
    } else if (_naechstes == _gebeten) {
      _bitten();
    }
  }

  /// Erst hier entscheidet sich, ob die Datei echt ist.
  Future<void> _fertig() async {
    final erwartet = neu!.dateien[geraet]!.sha256;
    final teil = await _teil();
    final summe = await sha256.bind(teil.openRead()).first;
    if (base64Encode(summe.bytes) != erwartet) {
      await teil.delete();
      return _abbrechen(tr(
        'Das Update war beschädigt oder gefälscht und wurde gelöscht.',
      ));
    }
    fortschritt = null;
    _gewollt = false;
    _geaendert();
    // Nicht darauf warten: Android fragt erst den Nutzer, und so lange sollen
    // weiter Nachrichten ankommen.
    unawaited(starten(teil));
  }

  @visibleForTesting
  Future<void> starten(File datei) async {
    try {
      await installieren(datei);
    } on PlatformException catch (fehler) {
      problem = fehler.code == 'blockiert'
          ? '$_blockiert\n${fehler.message ?? ''}'.trim()
          : fehler.message;
    } on IOException {
      problem = tr('Die Installation hat nicht geklappt.');
    }
    _geaendert();
  }

  /// Der Server hat diese Version nicht (mehr).
  void weg() => _abbrechen(tr('Das Update ist gerade nicht verfügbar.'));

  void _abbrechen(String grund) {
    fortschritt = null;
    _gewollt = false;
    _melden(grund);
    _geaendert();
  }

  // ---------------------------------------------------------------
  // Installieren
  // ---------------------------------------------------------------

  static String get _blockiert => tr(
      'Das Update wurde nicht installiert. Hast du nicht selbst abgebrochen, '
      'hat dein Handy es verhindert:\n'
      '• Samsung: Einstellungen → Sicherheit und Datenschutz → Automatische '
      'Sperre kurz ausschalten, dann noch einmal.\n'
      '• Fragt Google Play Protect: „Weitere Details“ antippen und trotzdem '
      'installieren.');

  /// Android fragt noch einmal nach und prüft selbst, ob das Update denselben
  /// App-Schlüssel hat.
  ///
  /// Beim ersten Mal muss der Nutzer in den Einstellungen erlauben, dass
  /// Fuchsbau überhaupt Apps installieren darf.
  @visibleForTesting
  static Future<void> android(File datei) async {
    Future<bool> erlaubt() async =>
        await _kanal.invokeMethod<bool>('erlaubt') ?? false;
    if (!await erlaubt()) {
      final zurueck = Completer<void>();
      final warten = AppLifecycleListener(onResume: zurueck.complete);
      await _kanal.invokeMethod<void>('erlauben');
      await zurueck.future;
      warten.dispose();
      if (!await erlaubt()) {
        throw PlatformException(
          code: 'update',
          message: tr(
            'Ohne diese Erlaubnis kann Fuchsbau sich nicht aktualisieren.',
          ),
        );
      }
    }
    // Klappt es, beendet Android die App. Läuft sie eine Weile nach der
    // Rückkehr immer noch, hat das Handy das Update still verhindert.
    final still = Completer<void>();
    Timer? uhr;
    final warten = AppLifecycleListener(
      onInactive: () => uhr?.cancel(),
      onResume: () => uhr = Timer(
        const Duration(seconds: 20),
        () => still.completeError(PlatformException(code: 'blockiert')),
      ),
    );
    try {
      await Future.any([
        _kanal.invokeMethod<void>('installieren', datei.path),
        still.future,
      ]);
    } finally {
      uhr?.cancel();
      warten.dispose();
    }
  }

  /// Windows kann ein laufendes Programm nicht überschreiben. Darum entpacken
  /// wir die neue Version, starten sie und beenden uns. Sie kopiert sich dann
  /// an unsere Stelle.
  static Future<void> _windows(File datei) async {
    final ziel = Directory('${datei.parent.path}\\neu');
    await ziel.create();
    final entpackt = await Process.run(
      '${Platform.environment['SystemRoot']}\\System32\\tar.exe',
      ['-xf', datei.path, '-C', ziel.path],
    );
    if (entpackt.exitCode != 0) {
      throw const FileSystemException('Entpacken fehlgeschlagen');
    }
    await Process.start(
      '${ziel.path}\\Fuchsbau Messenger\\fuchsbau_messenger.exe',
      ['--ersetzen', '$pid', File(Platform.resolvedExecutable).parent.path],
      workingDirectory: ziel.path,
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}
