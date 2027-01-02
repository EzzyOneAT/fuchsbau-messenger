import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'sprache.dart';

// Gegenpart: Sprache.kt und flutter_window.cpp
const _kanal = MethodChannel('fuchsbau/sprache');
bool? _gesagt;

/// Stellt die ganze App auf diese Sprache um, auch die Seiten, die offen sind.
void spracheAnwenden(Sprache wahl) {
  final bindung = WidgetsBinding.instance;
  if (spracheWechseln(wahl, bindung.platformDispatcher.locale.languageCode)) {
    bindung.rootElement?.visitChildren(_neuZeichnen);
  }
  // Kamerafenster, Meldungen und Dateiauswahl zeichnet das Gerät selbst.
  if (_gesagt != aufEnglisch) {
    _gesagt = aufEnglisch;
    unawaited(_sagen(aufEnglisch));
  }
}

void _neuZeichnen(Element element) {
  element.markNeedsBuild();
  element.visitChildren(_neuZeichnen);
}

Future<void> _sagen(bool englisch) async {
  try {
    await _kanal.invokeMethod<void>('englisch', englisch);
  } on MissingPluginException {
    // zum Beispiel in den Tests
  }
}
