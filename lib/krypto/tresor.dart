import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

/// Der Tresor wurde geschlossen, weil das Konto gelöscht wird.
class TresorGeschlossen implements Exception {
  const TresorGeschlossen();
}

/// Hier liegen alle geheimen Schlüssel, Sitzungen und Chats, verschlüsselt mit
/// AES-256-GCM-SIV in einer einzigen Datei.
///
/// Wichtigste Regel (aus der Anleitung von libsignal): Eine Änderung muss
/// SICHER GESPEICHERT sein, bevor wir den Geheimtext verschicken oder den
/// Klartext anzeigen. Sonst könnte nach einem Absturz derselbe
/// Nachrichten-Schlüssel zweimal benutzt werden. Darum gibt es
/// [transaktion]: Sie speichert erst und gibt dann das Ergebnis heraus.
class Tresor {
  Tresor._(this._datei, this._schluessel, this._daten);

  /// Ohne Datei, nur für Tests.
  Tresor.imSpeicher([Map<String, Uint8List>? daten])
      : this._(null, null, {...?daten});

  static final _zusatz = utf8.encode('Fuchsbau-Tresor-1');

  final File? _datei;
  final Uint8List? _schluessel;
  Map<String, Uint8List> _daten;
  Map<String, Uint8List?>? _entwurf;
  Future<void> _warteschlange = Future<void>.value();
  bool _zu = false;

  /// Erfährt nach jeder gespeicherten Transaktion, was sich geändert hat und
  /// was vorher dort stand. Außer es wurde mit „melden: false“ geschrieben.
  void Function(Map<String, Uint8List?> vorher)? nachAenderung;
  final _ohneMeldung = <String>{};

  /// Öffnet den Tresor oder legt ihn neu an. Passt der Schlüssel nicht oder
  /// wurde die Datei verändert, gibt es einen Fehler.
  static Future<Tresor> oeffnen(File datei, Uint8List schluessel) async {
    if (!datei.existsSync()) return Tresor._(datei, schluessel, {});
    final bytes = await datei.readAsBytes();
    if (bytes.length < 28) throw const FormatException('Tresor beschädigt');
    final klar = Aes256GcmSiv(key: schluessel).decrypt(
      nonce: Uint8List.sublistView(bytes, 0, 12),
      ciphertext: Uint8List.sublistView(bytes, 12),
      associatedData: _zusatz,
    );
    final json = jsonDecode(utf8.decode(klar)) as Map<String, dynamic>;
    return Tresor._(datei, schluessel, {
      for (final e in json.entries) e.key: base64Decode(e.value as String),
    });
  }

  /// Hier liegen die verschlüsselten Bilder (siehe dateien.dart).
  late final Directory dateiOrdner = switch (_datei) {
    // Nur in Tests. Entsteht erst, wenn wirklich ein Bild kommt.
    null => Directory('${Directory.systemTemp.path}/fuchsbau_test_'
        '${base64UrlEncode(zufall(9))}'),
    final datei => bilderOrdner(datei),
  };

  static Directory bilderOrdner(File tresor) => Directory(
        '${tresor.parent.path}${Platform.pathSeparator}bilder',
      );

  static Uint8List zufall(int laenge) {
    final quelle = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(laenge, (_) => quelle.nextInt(256)),
    );
  }

  Uint8List? lesen(String name) {
    final entwurf = _entwurf;
    if (entwurf != null && entwurf.containsKey(name)) return entwurf[name];
    return _daten[name];
  }

  List<String> namen(String anfang) => {
        ..._daten.keys,
        ...?_entwurf?.keys,
      }.where((n) => n.startsWith(anfang) && lesen(n) != null).toList();

  /// Ändert einen Eintrag. null löscht ihn. Nur in einer [transaktion].
  void schreiben(String name, Uint8List? wert, {bool melden = true}) {
    final entwurf = _entwurf;
    if (entwurf == null) throw StateError('Schreiben nur in einer Transaktion');
    entwurf[name] = wert;
    if (!melden) _ohneMeldung.add(name);
  }

  /// Führt [aktion] allein aus (nie zwei gleichzeitig), speichert alle
  /// Änderungen und gibt erst DANN das Ergebnis zurück. Geht etwas schief,
  /// bleibt alles beim Alten, und es wird nichts herausgegeben.
  Future<T> transaktion<T>(Future<T> Function() aktion) {
    final lauf = _warteschlange.then((_) async {
      if (_zu) throw const TresorGeschlossen();
      final entwurf = _entwurf = {};
      try {
        final ergebnis = await aktion();
        if (entwurf.isNotEmpty) {
          final neu = {..._daten};
          for (final e in entwurf.entries) {
            final wert = e.value;
            wert == null ? neu.remove(e.key) : neu[e.key] = wert;
          }
          final vorher = {
            for (final name in entwurf.keys)
              if (!_ohneMeldung.contains(name)) name: _daten[name],
          };
          await _speichern(neu);
          _daten = neu;
          _entwurf = null;
          nachAenderung?.call(vorher);
        }
        return ergebnis;
      } finally {
        _entwurf = null;
        _ohneMeldung.clear();
      }
    });
    _warteschlange = lauf.then<void>((_) {}, onError: (Object _) {});
    return lauf;
  }

  /// Wartet, bis alles fertig ist, und erlaubt danach keine Änderung mehr.
  /// Sonst könnte eine verspätete Speicherung eine gelöschte Datei wieder
  /// anlegen.
  Future<void> schliessen() async {
    _zu = true;
    await _warteschlange;
    _daten = {};
  }

  Future<void> _speichern(Map<String, Uint8List> daten) async {
    final datei = _datei;
    final schluessel = _schluessel;
    if (datei == null || schluessel == null) return;
    final klar = utf8.encode(
      jsonEncode({for (final e in daten.entries) e.key: base64Encode(e.value)}),
    );
    final nonce = zufall(12); // jedes Mal neu
    final geheim = Aes256GcmSiv(key: schluessel).encrypt(
      nonce: nonce,
      plaintext: klar,
      associatedData: _zusatz,
    );
    // Erst eine zweite Datei schreiben, dann austauschen. So ist nach einem
    // Stromausfall immer entweder der alte oder der neue Stand da.
    final neben = File('${datei.path}.neu');
    await neben.writeAsBytes([...nonce, ...geheim], flush: true);
    await neben.rename(datei.path);
  }

  /// Nur für Tests: eine Kopie, als hätte jemand das Handy gestohlen.
  Map<String, Uint8List> kopie() => {
        for (final e in _daten.entries) e.key: Uint8List.fromList(e.value),
      };
}
