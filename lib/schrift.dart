import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'sprache.dart';

/// Wie groß die Schrift in der App ist, zusätzlich zur Einstellung des Geräts.
enum Schrift {
  klein('Klein', 0.85),
  normal('Normal', 1),
  groesser('Größer', 1.15),
  gross('Groß', 1.3),
  sehrGross('Sehr groß', 1.5);

  const Schrift(this._text, this.faktor);
  final String _text;
  String get text => tr(_text);
  final double faktor;

  /// Mehr als doppelt so groß passt auf kleine Handys nicht mehr, außer das
  /// Gerät selbst verlangt es.
  TextScaler anwenden(TextScaler geraet) {
    if (this == normal) return geraet;
    final schon = geraet.scale(14) / 14;
    return TextScaler.linear(min(schon * faktor, max(2, schon)));
  }
}

/// Liegt über der ganzen App, damit die Schrift überall passt.
class SchriftSchicht extends StatelessWidget {
  final ValueListenable<Schrift> schrift;
  final Widget child;

  const SchriftSchicht({super.key, required this.schrift, required this.child});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: schrift,
        child: child,
        builder: (context, wert, kind) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: wert.anwenden(MediaQuery.textScalerOf(context)),
          ),
          child: kind!,
        ),
      );
}
