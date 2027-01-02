import 'englisch.dart';

/// Was man in den Einstellungen wählen kann.
enum Sprache {
  automatisch('Automatisch, wie das Gerät'),
  deutsch('Deutsch'),
  englisch('English');

  const Sprache(this._text);
  final String _text;
  String get text => tr(_text);
}

/// Die Texte stehen auf Deutsch im Code. Für jede andere Sprache gibt es eine
/// Liste. Ist sie leer, bleibt alles deutsch.
Map<String, String> _liste = const {};

bool get aufEnglisch => identical(_liste, englisch);

/// [geraet] ist die Sprache des Geräts, zum Beispiel „de“. Gibt true zurück,
/// wenn sich etwas geändert hat.
bool spracheWechseln(Sprache wahl, String geraet) {
  final vorher = aufEnglisch;
  _liste = switch (wahl) {
    Sprache.englisch => englisch,
    Sprache.automatisch when geraet != 'de' => englisch,
    _ => const {},
  };
  return vorher != aufEnglisch;
}

final _stelle = RegExp(r'\{(\d)\}');

/// Übersetzt einen Text. In {1}, {2} und so weiter kommen die [werte].
///
/// Was nicht in der Liste steht, bleibt, wie es ist. Das gilt auch für
/// Meldungen eines neueren Servers.
String tr(String deutsch, [List<Object> werte = const []]) {
  final text = _liste[deutsch] ?? deutsch;
  if (werte.isEmpty) return text;
  return text.replaceAllMapped(_stelle, (m) => '${werte[int.parse(m[1]!) - 1]}');
}
