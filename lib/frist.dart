import 'sprache.dart';

/// Wie lange eine Nachricht lebt. Länger als 24 Stunden gibt es nicht.
enum Frist {
  stunden24('24 Stunden', Duration(hours: 24)),
  stunden12('12 Stunden', Duration(hours: 12)),
  stunden8('8 Stunden', Duration(hours: 8)),
  stunden4('4 Stunden', Duration(hours: 4)),
  stunde1('1 Stunde', Duration(hours: 1)),

  /// Verschwindet nach dem Lesen. Liest sie niemand, dann nach 24 Stunden.
  nachLesen('dem Lesen', Duration(hours: 24));

  const Frist(this._text, this.dauer);
  final String _text;
  String get text => tr(_text);
  final Duration dauer;

  static const laengste = Duration(hours: 24);

  /// So lange bleibt eine gelesene Nachricht noch stehen, außer man
  /// verlässt den Chat vorher.
  static const nachlesezeit = Duration(minutes: 1);

  /// So lange kann man ein Bild ansehen, bevor es sich löscht.
  static const bildzeit = Duration(seconds: 10);

  /// So viel Zeit hat man bei einem Video zusätzlich zu seiner Länge.
  static const videozeit = Duration(minutes: 5);
}

/// Restzeit als kurzer Text, z. B. „noch 23 Std“ oder „noch 45 Sek“.
String restText(Duration rest) {
  if (rest.inMinutes >= 60) return tr('noch {1} Std', [(rest.inMinutes / 60).round()]);
  if (rest.inSeconds >= 60) return tr('noch {1} Min', [rest.inMinutes]);
  if (rest.inSeconds >= 1) return tr('noch {1} Sek', [rest.inSeconds]);
  return tr('gleich weg');
}
