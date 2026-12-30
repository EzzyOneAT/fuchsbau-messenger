import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:fuchsbau_messenger/adpcm.dart';
import 'package:fuchsbau_messenger/anrufgeraet.dart';
import 'package:fuchsbau_messenger/tongeraet.dart';

/// Ein Rahmen Ton, so laut wie angegeben (0 bis 1).
Int16List ton(double laut) => Int16List.fromList([
      for (var i = 0; i < Adpcm.werte; i++)
        (laut * 30000 * sin(2 * pi * 440 * i / Adpcm.rate)).round(),
    ]);

int lautstaerke(Int16List ton) => ton.fold(0, (m, w) => max(m, w.abs()));

/// Mikrofon und Lautsprecher aus Pappe. Es merkt sich, was die App verlangt.
class FalschesGeraet implements AnrufGeraet {
  final rufe = <String>[];
  final gehoert = <Int16List>[];

  /// Was gerade ins Mikrofon kommt.
  Int16List mikrofon = ton(0);

  /// Sagt der Nutzer Nein, oder ist das Mikrofon kaputt?
  bool erlaubt = true;
  bool heil = true;

  /// So lange steht die Frage nach der Erlaubnis offen.
  Future<void>? wartet;
  void Function()? ablehnenInDerMeldung;
  Timer? _takt;

  bool get an => _takt != null;

  @override
  Future<void> erlauben() async {
    rufe.add('erlauben');
    await wartet;
    if (!erlaubt) throw const TonFehler('Ohne Mikrofon geht es nicht.');
  }

  @override
  Future<void> klingeln({
    required bool ton,
    required bool melden,
    required void Function() ablehnen,
  }) async {
    rufe.add('klingeln${ton ? ' laut' : ''}${melden ? ' melden' : ''}');
    ablehnenInDerMeldung = ablehnen;
  }

  @override
  Future<void> freizeichen() async => rufe.add('freizeichen');

  @override
  Future<void> ruhe() async => rufe.add('ruhe');

  @override
  Future<void> starten(void Function(Int16List ton) aufgenommen) async {
    rufe.add('starten');
    if (!heil) throw const TonFehler('Kein Mikrofon.');
    _takt = Timer.periodic(
      const Duration(milliseconds: 40),
      (_) => aufgenommen(mikrofon),
    );
  }

  @override
  void spielen(Int16List ton) => gehoert.add(ton);

  @override
  Future<void> lautsprecher(bool an) async => rufe.add('lautsprecher $an');

  @override
  Future<void> stopp() async {
    rufe.add('stopp');
    _takt?.cancel();
    _takt = null;
  }
}
