import 'dart:async';

import 'package:flutter/services.dart';

import 'mp4.dart';
import 'quelle.dart';
import 'sprache.dart';

/// Ein Video vom eigenen Gerät. Es bleibt dort, wo es ist: Gelesen werden nur
/// die Stellen, die gerade gebraucht werden.
typedef GewaehltesVideo = ({Quelle quelle, bool verkleinerbar});

/// Alles, wofür ein Video das Gerät braucht: auswählen, aufnehmen, Standbilder
/// zeigen, verkleinern und abspielen.
///
/// Der Gegenpart steht in Filmgeraet.kt, FilmKamera.kt, Verkleinerer.kt,
/// FilmFenster.kt und film.cpp.
abstract final class Filmgeraet {
  static const _kanal = MethodChannel('fuchsbau/film');

  /// null, wenn nichts ausgewählt wurde. Danach [freigeben] nicht vergessen.
  static Future<GewaehltesVideo?> waehlen() => _holen('waehlen');

  /// Öffnet das Kamerafenster der App (nur am Handy). Das Video liegt danach nur
  /// im Arbeitsspeicher und nicht in der Galerie. Mit [freigeben] ist es weg.
  static Future<GewaehltesVideo?> aufnehmen() => _holen('aufnehmen');

  static Future<GewaehltesVideo?> _holen(String wie) async {
    final video = await _versuchen(
      () => _kanal.invokeMapMethod<String, Object?>(wie),
    );
    if (video == null) return null;
    try {
      return (
        // Am PC reicht der Dateiname, am Handy darf nur Android selbst lesen.
        quelle: switch (video['pfad']) {
          final String pfad => await DateiQuelle.oeffnen(pfad),
          _ => _KanalQuelle('lesen', video['laenge']! as int),
        },
        verkleinerbar: video['verkleinerbar'] == true,
      );
    } on QuelleFehler {
      throw const FilmFehler('Das Video konnte nicht geöffnet werden.');
    }
  }

  /// Ein kleines JPG von dieser Stelle, oder null, wenn das Gerät es nicht kann.
  static Future<Uint8List?> standbild(Duration stelle) async {
    try {
      return await _kanal.invokeMethod<Uint8List>(
        'standbild',
        stelle.inMilliseconds,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static void Function(double wert)? _fortschritt;

  /// Komprimiert den Ausschnitt neu, als H.264 ohne HDR. Das spielt jedes Gerät
  /// ab. Der Ton fehlt darin, siehe [Film.mitBildern]. null heißt abgebrochen.
  static Future<Quelle?> verkleinern({
    required int breite, // wie in der Datei, also noch nicht gedreht
    required int hoehe,
    required int bitrate,
    required Duration von,
    required Duration bis,
    required void Function(double wert) fortschritt,
  }) async {
    _fortschritt = fortschritt;
    _kanal.setMethodCallHandler(_vomGeraet);
    final laenge = await _versuchen(() => _kanal.invokeMethod<int>('verkleinern', {
          'breite': breite,
          'hoehe': hoehe,
          'bitrate': bitrate,
          'von': von.inMicroseconds,
          'bis': bis.inMicroseconds,
        }));
    return laenge == null ? null : _KanalQuelle('kleinLesen', laenge);
  }

  static Future<void> abbrechen() => _still('abbrechen');

  /// Schließt die ausgewählte Datei und vergisst das verkleinerte Video.
  static Future<void> freigeben() => _still('freigeben');

  // ---------------------------------------------------------------
  // Abspielen
  // ---------------------------------------------------------------

  static SauberesVideo? _laeuft;
  static Future<bool> Function()? _vorher;

  /// Öffnet ein eigenes Fenster und wartet, bis es wieder zu ist. Der Player
  /// fragt Stück für Stück nach. Entschlüsselt liegt das Video also immer nur
  /// zu einem kleinen Teil im Arbeitsspeicher und nie auf der Festplatte.
  ///
  /// [vorher] läuft, wenn das Gerät das Video wirklich abspielen kann, aber noch
  /// BEVOR man etwas sieht. Bei false bleibt es zu.
  static Future<void> abspielen(
    SauberesVideo video, {
    Future<bool> Function()? vorher,
  }) async {
    if (_laeuft != null) return;
    _laeuft = video;
    _vorher = vorher;
    _kanal.setMethodCallHandler(_vomGeraet);
    try {
      await _versuchen(
        () => _kanal.invokeMethod<void>('abspielen', video.laenge),
      );
    } finally {
      _laeuft = null;
      _vorher = null;
    }
  }

  static bool get laeuft => _laeuft != null;

  static Future<void> schliessen() async {
    if (laeuft) await _still('schliessen');
  }

  static Future<Object?> _vomGeraet(MethodCall aufruf) async {
    switch (aufruf.method) {
      case 'daten':
        final [ab as int, anzahl as int] = aufruf.arguments as List;
        try {
          return await _laeuft?.lesen(ab, anzahl);
        } on QuelleFehler {
          return null;
        }
      case 'bereit':
        if (_laeuft == null) return false;
        final vorher = _vorher;
        _vorher = null; // zählt nur einmal
        return vorher == null || await vorher();
      case 'fortschritt':
        _fortschritt?.call(aufruf.arguments as double);
    }
    return null;
  }

  static Future<T?> _versuchen<T>(Future<T?> Function() aufgabe) async {
    try {
      return await aufgabe();
    } on PlatformException catch (fehler) {
      throw FilmFehler(fehler.message ?? tr(
        'Das geht auf diesem Gerät leider nicht.',
      ));
    } on MissingPluginException {
      throw const FilmFehler('Das geht auf diesem Gerät noch nicht.');
    }
  }

  static Future<void> _still(String was) async {
    try {
      await _kanal.invokeMethod<void>(was);
    } on PlatformException {
      // Dann war nichts mehr offen.
    } on MissingPluginException {
      // Dasselbe in den Tests.
    }
  }
}

/// Liest dort, wo nur das Gerät selbst hinkommt.
class _KanalQuelle implements Quelle {
  const _KanalQuelle(this._was, this.laenge);
  final String _was;

  @override
  final int laenge;

  @override
  Future<Uint8List> lesen(int ab, int anzahl) async {
    try {
      final bytes =
          await Filmgeraet._kanal.invokeMethod<Uint8List>(_was, [ab, anzahl]);
      if (bytes != null && bytes.length == anzahl) return bytes;
    } on PlatformException {
      // Zum Beispiel: Das Video wurde inzwischen gelöscht.
    }
    throw const QuelleFehler();
  }

  @override
  Future<void> schliessen() async {} // siehe Filmgeraet.freigeben
}
