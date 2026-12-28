import 'dart:convert';
import 'dart:typed_data';

import 'gruppe.dart';
import 'krypto/tresor.dart';

/// Alle Gruppen im Tresor.
class Gruppen {
  Gruppen(this._tresor, this._ich);
  final Tresor _tresor;
  final String _ich; // mein Code

  static const _hoechstens = 50;

  Gruppe? operator [](String id) {
    final bytes = _tresor.lesen('gruppe/$id');
    if (bytes == null) return null;
    return Gruppe.ausJson(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
  }

  /// Auch die, zu denen ich nur eingeladen bin.
  List<Gruppe> get alle => [
        for (final name in _tresor.namen('gruppe/')) this[name.split('/')[1]]!,
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Eine Gruppe, in der wir beide sind, oder null.
  Gruppe? gemeinsame(String code) =>
      alle.where((g) => g.beigetreten && g.hat(code)).firstOrNull;

  /// Wohin gehört eine Sendung? Zum Kontakt selbst oder in eine Gruppe.
  /// null = Der Absender darf dort gar nicht schreiben.
  String? ort(String von, Object? gruppe, {required bool istKontakt}) {
    if (gruppe == null) return istKontakt ? von : null;
    final g = this[gruppe as String];
    return g != null && g.beigetreten && g.hat(von) ? g.id : null;
  }

  // Die folgenden zwei nur in einer Transaktion des Tresors.

  void schreiben(Gruppe g) =>
      _tresor.schreiben('gruppe/${g.id}', utf8.encode(jsonEncode(g.zuJson())));

  /// Eine Mitgliederliste ist angekommen: entweder eine Einladung oder eine
  /// neue Fassung. Die darf nur vom Chef der Gruppe kommen.
  bool empfangen(String von, Map<String, dynamic> inhalt, {required bool istKontakt}) {
    final neu = Gruppe.ausNachricht(von, inhalt);
    final alt = this[neu.id];
    final erlaubt = alt == null
        ? istKontakt && alle.length < _hoechstens
        : alt.chef == von && neu.nr > alt.nr;
    if (!erlaubt || !neu.hat(_ich)) return false;
    schreiben(neu.mit(beigetreten: alt?.beigetreten).mitStaenden({
      for (final m in neu.mitglieder)
        m.code: alt?.mitglied(m.code)?.dabei ?? Dabei.eingeladen,
    }));
    return true;
  }

  /// Ändert eine Gruppe in einem Zug. null, wenn es sie nicht mehr gibt.
  Future<Gruppe?> aendern(String id, Gruppe Function(Gruppe alt) wie) =>
      _tresor.transaktion(() async {
        final alt = this[id];
        if (alt == null) return null;
        final neu = wie(alt);
        if (!identical(neu, alt)) schreiben(neu);
        return neu;
      });

  // Als Chef aufgelöst, aber der Server hat es vielleicht nicht gehört. Mein
  // anderes Gerät kennt die Gruppe vielleicht auch noch.
  bool aufgeloest(String id) => _tresor.lesen('aufgeloest/$id') != null;

  Future<void> aufloesen(String id) => _tresor.transaktion(
      () async => _tresor.schreiben('aufgeloest/$id', Uint8List.fromList([1])));

  Future<void> aufgeloesteVergessen(Iterable<String> nochAmServer) async {
    final weg = [
      for (final name in _tresor.namen('aufgeloest/'))
        if (!nochAmServer.contains(name.split('/')[1])) name,
    ];
    if (weg.isEmpty) return;
    await _tresor.transaktion(() async {
      for (final name in weg) {
        _tresor.schreiben(name, null);
      }
    });
  }

  Future<void> anlegen(Gruppe g) => _tresor.transaktion(() async => schreiben(g));
}
