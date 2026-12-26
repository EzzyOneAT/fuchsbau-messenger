import 'code.dart';

/// Macht aus der Eingabe (z. B. „192.168.8.20“) eine vollständige
/// Server-Adresse („wss://192.168.8.20:8765“). Das zweite s in „wss“ steht
/// für „secure“: Es gibt nur noch Verbindungen mit TLS.
/// Gibt null zurück, wenn die Eingabe keine Adresse sein kann.
Uri? serverAdresse(String eingabe) {
  final teile = eingabe.trim().toLowerCase().split(':');
  if (teile.length > 2) return null;

  final port = teile.length == 2 ? int.tryParse(teile[1]) : 8765;
  if (port == null || port < 1 || port > 65535) return null;
  if (!_istIp(teile[0]) && !_istName(teile[0])) return null;

  return Uri(scheme: 'wss', host: teile[0], port: port);
}

bool _istIp(String text) {
  if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(text)) return false;
  return text.split('.').every((zahl) => int.parse(zahl) <= 255);
}

/// Ein Name wie „chat.beispiel.at“. Die Endung darf keine Zahl sein.
bool _istName(String text) =>
    text.length <= 253 &&
    RegExp(r'^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)*[a-z]([a-z0-9-]{0,61}[a-z0-9])?$')
        .hasMatch(text);

/// Was in einer Einladung steht: Adresse, Server-Code und Einladungs-Code.
String serverText(Uri adresse, String serverCode, String einladung) =>
    'fuchsbau://${adresse.host}:${adresse.port}/$serverCode/$einladung';

/// Liest eine Einladung. null, wenn es keine ist.
({Uri adresse, String code, String einladung})? serverTextLesen(String text) {
  const anfang = 'fuchsbau://';
  final sauber = text.trim();
  if (!sauber.startsWith(anfang)) return null;
  final teile = sauber.substring(anfang.length).split('/');
  if (teile.length != 3) return null;
  final adresse = serverAdresse(teile[0]);
  final code = serverCodeLesen(teile[1]);
  final einladung = einladungLesen(teile[2]);
  if (adresse == null || code == null || einladung == null) return null;
  return (adresse: adresse, code: code, einladung: einladung);
}
