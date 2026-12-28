import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'docx_pruefen.dart';
import 'pdf_pruefen.dart';

/// Das Dokument wird nicht verschickt oder nicht herausgegeben. Den Text kann
/// man direkt anzeigen.
class DokumentFehler implements Exception {
  final String text;
  const DokumentFehler(this.text);

  static const beschaedigt = DokumentFehler(
    'Das Dokument ist beschädigt oder ungewöhnlich aufgebaut und lässt sich '
    'nicht prüfen.',
  );

  static DokumentFehler enthaelt(String was) => DokumentFehler(
        'Aus Sicherheitsgründen gesperrt: Das Dokument enthält $was.',
      );

  @override
  String toString() => 'DokumentFehler: $text';
}

enum Dokumentart {
  pdf('PDF'),
  docx('Word');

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
        DocxPruefer(bytes).pruefen();
        return Dokumentart.docx;
      }
    } on DokumentFehler {
      rethrow;
    } catch (_) {
      // Auch ein Programmfehler darf hier nie „in Ordnung“ bedeuten.
      throw DokumentFehler.beschaedigt;
    }
    throw const DokumentFehler(
      'Das geht nicht. Erlaubt sind PDF und Word-Dateien mit der Endung .docx.',
    );
  }

  // Steuerzeichen, unsichtbare Zeichen und solche, die die Schreibrichtung
  // umdrehen: Damit sähe „Rechnung[...]fdp.exe“ aus wie „Rechnungexe.pdf“.
  static final _unsichtbar = RegExp(
    '[\u0000-\u001F\u007F-\u009F\u00AD\u061C\u180E\u200B-\u200F'
    '\u2028-\u202E\u2060-\u206F\uFEFF]',
  );
  static final _verboten = RegExp(r'[<>:"/\\|?*]');
  static final _endung = RegExp(r'\.(pdf|docx)$', caseSensitive: false);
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

/// Entpackt höchstens [hoechstens] Bytes. Ein paar Kilobyte können sich sonst
/// zu Gigabytes aufblasen.
Uint8List entpacken(Uint8List daten, {required bool roh, required int hoechstens}) {
  final filter = RawZLibFilter.inflateFilter(raw: roh)
    ..process(daten, 0, daten.length);
  final fertig = BytesBuilder(copy: false);
  while (true) {
    final teil = filter.processed(flush: false);
    if (teil == null || teil.isEmpty) return fertig.takeBytes();
    fertig.add(teil);
    if (fertig.length > hoechstens) throw DokumentFehler.beschaedigt;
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
