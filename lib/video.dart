import 'package:flutter/services.dart';

import 'meta.dart';
import 'sprache.dart';
import 'tiktok.dart';
import 'youtube.dart';

/// Ein Video, das in einer Nachricht verlinkt ist.
///
/// Aus dem Link übernehmen wir nur seine Nummer. Die Adresse bauen wir selbst.
/// So kann niemand mit einem trickreichen Link eine andere Seite in der App
/// öffnen.
abstract class Video {
  final String id;
  const Video(this.id);

  static const hoechstens = 3; // pro Nachricht

  static List<Video> finden(String text) => [
        ...YoutubeVideo.finden(text),
        ...TiktokVideo.finden(text),
        ...FacebookVideo.finden(text),
        ...InstagramVideo.finden(text),
      ].take(hoechstens).toList();

  /// Wer beim Abspielen erfährt, wer man ist.
  String get dienst;

  /// Von hier kommt der Player. Etwas anderes darf die Seite nicht laden.
  String get herkunft;
  String get pfad;

  /// Wie groß der Player im Fenster ist (CSS).
  String get mass => 'width: 100%; height: 100%';
  static const hochformat = 'width: min(100vw, 56.25vh); aspect-ratio: 9/16';
  static const querformat = 'width: min(100vw, 177.78vh); aspect-ratio: 16/9';

  /// Eine winzige eigene Seite, in der nur der Player steckt. „sandbox“
  /// verbietet ihm, neue Fenster zu öffnen oder die Seite zu wechseln.
  String get seite => '''
<!doctype html>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; frame-src $herkunft">
<style>html, body { height: 100%; margin: 0; background: #000 } body { display: flex; align-items: center; justify-content: center } iframe { $mass; border: 0 }</style>
<iframe src="$herkunft/$pfad"
  sandbox="allow-scripts allow-same-origin allow-presentation"
  referrerpolicy="strict-origin-when-cross-origin"
  allow="autoplay; encrypted-media; fullscreen"></iframe>
''';

  static const _kanal = MethodChannel('fuchsbau/video');

  /// Öffnet ein eigenes, abgeschottetes Fenster (VideoFenster.kt, video.cpp).
  /// Gibt null zurück, wenn es geklappt hat, sonst einen Fehlertext.
  Future<String?> abspielen() async {
    try {
      await _kanal.invokeMethod<void>('abspielen', seite);
      return null;
    } on PlatformException catch (fehler) {
      return fehler.message ?? tr('Das Video kann nicht abgespielt werden.');
    } on MissingPluginException {
      return tr('Das geht auf diesem Gerät noch nicht.');
    }
  }
}
