import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'sprache.dart';

/// Meldet Neues, solange die App im Hintergrund ist.
///
/// Absichtlich OHNE Google-Dienste: Sonst wüsste Google, wann du Nachrichten
/// bekommst. In der Meldung steht auch nie ein Name oder Text, denn die kann
/// jeder auf dem Sperrbildschirm lesen.
///
/// Der Gegenpart steht bei Android in Melder.kt, bei Windows in
/// flutter_window.cpp.
class Melder {
  static const _kanal = MethodChannel('fuchsbau/melder');

  int _bekannt = 0;
  bool _sichtbar = false;

  /// Bei jeder Änderung aufrufen. Meldet nur, wenn etwas dazugekommen ist.
  Future<void> pruefen({
    required int nachrichten,
    required int anfragen,
    int einladungen = 0,
    int anrufe = 0,
    bool update = false,
    required bool vordergrund,
    required bool erlaubt,
  }) async {
    final neu =
        nachrichten + anfragen + einladungen + anrufe + (update ? 1 : 0);
    final mehr = neu > _bekannt;
    _bekannt = neu;
    if (vordergrund || !erlaubt || neu == 0) {
      // Gelesen oder inzwischen gelöscht: Meldung wegnehmen.
      if (!_sichtbar) return;
      _sichtbar = false;
      await _rufen('weg');
    } else if (mehr) {
      _sichtbar = true;
      await _rufen(
        'melden',
        text(nachrichten, anfragen, einladungen, anrufe, update),
      );
    }
  }

  static String text(
    int nachrichten,
    int anfragen, [
    int einladungen = 0,
    int anrufe = 0,
    bool update = false,
  ]) =>
      [
        if (anrufe == 1) tr('Verpasster Anruf'),
        if (anrufe > 1) tr('{1} verpasste Anrufe', [anrufe]),
        if (nachrichten == 1) tr('Neue Nachricht'),
        if (nachrichten > 1) tr('{1} neue Nachrichten', [nachrichten]),
        if (anfragen == 1) tr('Neue Kontaktanfrage'),
        if (anfragen > 1) tr('{1} neue Kontaktanfragen', [anfragen]),
        if (einladungen > 0) tr('Einladung in eine Gruppe'),
        if (update) tr('Neue Version verfügbar'),
      ].join(', ');

  /// Android: im Hintergrund verbunden bleiben (oder damit aufhören).
  /// Gibt false zurück, wenn der Nutzer Meldungen nicht erlaubt hat.
  static Future<bool> hintergrund(bool an) async =>
      await _rufen('hintergrund', an) == true;

  /// Android: Darf die App trotz Akkusparen verbunden bleiben?
  /// null = gibt es auf diesem Gerät nicht.
  static Future<bool?> akkuFrei() async => await _rufen('akku_frei') as bool?;

  static Future<void> akkuFragen() => _rufen('akku_fragen');

  /// Android: Ist die Dauermeldung „Fuchsbau wacht“ zu sehen?
  /// null = gibt es auf diesem Gerät nicht.
  static Future<bool?> dienstSichtbar() async =>
      await _rufen('dienst_sichtbar') as bool?;

  /// Ausblenden darf sie nur der Nutzer selbst. Das hier öffnet die richtige
  /// Seite in den Android-Einstellungen. Der Dienst läuft danach weiter.
  static Future<void> dienstAusblenden() => _rufen('dienst_ausblenden');

  static Future<Object?> _rufen(String was, [Object? wert]) async {
    try {
      return await _kanal.invokeMethod<Object?>(was, wert);
    } on MissingPluginException {
      return null; // zum Beispiel in den Tests
    } on PlatformException catch (fehler) {
      debugPrint('Melder $was: ${fehler.code}');
      return null;
    }
  }
}
