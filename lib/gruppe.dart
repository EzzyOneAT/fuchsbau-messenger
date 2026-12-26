import 'code.dart';

/// Ist jemand schon dabei? Die Reihenfolge ist dieselbe wie am Server.
enum Dabei { eingeladen, ja, weg }

class Mitglied {
  final String code;
  final String name;
  final Dabei dabei;
  const Mitglied(this.code, this.name, [this.dabei = Dabei.eingeladen]);
}

/// Eine Gruppe, so wie sie auf diesem Gerät gespeichert ist.
///
/// Wer Mitglied ist, bestimmt nur der „Chef“, also wer sie angelegt hat. Seine
/// Liste kommt Ende-zu-Ende-verschlüsselt. Der Server kann darum niemanden
/// heimlich dazusetzen.
class Gruppe {
  static const maxMitglieder = 20; // mit mir, genau wie am Server
  static const maxName = 30;

  final String id;
  final String name;
  final String chef; // Code
  final int nr; // zählt die Fassungen der Mitgliederliste
  final bool beigetreten; // false = nur eingeladen
  final List<Mitglied> mitglieder; // auch der Chef und ich

  const Gruppe({
    required this.id,
    required this.name,
    required this.chef,
    required this.nr,
    required this.beigetreten,
    required this.mitglieder,
  });

  Mitglied? mitglied(String code) =>
      mitglieder.where((m) => m.code == code).firstOrNull;

  bool hat(String code) => mitglied(code) != null;

  /// Alle außer mir, die zugestimmt haben.
  List<String> empfaenger(String ich) => [
        for (final m in mitglieder)
          if (m.dabei == Dabei.ja && m.code != ich) m.code,
      ];

  Gruppe mit({String? name, int? nr, bool? beigetreten, List<Mitglied>? mitglieder}) =>
      Gruppe(
        id: id,
        name: name ?? this.name,
        chef: chef,
        nr: nr ?? this.nr,
        beigetreten: beigetreten ?? this.beigetreten,
        mitglieder: mitglieder ?? this.mitglieder,
      );

  /// Übernimmt vom Server, wer zugestimmt hat. Er kann damit nur jemanden
  /// ausblenden, aber nie jemanden hinzufügen.
  Gruppe mitStaenden(Map<String, Dabei> staende) {
    Dabei neu(Mitglied m) => staende[m.code] ?? Dabei.weg;
    if (mitglieder.every((m) => m.dabei == neu(m))) return this;
    return mit(mitglieder: [
      for (final m in mitglieder) Mitglied(m.code, m.name, neu(m)),
    ]);
  }

  // ---------------------------------------------------------------
  // Auf dem Gerät
  // ---------------------------------------------------------------

  Map<String, dynamic> zuJson() => {
        'id': id,
        'name': name,
        'chef': chef,
        'nr': nr,
        'beigetreten': beigetreten,
        'mitglieder': [
          for (final m in mitglieder) [m.code, m.name, m.dabei.index],
        ],
      };

  static Gruppe ausJson(Map<String, dynamic> d) => Gruppe(
        id: d['id'] as String,
        name: d['name'] as String,
        chef: d['chef'] as String,
        nr: d['nr'] as int,
        beigetreten: d['beigetreten'] as bool,
        mitglieder: [
          for (final m in (d['mitglieder'] as List).cast<List<dynamic>>())
            Mitglied(m[0] as String, m[1] as String, Dabei.values[m[2] as int]),
        ],
      );

  // ---------------------------------------------------------------
  // Was der Chef an die anderen schickt
  // ---------------------------------------------------------------

  Map<String, dynamic> zurNachricht() => {
        'art': 'gruppe',
        'gruppe': id,
        'name': name,
        'nr': nr,
        'mitglieder': [
          for (final m in mitglieder) [m.code, m.name],
        ],
      };

  static final _idMuster = RegExp(r'^[A-Za-z0-9_-]{16}$');

  /// Prüft jede Angabe. Der Chef ist immer der, von dem sie kommt.
  static Gruppe ausNachricht(String von, Map<String, dynamic> d) {
    final id = d['gruppe'] as String;
    final nr = d['nr'] as int;
    final mitglieder = [
      for (final m in (d['mitglieder'] as List).cast<List<dynamic>>())
        Mitglied(m[0] as String, saubererName(m[1] as String, 20)),
    ];
    final codes = {for (final m in mitglieder) m.code};
    final passt = _idMuster.hasMatch(id) &&
        nr > 0 &&
        mitglieder.length <= maxMitglieder &&
        codes.length == mitglieder.length &&
        codes.every((code) => codeLesen(code) == code) &&
        codes.contains(von);
    if (!passt) throw const FormatException('gruppe');
    return Gruppe(
      id: id,
      name: saubererName(d['name'] as String, maxName),
      chef: von,
      nr: nr,
      beigetreten: false,
      mitglieder: mitglieder,
    );
  }

  /// Ohne Zeilenumbrüche und unsichtbare Zeichen, mit denen man die Anzeige
  /// durcheinanderbringen könnte.
  static String saubererName(String text, int laenge) {
    final sauber =
        text.replaceAll(RegExp(r'[\p{C}\p{Z}]+', unicode: true), ' ').trim();
    if (sauber.isEmpty) return '?';
    return String.fromCharCodes(sauber.runes.take(laenge));
  }
}
