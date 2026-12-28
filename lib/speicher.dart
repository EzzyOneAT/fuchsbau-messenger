import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:libsignal/libsignal.dart';
import 'package:path_provider/path_provider.dart';

import 'krypto/krypto.dart';
import 'krypto/tresor.dart';
import 'modelle.dart';

/// Bewahrt Konto und Schlüssel verschlüsselt auf dem Gerät auf.
///
/// Zwei Teile: Der Tresor ist eine verschlüsselte Datei. Der Schlüssel zum
/// Tresor liegt getrennt davon im sicheren Speicher des Betriebssystems
/// (bei Android durch den Keystore geschützt).
/// Auch die Chats liegen im Tresor, aber nie länger als 24 Stunden.
class Speicher {
  static final _sicher = FlutterSecureStorage();
  static const _kontoName = 'konto_v3';
  static const _schluesselName = 'tresor_schluessel';
  static Tresor? _tresor;

  static Future<File> _datei() async {
    final ordner = await getApplicationSupportDirectory();
    await ordner.create(recursive: true);
    return File('${ordner.path}${Platform.pathSeparator}tresor.bin');
  }

  /// null, wenn es noch kein Konto gibt. Wirft einen Fehler, wenn der
  /// Tresor beschädigt oder verändert ist.
  static Future<({Konto konto, Krypto krypto})?> laden() async {
    await LibSignal.init();
    final json = await _sicher.read(key: _kontoName);
    final schluessel = await _sicher.read(key: _schluesselName);
    if (json == null || schluessel == null) return null;

    final tresor = await Tresor.oeffnen(await _datei(), base64Decode(schluessel));
    _tresor = tresor;
    final krypto = Krypto.laden(tresor);
    if (krypto == null) throw const FormatException('Tresor ist leer');
    return (
      konto: Konto.ausJson(jsonDecode(json) as Map<String, dynamic>),
      krypto: krypto,
    );
  }

  /// Erzeugt einen neuen Tresor mit neuen Schlüsseln.
  static Future<Krypto> neueSchluessel() async => Krypto.neu(await _neuerTresor());

  /// Dasselbe mit Schlüsseln von einem anderen Gerät.
  static Future<Krypto> uebernehmen(Map<String, Uint8List> eintraege) async {
    final tresor = await _neuerTresor();
    await tresor.transaktion(
      () async => eintraege.forEach(tresor.schreiben),
    );
    return Krypto.laden(tresor)!;
  }

  static Future<Tresor> _neuerTresor() async {
    await allesLoeschen();
    final schluessel = Tresor.zufall(32);
    await _sicher.write(key: _schluesselName, value: base64Encode(schluessel));
    final tresor = await Tresor.oeffnen(await _datei(), schluessel);
    return _tresor = tresor;
  }

  static Future<void> kontoSpeichern(Konto konto) =>
      _sicher.write(key: _kontoName, value: jsonEncode(konto.zuJson()));

  static Future<void> allesLoeschen() async {
    await _tresor?.schliessen();
    _tresor = null;
    // Zuerst der Schlüssel: Ohne ihn ist die Datei nur noch Zufallsmüll.
    await _sicher.delete(key: _schluesselName);
    await _sicher.delete(key: _kontoName);
    final datei = await _datei();
    for (final f in [datei, File('${datei.path}.neu')]) {
      if (f.existsSync()) await f.delete();
    }
    final bilder = Tresor.bilderOrdner(datei);
    if (bilder.existsSync()) await bilder.delete(recursive: true);
  }
}
