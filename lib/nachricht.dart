import 'dart:convert';
import 'dart:typed_data';

import 'dokument.dart';
import 'englisch.dart';

/// Wie weit eine eigene Nachricht gekommen ist.
enum Stand {
  wartet, // noch nicht beim Server
  angenommen, // liegt verschlüsselt beim Server
  zugestellt, // auf dem Gerät des anderen
  abgelehnt,
}

/// Etwas, das mit einer Nachricht mitkommt: Bild, Video, Aufnahme, Sticker oder
/// Dokument. Der Inhalt liegt verschlüsselt in einer eigenen Datei (siehe dateien.dart).
sealed class Anhang {
  final Uint8List schluessel;
  final int stuecke; // so viele Stücke hat die verschlüsselte Datei
  final int groesse; // in Bytes, unverschlüsselt
  final bool da; // vollständig auf diesem Gerät?

  const Anhang({
    required this.schluessel,
    required this.stuecke,
    required this.groesse,
    required this.da,
  });

  Anhang alsDa() => _mitDa(true);

  /// Gibt es, muss aber erst noch geholt werden.
  Anhang fehlend() => _mitDa(false);

  Anhang _mitDa(bool da);

  /// So heißt er in einer Nachricht.
  String get art;

  /// Gilt erst als gelesen, wenn man es öffnet.
  bool get verdeckt => true;

  /// Das sehen nur Versionen, die diese Art noch nicht kennen.
  String? get ersatz => null;

  Map<String, dynamic> zuJson() => {
        'schluessel': base64Encode(schluessel),
        'stuecke': stuecke,
        'groesse': groesse,
        'da': da,
      };

  static Anhang? ausNachricht(Map<String, dynamic> d) => switch (d) {
        {'bild': final Map<String, dynamic> bild} => Bild.ausJson(bild),
        {'ton': final Map<String, dynamic> ton} => Aufnahme.ausJson(ton),
        {'sticker': final Map<String, dynamic> s} => Sticker.ausJson(s),
        {'dokument': final Map<String, dynamic> dok} => Dokument.ausJson(dok),
        {'video': final Map<String, dynamic> v} => Videodatei.ausJson(v),
        _ => null,
      };

  Map<String, dynamic> inNachricht({bool? da}) => {
        art: {...zuJson(), 'da': da ?? this.da},
      };
}

class Bild extends Anhang {
  final int breite;
  final int hoehe;

  const Bild({
    required super.schluessel,
    required super.stuecke,
    required super.groesse,
    required super.da,
    required this.breite,
    required this.hoehe,
  });

  @override
  String get art => 'bild';

  @override
  Bild _mitDa(bool da) => Bild(
        schluessel: schluessel,
        stuecke: stuecke,
        groesse: groesse,
        da: da,
        breite: breite,
        hoehe: hoehe,
      );

  @override
  Map<String, dynamic> zuJson() =>
      {...super.zuJson(), 'breite': breite, 'hoehe': hoehe};

  static Bild ausJson(Map<String, dynamic> d) => Bild(
        schluessel: base64Decode(d['schluessel'] as String),
        stuecke: d['stuecke'] as int,
        groesse: d['groesse'] as int,
        da: d['da'] == true,
        breite: d['breite'] as int,
        hoehe: d['hoehe'] as int,
      );
}

/// Ein selbst verschicktes Video, gesäubert von mp4.dart. Nicht zu verwechseln
/// mit einem Link zu YouTube (video.dart).
class Videodatei extends Anhang {
  final int breite;
  final int hoehe;
  final Duration dauer;

  const Videodatei({
    required super.schluessel,
    required super.stuecke,
    required super.groesse,
    required super.da,
    required this.breite,
    required this.hoehe,
    required this.dauer,
  });

  @override
  String get art => 'video';

  @override
  String get ersatz => '[Video: Dafür brauchst du die neueste Version]';

  @override
  Videodatei _mitDa(bool da) => Videodatei(
        schluessel: schluessel,
        stuecke: stuecke,
        groesse: groesse,
        da: da,
        breite: breite,
        hoehe: hoehe,
        dauer: dauer,
      );

  @override
  Map<String, dynamic> zuJson() => {
        ...super.zuJson(),
        'breite': breite,
        'hoehe': hoehe,
        'dauer': dauer.inMilliseconds,
      };

  static Videodatei ausJson(Map<String, dynamic> d) => Videodatei(
        schluessel: base64Decode(d['schluessel'] as String),
        stuecke: d['stuecke'] as int,
        groesse: d['groesse'] as int,
        da: d['da'] == true,
        breite: d['breite'] as int,
        hoehe: d['hoehe'] as int,
        dauer: Duration(milliseconds: d['dauer'] as int),
      );
}

/// Eine Sprachnachricht.
class Aufnahme extends Anhang {
  final Uint8List wellenform; // Lautstärke in Balken, siehe ton.dart

  const Aufnahme({
    required super.schluessel,
    required super.stuecke,
    required super.groesse,
    required super.da,
    required this.wellenform,
  });

  @override
  String get art => 'ton';

  @override
  Aufnahme _mitDa(bool da) => Aufnahme(
        schluessel: schluessel,
        stuecke: stuecke,
        groesse: groesse,
        da: da,
        wellenform: wellenform,
      );

  @override
  Map<String, dynamic> zuJson() =>
      {...super.zuJson(), 'wellenform': base64Encode(wellenform)};

  static Aufnahme ausJson(Map<String, dynamic> d) => Aufnahme(
        schluessel: base64Decode(d['schluessel'] as String),
        stuecke: d['stuecke'] as int,
        groesse: d['groesse'] as int,
        da: d['da'] == true,
        wellenform: base64Decode(d['wellenform'] as String),
      );
}

/// Ein selbst gemachter Sticker: ein kleines PNG, das man sofort sieht.
class Sticker extends Anhang {
  final int breite;
  final int hoehe;

  const Sticker({
    required super.schluessel,
    required super.stuecke,
    required super.groesse,
    required super.da,
    required this.breite,
    required this.hoehe,
  });

  static const kante = 384; // höchstens so breit und hoch, in Bildpunkten
  static const hoechstens = 700 * 1000; // Bytes, mehr kann es nicht werden

  @override
  String get art => 'sticker';

  @override
  bool get verdeckt => false;

  @override
  String get ersatz => '[Sticker: Dafür brauchst du die neueste Version]';

  @override
  Sticker _mitDa(bool da) => Sticker(
        schluessel: schluessel,
        stuecke: stuecke,
        groesse: groesse,
        da: da,
        breite: breite,
        hoehe: hoehe,
      );

  @override
  Map<String, dynamic> zuJson() =>
      {...super.zuJson(), 'breite': breite, 'hoehe': hoehe};

  static Sticker ausJson(Map<String, dynamic> d) => Sticker(
        schluessel: base64Decode(d['schluessel'] as String),
        stuecke: d['stuecke'] as int,
        groesse: d['groesse'] as int,
        da: d['da'] == true,
        breite: d['breite'] as int,
        hoehe: d['hoehe'] as int,
      );
}

/// Ein PDF oder eine Word-Datei, geprüft mit [SauberesDokument].
class Dokument extends Anhang {
  final String name;
  final Dokumentart format;

  const Dokument({
    required super.schluessel,
    required super.stuecke,
    required super.groesse,
    required super.da,
    required this.name,
    required this.format,
  });

  @override
  String get art => 'dokument';

  @override
  String get ersatz => '[Dokument: Dafür brauchst du die neueste Version]';

  @override
  Dokument _mitDa(bool da) => Dokument(
        schluessel: schluessel,
        stuecke: stuecke,
        groesse: groesse,
        da: da,
        name: name,
        format: format,
      );

  @override
  Map<String, dynamic> zuJson() =>
      {...super.zuJson(), 'name': name, 'format': format.name};

  static Dokument ausJson(Map<String, dynamic> d) => Dokument(
        schluessel: base64Decode(d['schluessel'] as String),
        stuecke: d['stuecke'] as int,
        groesse: d['groesse'] as int,
        da: d['da'] == true,
        name: d['name'] as String,
        format: Dokumentart.values.byName(d['format'] as String),
      );
}

/// Eine Zeile im Chat: entweder eine Nachricht oder ein Hinweis
/// wie „Eine Nachricht war ungültig“.
class Nachricht {
  final String id;
  final int nr; // Reihenfolge im Chat
  final bool eigene;
  final String text;
  final DateTime zeit;
  final DateTime ablauf; // danach wird sie gelöscht
  /// Verschwindet nach dem Lesen. Bei Bildern und Videos ist das immer so.
  final bool nachLesen;
  final bool gesehen; // nur bei fremden Nachrichten wichtig
  final Stand stand; // nur bei eigenen Nachrichten wichtig
  final bool istHinweis;
  final Anhang? anhang;

  static const verpasst = 'Verpasster Anruf';

  /// Hat sich hier wirklich jemand gemeldet? Die meisten Hinweise sind nur
  /// technisch, zum Beispiel „Eine Nachricht war ungültig“.
  bool get vonJemandem =>
      !istHinweis ||
      text.startsWith(verpasst) ||
      text.startsWith(englisch[verpasst]!);

  /// Die Nummer der Nachricht, auf die sie antwortet. Deren Text schicken wir
  /// nicht noch einmal mit, sonst würde er hier seine Löschfrist überleben.
  final String? antwortAuf;

  /// Welches Gerät den Anhang hochgeladen hat, falls es nicht das erste Gerät
  /// des Absenders war.
  final String? quelle;

  // Nur in Gruppen:
  final String? von; // Code dessen, der sie geschrieben hat
  /// Bei eigenen: wie weit sie bei jedem Einzelnen ist. Wer eine Nachricht mit
  /// „nach dem Lesen“ gelesen hat, steht nicht mehr drin.
  final Map<String, Stand>? empfaenger;

  const Nachricht({
    required this.id,
    required this.nr,
    required this.eigene,
    required this.text,
    required this.zeit,
    required this.ablauf,
    bool nachLesen = false,
    this.gesehen = false,
    this.stand = Stand.wartet,
    this.istHinweis = false,
    this.anhang,
    this.antwortAuf,
    this.quelle,
    this.von,
    this.empfaenger,
  }) : nachLesen = nachLesen || anhang is Bild || anhang is Videodatei;

  Nachricht mit({
    DateTime? ablauf,
    bool? nachLesen,
    bool? gesehen,
    Stand? stand,
    Anhang? anhang,
    String? quelle,
    Map<String, Stand>? empfaenger,
  }) =>
      Nachricht(
        id: id,
        nr: nr,
        eigene: eigene,
        text: text,
        zeit: zeit,
        ablauf: ablauf ?? this.ablauf,
        nachLesen: nachLesen ?? this.nachLesen,
        gesehen: gesehen ?? this.gesehen,
        stand: stand ?? this.stand,
        istHinweis: istHinweis,
        anhang: anhang ?? this.anhang,
        antwortAuf: antwortAuf,
        quelle: quelle ?? this.quelle,
        von: von,
        empfaenger: empfaenger ?? this.empfaenger,
      );

  /// Unter welchen Nummern sie beim Server liegt und wie weit jede ist. In
  /// einer Gruppe bekommt jeder Empfänger seine eigene.
  Map<String, Stand> get sendungen =>
      empfaenger?.map((code, stand) => MapEntry('$id.$code', stand)) ??
      {id: stand};

  /// Der neue Stand bei einem Empfänger. In einer Gruppe zeigen wir den Stand
  /// dessen, bei dem sie am wenigsten weit ist. Abgelehnt heißt dort meistens
  /// „inzwischen ausgetreten“ und zählt nur, wenn es bei allen so ist.
  /// null = nichts Neues.
  Nachricht? mitStandBei(String? code, Stand neu) {
    if (!eigene) return null;
    if (code == null && empfaenger == null) {
      return stand == Stand.zugestellt ? null : mit(stand: neu);
    }
    final bisher = empfaenger?[code];
    if (bisher == null || bisher == Stand.zugestellt) return null;
    final alle = {...empfaenger!, code!: neu};
    final offen = alle.values.where((s) => s != Stand.abgelehnt).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    return mit(empfaenger: alle, stand: offen.firstOrNull ?? Stand.abgelehnt);
  }

  Map<String, dynamic> zuJson() => {
        'id': id,
        'nr': nr,
        'eigene': eigene,
        'text': text,
        'zeit': zeit.millisecondsSinceEpoch,
        'ablauf': ablauf.millisecondsSinceEpoch,
        'nachLesen': nachLesen,
        'gesehen': gesehen,
        'stand': stand.name,
        if (istHinweis) 'hinweis': true,
        ...?anhang?.inNachricht(),
        'antwort': ?antwortAuf,
        'quelle': ?quelle,
        'von': ?von,
        'empfaenger': ?empfaenger?.map((code, s) => MapEntry(code, s.name)),
      };

  static Nachricht ausJson(Map<String, dynamic> d) => Nachricht(
        id: d['id'] as String,
        nr: d['nr'] as int,
        eigene: d['eigene'] as bool,
        text: d['text'] as String,
        zeit: _zeit(d['zeit']),
        ablauf: _zeit(d['ablauf']),
        nachLesen: d['nachLesen'] as bool,
        gesehen: d['gesehen'] as bool,
        stand: Stand.values.byName(d['stand'] as String),
        istHinweis: d['hinweis'] == true,
        anhang: Anhang.ausNachricht(d),
        antwortAuf: d['antwort'] as String?,
        quelle: d['quelle'] as String?,
        von: d['von'] as String?,
        empfaenger: (d['empfaenger'] as Map<String, dynamic>?)?.map(
          (code, s) => MapEntry(code, Stand.values.byName(s as String)),
        ),
      );

  static DateTime _zeit(dynamic ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms as int, isUtc: true);

  /// Uhrzeit am Gerät als Text, z. B. „09:05“
  String get uhrzeit {
    final hier = zeit.toLocal();
    final stunde = hier.hour.toString().padLeft(2, '0');
    final minute = hier.minute.toString().padLeft(2, '0');
    return '$stunde:$minute';
  }
}
