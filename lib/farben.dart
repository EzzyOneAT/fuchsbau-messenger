import 'package:material_ui/material_ui.dart';

import 'status.dart';

/// Alle eigenen Farben an einem Ort. Änderst du hier etwas,
/// ändert es sich in der ganzen App.
class Farben {
  static const hintergrund = Color(0xFF050D14);
  static const leiste = Color(0xFF0A1A20);
  static const karte = Color(0xFF0E2228);
  static const rand = Color(0xFF1C3A40);
  static const eigeneBlase = Color(0xFFA84412); // Fuchs-Orange
  static const fremdeBlase = Color(0xFF14302E); // dunkles Grün
  static const fuchs = Color(0xFFFF8A3D); // helles Orange zum Hervorheben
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

/// Das Aussehen der ganzen App.
ThemeData fuchsbauDesign() {
  final farben = ColorScheme.fromSeed(
    seedColor: Farben.fuchs,
    brightness: Brightness.dark,
    primary: Farben.fuchs,
    onPrimary: const Color(0xFF2B1000),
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
    appBarTheme: const AppBarTheme(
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
        side: const BorderSide(color: Farben.rand),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Farben.rand,
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: rund,
    ),
    dialogTheme: const DialogThemeData(backgroundColor: Farben.karte),
    popupMenuTheme: const PopupMenuThemeData(color: Farben.karte),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Farben.karte),
    dividerTheme: const DividerThemeData(color: Farben.rand),
  );
}
