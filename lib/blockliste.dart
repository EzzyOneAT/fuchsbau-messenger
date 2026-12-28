import 'dart:convert';
import 'dart:typed_data';

import 'krypto/tresor.dart';

/// Wen ich blockiert habe. Steht im Tresor UND am Server. So hilft es auch,
/// wenn der Server sich nicht daran hält.
class Blockliste {
  Blockliste(this._tresor);
  final Tresor _tresor;

  // Eben freigegeben, aber der Server hat es noch nicht bestätigt.
  final _wirdFrei = <String>{};
  // Dem Server auf dieser Verbindung schon gemeldet.
  final _gemeldet = <String>{};

  static String _name(String code) => 'blockiert/$code';

  bool hat(String code) => _tresor.lesen(_name(code)) != null;

  /// Codes und Namen, nach Namen sortiert.
  List<({String code, String name})> get alle => [
        for (final eintrag in _tresor.namen('blockiert/'))
          (code: eintrag.split('/')[1], name: utf8.decode(_tresor.lesen(eintrag)!)),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Future<void> eintragen(String code, String name) => _tresor.transaktion(() async {
        _wirdFrei.remove(code);
        _tresor.schreiben(_name(code), utf8.encode(name));
      });

  /// Gilt erst, wenn der Server es bestätigt hat (siehe [abgleichen]).
  void freigeben(String code) => _wirdFrei.add(code);

  /// An meinem anderen Gerät blockiert oder (null) freigegeben. Nur in einer
  /// Transaktion.
  void vomAnderen(String code, Uint8List? name) {
    if (name == null) {
      if (hat(code)) freigeben(code);
    } else if (!hat(code)) {
      // Sonst weiß ich es schon vom Server und gebe ihn vielleicht gerade frei.
      _schreiben(code, name);
    }
  }

  /// Nach einem Verbindungsabbruch. Im Zweifel bleibt jemand blockiert.
  void zuruecksetzen() {
    _wirdFrei.clear();
    _gemeldet.clear();
  }

  // Was der Server sagt, sagt er auch meinem anderen Gerät.
  void _schreiben(String code, Uint8List? name) =>
      _tresor.schreiben(_name(code), name, melden: false);

  /// Vergleicht mit der Liste vom Server. Gibt die zurück, die er noch nicht
  /// kennt.
  Future<List<String>> abgleichen(
    Set<String> amServer,
    Map<String, String> namen,
  ) =>
      _tresor.transaktion(() async {
        for (final code in _wirdFrei.difference(amServer).toList()) {
          _wirdFrei.remove(code);
          _schreiben(code, null);
        }
        for (final code in amServer.difference(_wirdFrei)) {
          if (!hat(code)) _schreiben(code, utf8.encode(namen[code] ?? code));
        }
        return [
          for (final b in alle)
            if (!amServer.contains(b.code) && _gemeldet.add(b.code)) b.code,
        ];
      });
}
