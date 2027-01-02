import 'dart:convert';
import 'dart:typed_data';

import 'bild_saeubern.dart';
import 'dateien.dart';
import 'krypto/tresor.dart';
import 'nachricht.dart';
import 'sprache.dart';

/// Die eigenen Sticker auf diesem Gerät.
///
/// Jeder liegt wie ein Bild in einer eigenen verschlüsselten Datei. Der
/// Schlüssel dazu steht im Tresor.
class Stickersammlung {
  Stickersammlung(this._tresor, this._dateien);
  final Tresor _tresor;
  final Dateien _dateien;

  static const hoechstens = 60;
  static const _ordner = 'sticker'; // statt des Codes eines Kontakts

  /// Prüft einen Sticker, bevor er gespeichert oder angezeigt wird. Weil man
  /// ihn sofort sieht, ist hier weniger erlaubt als bei Bildern.
  static SauberesBild pruefen(Uint8List roh) {
    final bild = bildSaeubern(roh);
    if (roh.first != 0x89 || // PNG
        roh.length > Sticker.hoechstens ||
        bild.breite > Sticker.kante ||
        bild.hoehe > Sticker.kante) {
      throw const BildFehler('Das ist kein gültiger Sticker.');
    }
    return bild;
  }

  /// In der Reihenfolge, in der sie dazugekommen sind.
  List<String> get alle => [
        for (final name in _tresor.namen('$_ordner/')) name.split('/')[1],
      ];

  /// Was beim Aufräumen liegen bleiben muss.
  Iterable<String> get dateinamen => alle.map((id) => '${_ordner}_$id');

  Sticker? _finden(String id) {
    final bytes = _tresor.lesen('$_ordner/$id');
    return bytes == null
        ? null
        : Sticker.ausJson(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
  }

  Future<void> hinzufuegen(Uint8List png) async {
    if (alle.length >= hoechstens) {
      throw BildFehler(tr('Mehr als {1} Sticker gehen nicht.', [hoechstens]));
    }
    final bild = pruefen(png);
    final id = base64Url.encode(Tresor.zufall(12));
    try {
      final d = await _dateien.ablegen(_ordner, id, bild.bytes);
      final sticker = Sticker(
        schluessel: d.schluessel,
        stuecke: d.stuecke,
        groesse: bild.bytes.length,
        da: true,
        breite: bild.breite,
        hoehe: bild.hoehe,
      );
      await _tresor.transaktion(() async => _tresor.schreiben(
            '$_ordner/$id',
            utf8.encode(jsonEncode(sticker.zuJson())),
          ));
    } catch (_) {
      _dateien.loeschen(_ordner, id);
      rethrow;
    }
  }

  Future<void> loeschen(String id) async {
    await _tresor.transaktion(
      () async => _tresor.schreiben('$_ordner/$id', null),
    );
    _dateien.loeschen(_ordner, id);
  }

  Future<SauberesBild> lesen(String id) async {
    final sticker = _finden(id);
    if (sticker == null) throw const DateiFehler();
    return pruefen(await _dateien.lesen(_ordner, id, sticker));
  }
}
