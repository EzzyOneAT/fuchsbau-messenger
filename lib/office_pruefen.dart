import 'dart:convert';
import 'dart:typed_data';

import 'dokument.dart';
import 'packen.dart';

typedef _Eintrag = ({
  String name,
  int ab,
  int gepackt,
  int gross,
  int summe,
  int art,
  int merkmale,
});

/// Findet Makros, eingebettete Programme und heimliche Verbindungen in einer
/// Datei von Word oder Excel. Beides sind ZIP-Archive mit lauter XML-Dateien.
class OfficePruefer {
  OfficePruefer(this._b);

  final Uint8List _b;
  late final _d = ByteData.sublistView(_b);

  static const _maxTeile = 3000;
  static const _maxAusgepackt = 100 * 1000 * 1000;

  static const _bilder = {'png', 'jpg', 'jpeg', 'gif', 'bmp', 'tif', 'tiff'};

  Dokumentart pruefen() {
    final teile = _archiv();
    // Steht im Inhaltsverzeichnis. Danach richten sich auch Word und Excel.
    final verzeichnis = teile['[Content_Types].xml']?.call(1000 * 1000);
    final art = _inhaltsarten(
      verzeichnis == null ? '' : xmlText(_lesbar(verzeichnis)),
    );
    var frei = _maxAusgepackt;
    for (final MapEntry(key: name, value: lesen) in teile.entries) {
      final endung = name.split('.').last.toLowerCase();
      final istDrucker = art == Dokumentart.xlsx && _drucker.hasMatch(name);
      final istXml = switch (endung) {
        'xml' || 'rels' => true,
        'vml' => art == Dokumentart.xlsx, // die Kästchen der Kommentare
        _ => false,
      };
      if (!istXml && !istDrucker && !_bilder.contains(endung)) {
        throw _teilVerboten(endung, art);
      }
      final inhalt = lesen(frei);
      frei -= inhalt.length;
      if (istXml) {
        _xml(name, inhalt);
      } else if (!(istDrucker ? _istDrucker(inhalt) : _istBild(inhalt))) {
        throw DokumentFehler.enthaelt('etwas, das sich als etwas anderes ausgibt');
      }
    }
    return art;
  }

  static final _drucker = RegExp(r'^xl/printerSettings/printerSettings\d+\.bin$');

  /// Excel merkt sich, wie der Drucker eingestellt war. Am Anfang steht, wie
  /// lang das ist, und das muss genau stimmen.
  static bool _istDrucker(Uint8List b) =>
      b.length >= 72 &&
      b.length <= 64 * 1024 &&
      ByteData.sublistView(b).getUint16(68, Endian.little) +
              ByteData.sublistView(b).getUint16(70, Endian.little) ==
          b.length;

  static DokumentFehler _teilVerboten(String endung, Dokumentart art) =>
      switch (endung) {
        'emf' || 'wmf' || 'svg' => DokumentFehler(
            'Das Dokument enthält eine Vektorgrafik. Darin lassen sich Befehle '
            'verstecken. Speichere es in {1} als PDF und schick das.',
            [art.text],
          ),
        _ => DokumentFehler(
            'Aus Sicherheitsgründen gesperrt: Im Dokument steckt eine andere '
            'Datei, zum Beispiel ein Makro oder ein eingebettetes Dokument. '
            'Speichere es in {1} als PDF und schick das.',
            [art.text],
          ),
      };

  static bool _istBild(Uint8List b) {
    final anfang = latin1.decode(Uint8List.sublistView(b, 0, b.length.clamp(0, 4)));
    return const ['\x89PNG', '\xFF\xD8\xFF', 'GIF8', 'BM', 'II*\x00', 'MM\x00*']
        .any(anfang.startsWith);
  }

  // ---------------------------------------------------------------
  // Das Archiv. Es muss lückenlos sein und vorne dasselbe sagen wie im
  // Verzeichnis am Ende. Sonst könnte Word etwas anderes sehen als wir.
  // ---------------------------------------------------------------

  Map<String, Uint8List Function(int hoechstens)> _archiv() {
    int zwei(int ab) => _d.getUint16(ab, Endian.little);
    int vier(int ab) => _d.getUint32(ab, Endian.little);
    void muss(bool bedingung) {
      if (!bedingung) throw DokumentFehler.beschaedigt;
    }

    final ende = _b.length - 22;
    muss(vier(ende) == 0x06054B50 && zwei(ende + 20) == 0);
    final anzahl = zwei(ende + 10);
    final verzeichnis = vier(ende + 16);
    muss(zwei(ende + 4) == 0 && zwei(ende + 8) == anzahl && anzahl <= _maxTeile);
    muss(verzeichnis + vier(ende + 12) == ende);

    final eintraege = <_Eintrag>[];
    var i = verzeichnis;
    for (var n = 0; n < anzahl; n++) {
      muss(vier(i) == 0x02014B50);
      final laenge = zwei(i + 28);
      eintraege.add((
        ab: vier(i + 42),
        gepackt: vier(i + 20),
        gross: vier(i + 24),
        summe: vier(i + 16),
        art: zwei(i + 10),
        merkmale: zwei(i + 8),
        name: ascii.decode(Uint8List.sublistView(_b, i + 46, i + 46 + laenge)),
      ));
      i += 46 + laenge + zwei(i + 30) + zwei(i + 32);
    }
    muss(i == ende);

    final teile = <String, Uint8List Function(int)>{};
    final klein = <String>{}; // Word unterscheidet nicht zwischen A und a.
    var stelle = 0;
    for (final e in eintraege..sort((a, b) => a.ab.compareTo(b.ab))) {
      muss(e.ab == stelle && vier(stelle) == 0x04034B50);
      if (e.merkmale & 0x2041 != 0) {
        throw const DokumentFehler('Das Dokument hat ein Passwort und lässt sich nicht prüfen.');
      }
      final laenge = zwei(stelle + 26);
      final name = ascii.decode(
        Uint8List.sublistView(_b, stelle + 30, stelle + 30 + laenge),
      );
      muss(name == e.name && zwei(stelle + 8) == e.art && (e.art == 0 || e.art == 8));
      muss(!name.contains(RegExp(r'[\x00-\x1F\\:]')) && !name.startsWith('/'));
      muss(!name.split('/').contains('..') && klein.add(name.toLowerCase()));
      final daten = stelle + 30 + laenge + zwei(stelle + 28);
      stelle = daten + e.gepackt;
      if (e.merkmale & 8 != 0) {
        // Prüfsumme und Größen stehen hier erst hinter den Daten.
        if (vier(stelle) == 0x08074B50) stelle += 4;
        muss(vier(stelle) == e.summe);
        stelle += 12;
      } else {
        muss(vier(e.ab + 18) == e.gepackt && vier(e.ab + 22) == e.gross);
      }
      if (name.endsWith('/')) {
        muss(e.gross == 0);
        continue;
      }
      teile[name] = (hoechstens) {
        final roh = Uint8List.sublistView(_b, daten, daten + e.gepackt);
        muss(e.gross <= hoechstens);
        final inhalt = e.art == 0
            ? roh
            : entpacken(roh, roh: true, hoechstens: e.gross);
        muss(inhalt.length == e.gross && crc32(inhalt) == e.summe);
        return inhalt;
      };
    }
    muss(stelle == verzeichnis);
    return teile;
  }

  // ---------------------------------------------------------------
  // XML
  // ---------------------------------------------------------------

  // Kommentare und Ähnliches. Sie könnten einen Befehl in Stücke teilen.
  static final _unsichtbar = RegExp(r'<!--.*?-->|<\?.*?\?>', dotAll: true);
  static final _kodierung = RegExp(r'''^<\?xml[^>]*encoding\s*=\s*["']([^"']*)''');

  void _xml(String name, Uint8List bytes) {
    final text = _lesbar(bytes);
    if (name.toLowerCase().endsWith('.rels')) {
      _verweise(text);
    } else {
      _Inhalt().pruefen(text);
    }
  }

  static String _lesbar(Uint8List bytes) {
    // Streng als UTF-8. In einer anderen Schrift ließe sich alles verstecken.
    var text = utf8.decode(bytes);
    final kodierung = _kodierung.firstMatch(text)?[1]?.toLowerCase() ?? 'utf-8';
    if (text.contains('\x00') || !const {'utf-8', 'us-ascii'}.contains(kodierung)) {
      throw DokumentFehler.beschaedigt;
    }
    text = text.replaceAll(_unsichtbar, '');
    // Bleiben noch DOCTYPE und CDATA. Word schreibt so etwas nie.
    if (text.contains('<!')) throw DokumentFehler.beschaedigt;
    return text;
  }

  static Dokumentart _inhaltsarten(String text) {
    final klein = text.toLowerCase();
    for (final (muster, was) in const [
      ('macroenabled', 'Makros'),
      ('vba', 'Makros'),
      ('activex', 'ein eingebettetes Programm (ActiveX)'),
      ('oleobject', 'ein eingebettetes Objekt'),
      ('webextension', 'ein Add-in'),
      ('macrosheet', 'Makros'),
      ('dialogsheet', 'Makros'),
      ('externallink', _fremdeTabelle),
      ('connections+xml', _verbindung),
      ('querytable', _verbindung),
      ('volatiledependencies', _verbindung),
    ]) {
      if (klein.contains(muster)) throw DokumentFehler.enthaelt(was);
    }
    final word = klein.contains('wordprocessingml.document.main+xml');
    final excel = klein.contains('spreadsheetml.sheet.main+xml');
    if (word == excel) {
      throw const DokumentFehler(
        'Das ist keine gewöhnliche Datei von Word oder Excel. Speichere sie dort '
        'als .docx oder .xlsx.',
      );
    }
    return word ? Dokumentart.docx : Dokumentart.xlsx;
  }

  static const _fremdeTabelle = 'einen Verweis auf eine andere Excel-Datei';
  static const _verbindung = 'eine Verbindung zu einer fremden Datenquelle';

  static const _verboteneArten = {
    'vbaproject': 'Makros',
    'wordvbadata': 'Makros',
    'attachedtoolbars': 'Makros',
    'keymapcustomizations': 'umbelegte Tasten',
    'extensibility': 'umgebaute Menüs',
    'oleobject': 'ein eingebettetes Objekt',
    'package': 'eine eingebettete Datei',
    'control': 'ein eingebettetes Programm (ActiveX)',
    'activexcontrolbinary': 'ein eingebettetes Programm (ActiveX)',
    'afchunk': 'ein eingebettetes fremdes Dokument',
    'subdocument': 'ein eingebettetes fremdes Dokument',
    'frame': 'eine eingebettete Webseite',
    'webextension': 'ein Add-in',
    'webextensiontaskpanes': 'ein Add-in',
    'externallink': _fremdeTabelle,
    'connections': _verbindung,
    'querytable': _verbindung,
    'volatiledependencies': _verbindung,
    'xmlmaps': _verbindung,
  };

  /// Verweise auf andere Teile und auf Dinge außerhalb des Dokuments.
  void _verweise(String text) {
    for (final e in xmlLesen(text)) {
      if (e.name != 'Relationship') continue;
      final angaben = e.angaben;
      final art = (angaben['Type'] ?? '').split('/').last.toLowerCase();
      if (_verboteneArten[art] case final was?) throw DokumentFehler.enthaelt(was);
      if ((angaben['TargetMode'] ?? 'Internal') == 'Internal') continue;
      if (art == 'hyperlink') {
        linkPruefen(angaben['Target'] ?? '');
      } else {
        throw DokumentFehler.enthaelt(
          art == 'attachedtemplate'
              ? 'einen Verweis auf eine fremde Vorlage, die beim Öffnen geladen wird'
              : 'etwas, das beim Öffnen von außen nachgeladen wird',
        );
      }
    }
  }
}

/// Ein Stück XML: ein Tag oder der Text dazwischen (dann ist [name] leer).
class XmlTeil {
  final String name; // ohne „w:“ davor
  final bool auf;
  final bool zu;
  final String roh;
  const XmlTeil(this.name, this.roh, {this.auf = false, this.zu = false});

  static final _angabe = RegExp(
    r'''\s([^\s=<>"'/]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );

  Map<String, String> get angaben {
    final alle = <String, String>{};
    for (final m in _angabe.allMatches(roh)) {
      if (m[1]!.startsWith('xmlns')) continue;
      // Gibt es „Type“ und „x:Type“, ist unklar, was gilt.
      final name = m[1]!.split(':').last;
      if (alle.containsKey(name)) throw DokumentFehler.beschaedigt;
      alle[name] = xmlText(m[2] ?? m[3]!);
    }
    return alle;
  }
}

/// Zerlegt XML ohne Kommentare und Ähnliches.
Iterable<XmlTeil> xmlLesen(String text) sync* {
  var i = 0;
  while (true) {
    final ab = text.indexOf('<', i);
    if (ab < 0) break;
    if (ab > i) yield XmlTeil('', text.substring(i, ab));
    // Ein „>“ in Anführungszeichen beendet den Tag nicht.
    var bis = ab + 1;
    int? offen;
    while (offen != null || text.codeUnitAt(bis) != 0x3E) {
      final z = text.codeUnitAt(bis++);
      if (z == offen) {
        offen = null;
      } else if (offen == null && (z == 0x22 || z == 0x27)) {
        offen = z;
      } else if (z == 0x3C) {
        throw DokumentFehler.beschaedigt;
      }
    }
    final roh = text.substring(ab + 1, bis);
    final zu = roh.startsWith('/');
    final name = roh.substring(zu ? 1 : 0).split(RegExp(r'[\s/]')).first;
    if (name.isEmpty) throw DokumentFehler.beschaedigt;
    yield XmlTeil(
      name.split(':').last,
      roh,
      auf: !zu,
      zu: zu || roh.endsWith('/'),
    );
    i = bis + 1;
  }
}

String xmlText(String roh) => roh.replaceAllMapped(
      RegExp('&(#x[0-9A-Fa-f]{1,6}|#[0-9]{1,7}|[a-z]+);'),
      (m) => switch (m[1]!) {
        'lt' => '<',
        'gt' => '>',
        'amp' => '&',
        'quot' => '"',
        'apos' => "'",
        final z when z.startsWith('#x') =>
          String.fromCharCode(int.parse(z.substring(2), radix: 16)),
        final z when z.startsWith('#') =>
          String.fromCharCode(int.parse(z.substring(1))),
        _ => throw DokumentFehler.beschaedigt,
      },
    );

class _Feld {
  final befehl = StringBuffer();
  bool fertig = false; // Ab jetzt kommt das Ergebnis, nicht mehr der Befehl.
}

/// Was in den Texten und Tabellen steht.
///
/// Felder wie „Seite 3 von 7“ sind in Word kleine Befehle. Manche können
/// Programme starten (DDE) oder Dateien laden. Der Befehl darf dabei über
/// viele Stücke verteilt sein, darum setzen wir ihn erst zusammen. In Excel
/// können Formeln dasselbe.
class _Inhalt {
  static final _erlaubt = RegExp(
    r'^(=.*|PAGE|NUMPAGES|SECTION|SECTIONPAGES|PAGEREF|REF|NOTEREF|STYLEREF|'
    r'TOC|TC|TOA|TA|XE|INDEX|SEQ|LISTNUM|AUTONUM|AUTONUMLGL|AUTONUMOUT|'
    r'DATE|TIME|CREATEDATE|SAVEDATE|PRINTDATE|EDITTIME|'
    r'AUTHOR|TITLE|SUBJECT|KEYWORDS|COMMENTS|LASTSAVEDBY|FILENAME|FILESIZE|'
    r'NUMWORDS|NUMCHARS|REVNUM|TEMPLATE|DOCPROPERTY|INFO|'
    r'USERNAME|USERINITIALS|USERADDRESS|'
    r'FORMTEXT|FORMCHECKBOX|FORMDROPDOWN|MERGEFIELD|IF|'
    r'SYMBOL|EQ|ADVANCE|SHAPE|HYPERLINK|CITATION|BIBLIOGRAPHY|ADDIN)$',
    caseSensitive: false,
  );

  static final _achtung = RegExp('src|href|macro');

  // <f>, <formula>, <formula1>, <definedName> und Ähnliches
  static final _formeln = RegExp(r'^(f|formula[12]?|oldFormula|definedName)$');

  // Texte und die Namen von Tabellenblättern
  static final _formelText = RegExp('"[^"]*"|\'[^\']*\'');
  // Sie holen etwas aus dem Internet oder rufen andere Programme auf.
  static final _formelBoese = RegExp(
    r'\b(webservice|image|rtd|call|register(\.id)?|exec|evaluate|cube\w+|'
    r'stockhistory|sql\.request|py|copilot)\s*\(',
    caseSensitive: false,
  );
  static final _hyperlink = RegExp(
    r'\bhyperlink\s*\((?:\s*"([^"]*)"\s*[,)])?',
    caseSensitive: false,
  );

  void _formelName(String name) {
    if (name.toLowerCase().contains(RegExp('auto_?(open|close|activate)'))) {
      throw DokumentFehler.enthaelt('Makros');
    }
  }

  void _formel(String formel) {
    // Was in Anführungszeichen steht, ist nur Text.
    final ohneText = formel.replaceAll(_formelText, '""');
    // „Programm|Befehl“ gibt es in Formeln nur, um Programme zu starten.
    if (ohneText.contains('|')) {
      throw DokumentFehler.enthaelt('eine Formel, die ein Programm starten kann');
    }
    if (_formelBoese.hasMatch(ohneText)) {
      throw DokumentFehler.enthaelt(
        'eine Formel, die etwas aus dem Internet oder von einem anderen '
        'Programm holt',
      );
    }
    for (final link in _hyperlink.allMatches(formel)) {
      linkPruefen(link[1] ?? 'berechnet:');
    }
  }

  static final _nameSteht = RegExp(
    r'^\s*(?!hyperlink\b)(=|\S+\s)',
    caseSensitive: false,
  );

  static const _verboteneTags = {
    'OLEObject': 'ein eingebettetes Objekt',
    'oleObject': 'ein eingebettetes Objekt',
    'oleLink': 'eine Verbindung zu einem anderen Programm',
    'ddeLink': 'eine Verbindung zu einem anderen Programm',
    'FmlaMacro': 'Makros',
    'control': 'ein eingebettetes Programm (ActiveX)',
    'altChunk': 'ein eingebettetes fremdes Dokument',
    'subDoc': 'ein eingebettetes fremdes Dokument',
  };

  void pruefen(String text) {
    final felder = <_Feld>[];
    var inBefehl = false; // zwischen <w:instrText> und </w:instrText>
    var inText = false; // zwischen <w:t> und </w:t>
    var inFormel = false; // in Excel, zwischen <f> und </f>
    final formel = StringBuffer();
    final lose = StringBuffer(); // Befehle außerhalb eines Feldes
    for (final e in xmlLesen(text)) {
      switch (e.name) {
        case '' when inFormel:
          formel.write(xmlText(e.roh));
        case '':
          final feld = felder.lastOrNull;
          if (feld != null && !feld.fertig && (inBefehl || inText)) {
            feld.befehl.write(xmlText(e.roh));
          } else if (inBefehl) {
            lose.write(xmlText(e.roh));
          }
        case final name when _formeln.hasMatch(name):
          if (name == 'definedName' && e.auf) {
            _formelName(e.angaben['name'] ?? '');
          }
          inFormel = !e.zu;
          if (e.zu) _formel('$formel');
          formel.clear();
        case 'instrText' || 'delInstrText':
          inBefehl = !e.zu;
        case 't' || 'delText':
          inText = !e.zu;
        case 'fldSimple' when e.auf:
          _befehl(e.angaben['instr'] ?? '');
        case 'fldChar' when e.auf:
          switch (e.angaben['fldCharType']) {
            case 'begin':
              // Ein Feld im Feld darf weder den Befehl noch ein Ziel liefern.
              final aussen = felder.lastOrNull;
              if (aussen != null &&
                  !aussen.fertig &&
                  !_nameSteht.hasMatch('${aussen.befehl}')) {
                throw _unbekannt;
              }
              felder.add(_Feld());
            case 'separate' when felder.isNotEmpty:
              _befehl('${felder.last.befehl}');
              felder.last.fertig = true;
            case 'end' when felder.isNotEmpty:
              final feld = felder.removeLast();
              if (!feld.fertig) _befehl('${feld.befehl}');
          }
      }
      if (_verboteneTags[e.name] case final was? when e.auf) {
        throw DokumentFehler.enthaelt(was);
      }
      if (e.auf && _achtung.hasMatch(e.roh)) {
        _quellen(e.angaben);
      }
    }
    for (final feld in felder) {
      if (!feld.fertig) _befehl('${feld.befehl}');
    }
    _befehl('$lose');
  }

  static const _unbekannt = DokumentFehler(
    'Aus Sicherheitsgründen gesperrt: Im Text steckt ein Feldbefehl, der etwas '
    'nachladen oder starten kann.',
  );

  void _befehl(String befehl) {
    final teile = [
      for (final m in RegExp(r'"((?:[^"\\]|\\.)*)"?|(\S+)').allMatches(befehl))
        m[1] ?? m[2]!,
    ];
    if (teile.isEmpty) return;
    if (!_erlaubt.hasMatch(teile.first)) throw _unbekannt;
    if (teile.first.toUpperCase() != 'HYPERLINK') return;
    for (var i = 1; i < teile.length; i++) {
      if (teile[i].startsWith(RegExp(r'\\[a-zA-Z*]$'))) {
        // Nach diesen Schaltern kommt eine Textmarke oder ein Hinweistext.
        if (const {r'\l', r'\o', r'\t'}.contains(teile[i].toLowerCase())) i++;
      } else {
        linkPruefen(teile[i]);
      }
    }
  }

  /// Bilder dürfen nur aus dem Dokument selbst kommen, und kein Knopf darf ein
  /// Makro starten.
  void _quellen(Map<String, String> angaben) {
    for (final name in ['src', 'althref']) {
      if ((angaben[name] ?? '').contains(RegExp(r'[:\\]|//'))) {
        throw DokumentFehler.enthaelt('ein Bild, das von außen nachgeladen wird');
      }
    }
    if (angaben['href'] case final link?) linkPruefen(link);
    if ((angaben['macro'] ?? '').isNotEmpty) throw DokumentFehler.enthaelt('Makros');
  }
}
