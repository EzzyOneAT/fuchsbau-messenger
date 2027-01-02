import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'krypto/code_bindung.dart';
import 'sprache.dart';

/// Ein Fehler, dessen Text wir direkt anzeigen können.
class VerbindungsFehler implements Exception {
  final String _text;
  const VerbindungsFehler(this._text);
  String get text => tr(_text);
  @override
  String toString() => 'VerbindungsFehler: $text';
}

/// Am anderen Ende ist NICHT unser Server. Es wurde nichts gesendet.
class FremderServer extends VerbindungsFehler {
  const FremderServer()
      : super('ACHTUNG: Das ist nicht dein Server! Der Server-Code passt '
            'nicht. Es wurde nichts gesendet.');
}

/// Die TLS-Verbindung zum Server.
///
/// Eine Webseite erkennt man daran, dass eine bekannte Firma ihr Zertifikat
/// unterschrieben hat. Wir verlassen uns auf keine Firma, sondern nur auf
/// UNSER Zertifikat: Sein Fingerabdruck wird beim Anlegen des Kontos mit dem
/// Server-Code geprüft und dann gemerkt („Pinning“). Jeder andere Server
/// wird abgelehnt, bevor auch nur ein Byte von uns hinausgeht.
class Leitung {
  static const _geduld = Duration(seconds: 8);

  // Ohne die Stammzertifikate des Geräts, und nur mit TLS 1.3.
  static final _kontext = SecurityContext(withTrustedRoots: false)
    ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;

  static VerbindungsFehler _nichtErreichbar(Uri adresse) => VerbindungsFehler(
        tr(
          'Unter {1}:{2} antwortet kein Server. Läuft '
          'er, und stimmt die Adresse? Der Server-Code wurde noch nicht geprüft.',
          [adresse.host, adresse.port],
        ),
      );

  static String fingerabdruck(Uint8List der) =>
      base64Encode(sha256.convert(der).bytes);

  static Uint8List _zertifikat(SecureSocket socket) =>
      socket.peerCertificate?.der ?? Uint8List(0);

  /// Baut nur TLS auf. Hier wird noch NICHTS geprüft! Das macht danach der
  /// Aufrufer mit dem Zertifikat, das der Server wirklich benutzt hat.
  static Future<ConnectionTask<SecureSocket>> _starten(Uri adresse) =>
      SecureSocket.startConnect(
        adresse.host,
        adresse.port,
        context: _kontext,
        onBadCertificate: (_) => true,
      );

  /// Passt der Server zum Code? Gibt seinen Fingerabdruck zurück.
  static Future<String> pruefen(Uri adresse, String serverCode) async {
    final Uint8List der;
    try {
      final versuch = await _starten(adresse);
      final socket = await versuch.socket.timeout(_geduld, onTimeout: () {
        versuch.cancel();
        throw TimeoutException(null);
      });
      der = _zertifikat(socket);
      socket.destroy();
    } on Exception {
      throw _nichtErreichbar(adresse);
    }
    if (await codeAusZertifikat(der) != serverCode) throw const FremderServer();
    return fingerabdruck(der);
  }

  /// Öffnet den WebSocket, aber nur zu dem Server mit diesem Fingerabdruck.
  /// [gleichGross]: nichts zusammendrücken. Sonst wären gleich große Pakete auf
  /// dem Weg nicht mehr gleich groß.
  static Future<WebSocket> oeffnen(
    Uri adresse,
    String fingerabdruck, {
    bool gleichGross = false,
  }) async {
    var fremd = false;
    final client = HttpClient(context: _kontext)
      ..findProxy = null
      ..connectionFactory = (_, _, _) async {
        final versuch = await _starten(adresse);
        Future<SecureSocket> geprueft() async {
          final socket = await versuch.socket;
          if (Leitung.fingerabdruck(_zertifikat(socket)) == fingerabdruck) {
            return socket;
          }
          fremd = true;
          socket.destroy();
          throw const HandshakeException('Fremdes Zertifikat');
        }

        return ConnectionTask.fromSocket(geprueft(), versuch.cancel);
      };
    try {
      final socket = await WebSocket.connect(
        adresse.toString(),
        customClient: client,
        compression: gleichGross
            ? CompressionOptions.compressionOff
            : CompressionOptions.compressionDefault,
      ).timeout(_geduld);
      // Alle 30 Sekunden prüfen, ob die Verbindung noch lebt.
      socket.pingInterval = const Duration(seconds: 30);
      return socket;
    } on Exception {
      client.close(force: true);
      if (fremd) throw const FremderServer();
      throw _nichtErreichbar(adresse);
    }
  }
}
