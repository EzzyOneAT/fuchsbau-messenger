import 'package:flutter/services.dart';

/// Der Quellcode der App. Jeder darf nachsehen, was sie wirklich tut.
class Quellcode {
  static const adresse = 'https://github.com/EzzyOneAT/fuchsbau-messenger';

  static const _kanal = MethodChannel('fuchsbau/melder');

  /// Öffnet die Seite im Browser. false, wenn es keinen gibt.
  static Future<bool> oeffnen() async {
    try {
      return await _kanal.invokeMethod<bool>('quellcode', adresse) ?? false;
    } on MissingPluginException {
      return false;
    }
  }
}
