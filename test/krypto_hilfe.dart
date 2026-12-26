import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fuchsbau_messenger/krypto/krypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/nachricht.dart';
import 'package:fuchsbau_messenger/postfach.dart';

/// Ein Gerät mit allem, was der Server über seine Schlüssel weiß.
class Geraet {
  Geraet(this.tresor, this.krypto, this.oeffentlich);
  final Tresor tresor;
  final Krypto krypto;
  final Map<String, dynamic> oeffentlich;

  String get code => krypto.code;

  static Future<Geraet> neu() async {
    final tresor = Tresor.imSpeicher();
    final krypto = await Krypto.neu(tresor);
    final paket = await krypto.schluesselNachfuellen(einmal: 0, dauer: 0);
    return Geraet(tresor, krypto, paket!);
  }

  /// Gibt ein Schlüsselbündel heraus, so wie es der Server macht.
  Map<String, dynamic> buendel({bool mitEinmal = true}) => {
        'ok': true,
        'code': code,
        'identitaet': base64Encode(krypto.identitaet),
        'reg_id': krypto.regId,
        'signiert': (oeffentlich['signiert'] as List).first,
        'kyber_dauer': (oeffentlich['kyber_dauer'] as List).first,
        if (mitEinmal) ...{
          'einmal': (oeffentlich['einmal'] as List).removeAt(0),
          'kyber_einmal': (oeffentlich['kyber_einmal'] as List).removeAt(0),
        },
      };
}

class Geheimtext {
  final int art;
  final Uint8List bytes;
  const Geheimtext(this.art, this.bytes);
}

/// Kurzform für die Tests: einfacher Text ohne Postfach.
extension TextHilfe on Krypto {
  Future<Geheimtext> textVerschluesseln(String an, String text) async {
    late Geheimtext g;
    await verschluesseln([an], {'text': text}, speichern: (_, art, bytes) {
      g = Geheimtext(art, bytes);
    });
    return g;
  }

  Future<String> textEntschluesseln(String von, int art, Uint8List bytes) =>
      entschluesseln(von, art, bytes, (inhalt) => inhalt['text'] as String);
}

/// Kurzform für die Tests: ein normaler Chat mit einem Kontakt.
extension PostfachHilfe on Postfach {
  Future<Umschlag> anKontakt(String code, String text) async =>
      (await schreiben(code, [code], text)).single;

  Future<(Eingang, Nachricht?, String)> vonKontakt(
    String code,
    int art,
    Uint8List bytes,
  ) =>
      empfangen(code, art, bytes, istKontakt: true);
}

/// Zwei Geräte, die sich kennen. A hat eine Sitzung mit B begonnen.
Future<(Geraet, Geraet)> paar({bool mitEinmal = true}) async {
  final a = await Geraet.neu();
  final b = await Geraet.neu();
  await a.krypto.kontaktMerken(b.code, b.krypto.identitaet);
  await b.krypto.kontaktMerken(a.code, a.krypto.identitaet);
  await a.krypto.sitzungAufbauen(b.code, b.buendel(mitEinmal: mitEinmal));
  return (a, b);
}

/// A schreibt an B, B entschlüsselt. Gibt den Geheimtext zurück.
Future<Geheimtext> schicken(Geraet a, Geraet b, String text) async {
  final g = await a.krypto.textVerschluesseln(b.code, text);
  final k = await b.krypto.textEntschluesseln(a.code, g.art, g.bytes);
  if (k != text) throw StateError('Falsch entschlüsselt');
  return g;
}

/// true, wenn [teil] irgendwo in [daten] vorkommt.
bool enthaelt(List<int> daten, List<int> teil) {
  for (var i = 0; i + teil.length <= daten.length; i++) {
    var j = 0;
    while (j < teil.length && daten[i + j] == teil[j]) {
      j++;
    }
    if (j == teil.length) return true;
  }
  return false;
}

Uint8List veraendert(Uint8List bytes, int stelle, [int bit = 0]) =>
    Uint8List.fromList(bytes)..[stelle] ^= 1 << bit;

/// Schreibt Ergebnisse nach build/angriffe_*.txt zum Nachlesen.
class Bericht {
  Bericht(String name) : _datei = File('build/angriffe_$name.txt') {
    _datei.parent.createSync(recursive: true);
    _datei.writeAsStringSync('Lauf vom ${DateTime.now()}\n');
  }
  final File _datei;
  void zeile(String text) {
    _datei.writeAsStringSync('$text\n', mode: FileMode.append);
    // ignore: avoid_print
    print(text);
  }
}
