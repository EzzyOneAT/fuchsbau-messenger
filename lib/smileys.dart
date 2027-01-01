/// Die eigenen Smileys vom Fuchsbau. Ohne Flutter, damit es sich leicht testen
/// lässt. Die Bilder liegen in assets/smileys, die Zeichnungen dazu in smileys.
///
/// In einer Nachricht steht nur der Name, zum Beispiel „:revolver:“. Ältere
/// Versionen, die einen Smiley noch nicht kennen, zeigen einfach dieses Wort.
class Smileys {
  static const alle = [
    ...['fuchs', 'fuchs_cool', 'fuchs_liebe', 'fuchs_zwinker', 'fuchs_wein'],
    ...['fuchs_wut', 'fuchs_schreck', 'fuchs_schlaf', 'fuchs_daneben'],
    ...['fuchs_lach', 'fuchs_denk', 'fuchs_party'],
    ...['starr', 'daneben', 'schief', 'panik', 'leer', 'lach', 'zwinker'],
    ...['cool', 'denk', 'kotz', 'tot', 'teufel', 'clown', 'geist', 'axolotl'],
    ...['axolotl_froh', 'axolotl_lach', 'axolotl_liebe', 'axolotl_wein'],
    ...['axolotl_cool', 'axolotl_schreck', 'axolotl_schlaf', 'axolotl_party'],
    ...['axolotl_daneben', 'axolotl_zwinker', 'axolotl_wut'],
    ...['taube_cool', 'taube_pimp', 'taube_muskel', 'taube_stress'],
    ...['taube_agent', 'taube_post', 'taube_doof'],
    ...['revolver', 'schrotflinte', 'm4', 'ak47', 'messer', 'messer_blut'],
    ...['bombe', 'totenkopf', 'herz', 'feuer', 'bier', 'prost', 'himbeere'],
    ...['aubergine', 'banane'],
    ...['gurke', 'karotte', 'spargel', 'wurst', 'kaktus', 'pilz', 'rakete'],
    ...['bekifft', 'joint', 'hanfblatt'],
  ];

  static final muster = RegExp(':(${alle.join('|')}):');

  static String wort(String name) => ':$name:';

  // Im Eingabefeld ist ein Smiley ein einziges Zeichen, damit man ihn mit
  // einem Druck wieder löschen kann. Dafür gibt es in Unicode einen Bereich,
  // der absichtlich frei ist.
  static const _erstes = 0xE000;

  static final imFeld = RegExp(
    '[${String.fromCharCode(_erstes)}-${String.fromCharCode(_erstes + alle.length - 1)}]',
  );

  static String zeichen(String name) =>
      String.fromCharCode(_erstes + alle.indexOf(name));

  static String name(String zeichen) => alle[zeichen.codeUnitAt(0) - _erstes];

  static String ausFeld(String text) =>
      text.replaceAllMapped(imFeld, (m) => wort(name(m[0]!)));

  static String insFeld(String text) =>
      text.replaceAllMapped(muster, (m) => zeichen(m[1]!));
}
