import 'package:flutter/services.dart';

/// Öffnet eine Webseite außerhalb der App, im Browser des Geräts.
///
/// Der Gegenpart steht in Melder.kt und flutter_window.cpp. Dort wird noch
/// einmal geprüft, dass es wirklich eine Webseite ist.
class Webseite {
  static const _kanal = MethodChannel('fuchsbau/melder');

  /// false, wenn es keinen Browser gibt.
  static Future<bool> oeffnen(Uri adresse) async {
    try {
      return await _kanal.invokeMethod<bool>('webseite', '$adresse') ?? false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Der Quellcode der App. Jeder darf nachsehen, was sie wirklich tut.
class Quellcode {
  static const adresse = 'https://github.com/EzzyOneAT/fuchsbau-messenger';

  static Future<bool> oeffnen() => Webseite.oeffnen(Uri.parse(adresse));
}
