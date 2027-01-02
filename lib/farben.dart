import 'package:material_ui/material_ui.dart';

import 'sprache.dart';
import 'status.dart';

/// Die Farben, zwischen denen man wählen kann. Ein eigenes dazu: eine weitere
/// Zeile hier genügt.
enum Farbschema {
  fuchsbau(
    'Fuchsbau',
    hintergrund: Color(0xFF050D14),
    leiste: Color(0xFF0A1A20),
    karte: Color(0xFF0E2228),
    rand: Color(0xFF1C3A40),
    eigeneBlase: Color(0xFFA84412), // Fuchs-Orange
    fremdeBlase: Color(0xFF14302E), // dunkles Grün
    akzent: Color(0xFFFF8A3D),
    aufAkzent: Color(0xFF2B1000),
  ),
  axolotl(
    'Axolotl',
    hintergrund: Color(0xFF0F0812),
    leiste: Color(0xFF1C1022),
    karte: Color(0xFF24162C),
    rand: Color(0xFF43284F),
    eigeneBlase: Color(0xFFA32C62),
    fremdeBlase: Color(0xFF2F1D3D),
    akzent: Color(0xFFFF8FB8),
    aufAkzent: Color(0xFF3A0019),
  ),
  polarfuchs(
    'Polarfuchs',
    hintergrund: Color(0xFF050A14),
    leiste: Color(0xFF0A1526),
    karte: Color(0xFF101E34),
    rand: Color(0xFF203858),
    eigeneBlase: Color(0xFF1F5FA8),
    fremdeBlase: Color(0xFF182A45),
    akzent: Color(0xFF7CC4FF),
    aufAkzent: Color(0xFF00213A),
  ),
  waldnacht(
    'Waldnacht',
    hintergrund: Color(0xFF060D08),
    leiste: Color(0xFF0D1C11),
    karte: Color(0xFF13271A),
    rand: Color(0xFF25452F),
    eigeneBlase: Color(0xFF2B713A),
    fremdeBlase: Color(0xFF1B3122),
    akzent: Color(0xFFA6DE6E),
    aufAkzent: Color(0xFF112600),
  ),
  tiefsee(
    'Tiefsee',
    hintergrund: Color(0xFF030D10),
    leiste: Color(0xFF071B20),
    karte: Color(0xFF0B262C),
    rand: Color(0xFF17444D),
    eigeneBlase: Color(0xFF0C6A72),
    fremdeBlase: Color(0xFF122F42),
    akzent: Color(0xFF45DDE6),
    aufAkzent: Color(0xFF00282B),
  ),
  taubenschlag(
    'Taubenschlag',
    hintergrund: Color(0xFF0B0C10),
    leiste: Color(0xFF17191F),
    karte: Color(0xFF1F222A),
    rand: Color(0xFF363A46),
    eigeneBlase: Color(0xFF6647A8),
    fremdeBlase: Color(0xFF2A2E38), // Taubengrau
    akzent: Color(0xFFC3ABFF),
    aufAkzent: Color(0xFF22084F),
  );

  const Farbschema(
    this._text, {
    required this.hintergrund,
    required this.leiste,
    required this.karte,
    required this.rand,
    required this.eigeneBlase,
    required this.fremdeBlase,
    required this.akzent,
    required this.aufAkzent,
  });

  final String _text;
  String get text => tr(_text);
  final Color hintergrund;
  final Color leiste;
  final Color karte;
  final Color rand;
  final Color eigeneBlase;
  final Color fremdeBlase;
  final Color akzent; // zum Hervorheben
  final Color aufAkzent; // Schrift darauf
}

/// Alle eigenen Farben an einem Ort.
class Farben {
  static Farbschema schema = Farbschema.fuchsbau;

  static Color get hintergrund => schema.hintergrund;
  static Color get leiste => schema.leiste;
  static Color get karte => schema.karte;
  static Color get rand => schema.rand;
  static Color get eigeneBlase => schema.eigeneBlase;
  static Color get fremdeBlase => schema.fremdeBlase;
  static Color get fuchs => schema.akzent;

  // Die bedeuten etwas und bleiben darum immer gleich:
  static const minze = Color(0xFF7FE3B5); // „alles gut“: online, sicher
  static const gelb = Color(0xFFFFC94D); // abwesend
  static const warnung = Color(0xFFFF6B6B);
  static const leise = Color(0xFFA9BCC0); // Nebensächliches

  static Color fuer(Lage lage) => switch (lage) {
        Lage.da => minze,
        Lage.abwesend => gelb,
        Lage.nichtStoeren => warnung,
      };
}

/// Wechselt die Farben und zeichnet alles neu, auch die Seiten darunter. Sonst
/// blieben dort die alten stehen. false, wenn sich nichts geändert hat.
bool farbenWechseln(Farbschema schema) {
  if (Farben.schema == schema) return false;
  Farben.schema = schema;
  void neu(Element teil) {
    teil
      ..markNeedsBuild()
      ..visitChildren(neu);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(neu);
  return true;
}

/// Das Aussehen der ganzen App.
ThemeData fuchsbauDesign() {
  final farben = ColorScheme.fromSeed(
    seedColor: Farben.fuchs,
    brightness: Brightness.dark,
    primary: Farben.fuchs,
    onPrimary: Farben.schema.aufAkzent,
    secondary: Farben.minze,
    onSecondary: const Color(0xFF00291A),
    surface: Farben.hintergrund,
    error: Farben.warnung,
  );
  final rund = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  OutlineInputBorder rahmen(Color farbe, [double breite = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: farbe, width: breite),
      );
  return ThemeData(
    colorScheme: farben,
    scaffoldBackgroundColor: Farben.hintergrund,
    appBarTheme: AppBarTheme(
      backgroundColor: Farben.leiste,
      surfaceTintColor: Colors.transparent,
    ),
    textTheme: const TextTheme(
      // Überschrift in der oberen Leiste
      titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: farben.primary,
      foregroundColor: farben.onPrimary,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Farben.hintergrund,
      enabledBorder: rahmen(Farben.rand),
      focusedBorder: rahmen(Farben.fuchs, 2),
      errorBorder: rahmen(Farben.warnung),
      focusedErrorBorder: rahmen(Farben.warnung, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: rund,
        minimumSize: const Size(0, 48),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: rund,
        minimumSize: const Size(0, 48),
        side: BorderSide(color: Farben.rand),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Farben.rand,
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: rund,
    ),
    dialogTheme: DialogThemeData(backgroundColor: Farben.karte),
    popupMenuTheme: PopupMenuThemeData(color: Farben.karte),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: Farben.karte),
    dividerTheme: DividerThemeData(color: Farben.rand),
  );
}
