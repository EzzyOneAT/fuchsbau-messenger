import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'office_pruefen.dart';
import 'pdf_pruefen.dart';
import 'sprache.dart';

/// Das Dokument wird nicht verschickt oder nicht herausgegeben. Den Text kann
/// man direkt anzeigen.
class DokumentFehler implements Exception {
  final String _text;
  final List<String> _werte;
  const DokumentFehler(this._text, [this._werte = const []]);

  /// Geprüft wird in einem eigenen Isolate, und das kennt die Sprache nicht.
  /// Darum wird erst hier übersetzt.
  String get text => tr(_text, [for (final w in _werte) tr(w)]);

  static const beschaedigt = DokumentFehler(
    'Das Dokument ist beschädigt oder ungewöhnlich aufgebaut und lässt sich '
    'nicht prüfen.',
  );

  static DokumentFehler enthaelt(String was) => DokumentFehler(
        'Aus Sicherheitsgründen gesperrt: Das Dokument enthält {1}.',
        [was],
      );

  @override
  String toString() => 'DokumentFehler: $text';
}

enum Dokumentart {
  pdf('PDF'),
  docx('Word'),
  xlsx('Excel');

  const Dokumentart(this.text);
  final String text;
}

/// Ein geprüftes Dokument mit einem harmlosen Dateinamen.
class SauberesDokument {
  final Uint8List bytes;
  final String name;
  final Dokumentart art;
  const SauberesDokument(this.bytes, this.name, this.art);

  static const hoechstens = 20 * 1024 * 1024;

  /// Sucht nach allem, was in einem Dokument etwas ausführen oder heimlich
  /// nachladen kann. Verändert wird nichts. Was sich nicht prüfen lässt, wird
  /// abgelehnt. Wirft [DokumentFehler].
  static Future<SauberesDokument> pruefen(Uint8List bytes, String name) async {
    // In einem eigenen Isolate, damit die Oberfläche nicht ruckelt.
    final art = await Isolate.run(() => pruefenSofort(bytes));
    return SauberesDokument(bytes, dateiname(name, art), art);
  }

  static Dokumentart pruefenSofort(Uint8List bytes) {
    if (bytes.length > hoechstens) {
      throw const DokumentFehler('Das Dokument ist größer als 20 MB.');
    }
    bool beginntMit(String anfang) =>
        bytes.length > anfang.length &&
        latin1.decode(Uint8List.sublistView(bytes, 0, anfang.length)) == anfang;
    try {
      if (beginntMit('%PDF-')) {
        PdfPruefer(bytes).pruefen();
        return Dokumentart.pdf;
      }
      if (beginntMit('PK\x03\x04')) {
        return OfficePruefer(bytes).pruefen();
      }
    } on DokumentFehler {
      rethrow;
    } catch (_) {
      // Auch ein Programmfehler darf hier nie „in Ordnung“ bedeuten.
      throw DokumentFehler.beschaedigt;
    }
    throw const DokumentFehler(
      'Das geht nicht. Erlaubt sind PDF, Word (.docx) und Excel (.xlsx).',
    );
  }

  // Steuerzeichen, unsichtbare Zeichen und solche, die die Schreibrichtung
  // umdrehen: Damit sähe „Rechnung[...]fdp.exe“ aus wie „Rechnungexe.pdf“.
  static final _unsichtbar = RegExp(
    '[\u0000-\u001F\u007F-\u009F\u00AD\u061C\u180E\u200B-\u200F'
    '\u2028-\u202E\u2060-\u206F\uFEFF]',
  );
  static final _verboten = RegExp(r'[<>:"/\\|?*]');
  static final _endung = RegExp(r'\.(pdf|docx|xlsx)$', caseSensitive: false);
  static final _raender = RegExp(r'^[\s.]+|[\s.]+$');
  static final _geraet = RegExp(
    r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)',
    caseSensitive: false,
  );

  /// Ein Name, der auf jedem Gerät geht, immer mit der richtigen Endung.
  static String dateiname(String roh, Dokumentart art) {
    var name = roh.split(RegExp(r'[/\\]')).last;
    String vorher;
    do {
      vorher = name;
      name = name
          .replaceAll(_unsichtbar, '')
          .replaceAll(_verboten, '')
          .replaceAll(_endung, '')
          .replaceAll(_raender, '');
      if (name.runes.length > 80) {
        name = String.fromCharCodes(name.runes.take(80));
      }
    } while (name != vorher);
    if (name.isEmpty) name = 'Dokument';
    if (_geraet.hasMatch(name)) name = '_$name';
    return '$name.${art.name}';
  }
}

/// Erlaubt sind Links ins Internet und Mail-Adressen. Ein Link auf eine Datei
/// könnte ein Programm starten oder unter Windows das Passwort verraten.
void linkPruefen(String link) {
  final l = link.replaceAll(RegExp(r'[\x00-\x20]'), '').toLowerCase();
  if (l.isEmpty || l.startsWith(RegExp('#|https?://|mailto:|tel:|ftp://|www[.]'))) {
    return;
  }
  throw const DokumentFehler(
    'Aus Sicherheitsgründen gesperrt: Ein Link im Dokument führt nicht ins '
    'Internet, sondern zu einer Datei oder einem Programm.',
  );
}
