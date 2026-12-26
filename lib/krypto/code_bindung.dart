import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../code.dart';

/// Berechnet den FUX-Code aus dem öffentlichen Schlüssel.
///
/// Damit ist der Code wie ein Fingerabdruck: Schiebt jemand (auch der
/// Server!) einen falschen Schlüssel unter, kommt ein anderer Code heraus.
/// Die 20000 Runden machen es sehr teuer, einen zweiten Schlüssel mit
/// demselben Code zu suchen. Das Verfahren heißt PBKDF2 und ist ein Standard.
Future<String> codeAusSchluessel(Uint8List identitaet) {
  // In einem eigenen Isolate, damit die Oberfläche nicht ruckelt.
  final kopie = Uint8List.fromList(identitaet);
  return Isolate.run(() => codeAusSchluesselSofort(kopie));
}

String codeAusSchluesselSofort(Uint8List identitaet) =>
    codeLesen(_kurzcode(identitaet, 'Fuchsbau-Code-1'))!;

/// Berechnet den Server-Code („SRV-…“) aus dem TLS-Zertifikat. Gleiches
/// Verfahren: Ein anderer Server hat immer einen anderen Code.
Future<String> codeAusZertifikat(Uint8List der) {
  final kopie = Uint8List.fromList(der);
  return Isolate.run(() => codeAusZertifikatSofort(kopie));
}

String codeAusZertifikatSofort(Uint8List der) =>
    serverCodeLesen(_kurzcode(der, 'Fuchsbau-Server-1'))!;

String _kurzcode(Uint8List daten, String salz) {
  final hmac = Hmac(sha512, daten);
  var runde = hmac.convert([...utf8.encode(salz), 0, 0, 0, 1]).bytes;
  final summe = Uint8List.fromList(runde);
  for (var i = 1; i < 20000; i++) {
    runde = hmac.convert(runde).bytes;
    for (var j = 0; j < summe.length; j++) {
      summe[j] ^= runde[j];
    }
  }

  var rest = BigInt.zero;
  for (final byte in summe.take(32)) {
    rest = (rest << 8) | BigInt.from(byte);
  }
  final basis = BigInt.from(codeZeichen.length);
  final zeichen = StringBuffer();
  for (var i = 0; i < 16; i++) {
    zeichen.write(codeZeichen[(rest % basis).toInt()]);
    rest = rest ~/ basis;
  }
  return zeichen.toString();
}
