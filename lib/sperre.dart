import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'farben.dart';
import 'sprache.dart';

/// Was das Gerät geantwortet hat.
enum Entsperrt {
  ja,
  nein, // abgebrochen, falscher Finger oder ein Fehler
  fehlt, // Das Gerät selbst hat keine Bildschirmsperre.
}

/// Die App-Sperre. Gefragt wird mit dem, was das Gerät schon kann: Gesicht,
/// Fingerabdruck oder die PIN des Geräts, unter Windows „Windows Hello“. Die
/// App bekommt davon nur ein Ja oder Nein zu sehen.
class Sperre extends ChangeNotifier with WidgetsBindingObserver {
  static const _kanal = MethodChannel('fuchsbau/sperre');

  /// So lange darf man kurz woanders sein, ohne neu zu entsperren.
  static const pause = Duration(seconds: 30);

  /// Ist die Sperre eingeschaltet?
  bool Function() aktiv = () => false;

  bool get gesperrt => _gesperrt;
  bool _gesperrt = false;
  bool _vonSelbstFragen = false;
  DateTime? _wegSeit;

  /// [uhr] benutzen nur die Tests, um die Zeit vorzuspulen.
  Sperre({this._uhr = DateTime.now});
  final DateTime Function() _uhr;

  static Future<Entsperrt> fragen() async {
    try {
      final antwort = await _kanal.invokeMethod<String>('fragen');
      return Entsperrt.values.asNameMap()[antwort] ?? Entsperrt.nein;
    } on PlatformException {
      return Entsperrt.nein;
    } on MissingPluginException {
      return Entsperrt.nein;
    }
  }

  void sperren() {
    if (_gesperrt || !aktiv()) return;
    _gesperrt = true;
    _vonSelbstFragen = true;
    notifyListeners();
    _fragenWennVorne(WidgetsBinding.instance.lifecycleState);
  }

  /// Hat das Gerät gar keine Bildschirmsperre mehr, geht es ohne Frage auf.
  /// Wer sie ausschalten konnte, kannte schon die PIN.
  Future<void> entsperren() async {
    if (await fragen() == Entsperrt.nein) return;
    _gesperrt = false;
    _wegSeit = null;
    notifyListeners();
  }

  /// Nur einmal von selbst. Nach „Abbrechen“ gibt es dafür den Knopf.
  void _fragenWennVorne(AppLifecycleState? stand) {
    if (!_gesperrt || !_vonSelbstFragen || stand != AppLifecycleState.resumed) {
      return;
    }
    _vonSelbstFragen = false;
    unawaited(entsperren());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        final weg = _wegSeit;
        _wegSeit = null;
        // abs: Die Uhr zurückzustellen hilft nicht.
        if (weg != null && _uhr().difference(weg).abs() >= pause) {
          sperren();
        }
        _fragenWennVorne(state);
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _wegSeit ??= _uhr();
      case AppLifecycleState.detached:
        sperren(); // Fenster weggewischt
      case AppLifecycleState.inactive:
        break;
    }
  }

  // Die Zurück-Taste soll hinter der Sperre nichts bewegen.
  @override
  Future<bool> didPopRoute() async => _gesperrt;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) => _gesperrt;
}

/// Liegt über der ganzen App. Gesperrt wird darunter nichts gezeichnet, und
/// auch die Tastatur kommt nicht hin.
class SperreSchicht extends StatelessWidget {
  final Sperre sperre;
  final Widget child;

  const SperreSchicht({super.key, required this.sperre, required this.child});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: sperre,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: sperre.gesperrt,
            child: Offstage(offstage: sperre.gesperrt, child: child),
          ),
          if (sperre.gesperrt) SperreSeite(onEntsperren: sperre.entsperren),
        ],
      ),
    );
  }
}

class SperreSeite extends StatelessWidget {
  final VoidCallback onEntsperren;
  const SperreSeite({super.key, required this.onEntsperren});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(40),
            child: Column(
              children: [
                const Fuchs(breite: 120),
                const SizedBox(height: 24),
                Text(
                  tr('Der Fuchsbau ist gesperrt'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  tr('Nachrichten kommen trotzdem weiter an.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Farben.leise),
                ),
                const SizedBox(height: 32),
                FilledButton.icon(
                  onPressed: onEntsperren,
                  icon: const Icon(Icons.lock_open),
                  label: Text(tr('Entsperren')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
