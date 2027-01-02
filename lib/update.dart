import 'dart:convert';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import 'sprache.dart';

/// Eine Datei zum Herunterladen, für Android oder für Windows.
class UpdateDatei {
  final int groesse;
  final String sha256; // Prüfsumme in Base64
  const UpdateDatei(this.groesse, this.sha256);
}

/// Was der Server über die neueste Version sagt.
///
/// Dem Server wird dabei NICHT vertraut: Die Angaben sind mit einem Schlüssel
/// unterschrieben, den er nicht hat. Ein gehackter Server kann ein Update
/// höchstens verschweigen, aber kein falsches verteilen.
class UpdateAngaben {
  final int nummer;
  final String name;
  final String neues;
  final String neuesEnglisch; // leer bei Versionen vor 0.14.0
  final Map<String, UpdateDatei> dateien; // „android“ und „windows“

  const UpdateAngaben(
    this.nummer,
    this.name,
    this.neues,
    this.dateien, {
    this.neuesEnglisch = '',
  });

  /// Was neu ist, in der Sprache der App.
  String get text =>
      aufEnglisch && neuesEnglisch.isNotEmpty ? neuesEnglisch : neues;

  // Damit eine Unterschrift für etwas anderes hier niemals gilt.
  static Uint8List _nachricht(String text) =>
      utf8.encode('Fuchsbau-Update-1\n$text');

  static const _hoechstens = 500 * 1000 * 1000; // Bytes

  Map<String, String> unterschreiben(IdentityKeyPair geheim) {
    final text = jsonEncode({
      'nummer': nummer,
      'name': name,
      'neues': neues,
      'neues_englisch': neuesEnglisch,
      'dateien': dateien.map(
        (geraet, d) => MapEntry(geraet, {'groesse': d.groesse, 'sha256': d.sha256}),
      ),
    });
    return {
      'angaben': text,
      'unterschrift': base64Encode(geheim.sign(message: _nachricht(text))),
    };
  }

  /// null, wenn die Unterschrift fehlt oder nicht stimmt.
  static UpdateAngaben? pruefen(Map<String, dynamic> paket, String schluessel) {
    if (schluessel.isEmpty) return null;
    try {
      final text = paket['angaben'] as String;
      final echt = PublicKey.deserialize(bytes: base64Decode(schluessel)).verify(
        message: _nachricht(text),
        signature: base64Decode(paket['unterschrift'] as String),
      );
      if (!echt) return null;
      final d = jsonDecode(text) as Map<String, dynamic>;
      final dateien = {
        for (final e in (d['dateien'] as Map<String, dynamic>).entries)
          e.key: UpdateDatei(
            (e.value as Map)['groesse'] as int,
            (e.value as Map)['sha256'] as String,
          ),
      };
      if (dateien.values.any((f) => f.groesse < 1 || f.groesse > _hoechstens)) {
        return null;
      }
      return UpdateAngaben(
        d['nummer'] as int,
        d['name'] as String,
        d['neues'] as String,
        dateien,
        neuesEnglisch: d['neues_englisch'] as String? ?? '',
      );
    } catch (_) {
      return null; // kaputte Angaben oder LibSignalException
    }
  }
}
