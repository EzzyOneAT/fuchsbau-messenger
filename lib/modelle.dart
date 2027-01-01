import 'gruppe.dart';

/// Das eigene Konto auf diesem Gerät.
class Konto {
  final String name;
  final String code; // aus dem öffentlichen Schlüssel berechnet

  /// Eine lange Zufallszahl. Damit beweist die App dem Server, dass das
  /// Konto dir gehört. Sie wird niemandem angezeigt.
  final String geheim;
  final Uri adresse;

  /// Code und Fingerabdruck des Servers. Leer bei Konten aus der Zeit vor
  /// TLS. Dann muss man den Server-Code einmal nachtragen.
  final String serverCode;
  final String fingerabdruck;

  const Konto({
    required this.name,
    required this.code,
    required this.geheim,
    required this.adresse,
    required this.serverCode,
    required this.fingerabdruck,
  });

  Konto mitServer(Uri adresse, String serverCode, String fingerabdruck) => Konto(
        name: name,
        code: code,
        geheim: geheim,
        adresse: adresse,
        serverCode: serverCode,
        fingerabdruck: fingerabdruck,
      );

  Konto mitGeheim(String geheim) => Konto(
        name: name,
        code: code,
        geheim: geheim,
        adresse: adresse,
        serverCode: serverCode,
        fingerabdruck: fingerabdruck,
      );

  Konto mitName(String name) => Konto(
        name: name,
        code: code,
        geheim: geheim,
        adresse: adresse,
        serverCode: serverCode,
        fingerabdruck: fingerabdruck,
      );

  Map<String, String> zuJson() => {
        'name': name,
        'code': code,
        'geheim': geheim,
        'adresse': adresse.toString(),
        'server_code': serverCode,
        'fingerabdruck': fingerabdruck,
      };

  static Konto ausJson(Map<String, dynamic> daten) => Konto(
        name: daten['name'] as String,
        code: daten['code'] as String,
        geheim: daten['geheim'] as String,
        adresse: Uri.parse(daten['adresse'] as String).replace(scheme: 'wss'),
        serverCode: daten['server_code'] as String? ?? '',
        fingerabdruck: daten['fingerabdruck'] as String? ?? '',
      );
}

/// Jemand, mit dem man schreiben kann, oder der eine Anfrage geschickt hat.
class Kontakt {
  final String code;
  final String name;
  final bool online;

  /// true, wenn der Schlüssel vom Server nachweislich zum Code gehört.
  final bool geprueft;

  const Kontakt({
    required this.code,
    required this.name,
    this.online = false,
    this.geprueft = false,
  });

  static Kontakt ausJson(Map<String, dynamic> daten) => Kontakt(
        code: daten['code'] as String,
        // Der Server prüft Namen auch. Aber darauf verlassen wir uns nicht.
        name: (daten['name'] as String).trim().isEmpty
            ? daten['code'] as String
            : Gruppe.saubererName(daten['name'] as String, 20),
        online: daten['online'] == true,
      );
}
