import 'dart:convert';
import 'dart:typed_data';

import 'gruppe.dart';
import 'sprache.dart';
import 'verteiler.dart';

/// Ist jemand ansprechbar, solange er online ist?
enum Lage {
  da('online'),
  abwesend('abwesend'),
  nichtStoeren('nicht stören');

  const Lage(this._wort);
  final String _wort;
  String get wort => tr(_wort);
}

/// Was jemand über sich eingestellt hat.
class Status {
  const Status([this.lage = Lage.da, this.text = '']);
  final Lage lage;
  final String text;

  static const maxText = 60;

  /// So steht es neben dem Namen.
  String zeile({required bool online}) =>
      [online ? lage.wort : tr('offline'), if (text.isNotEmpty) text].join(' · ');
}

/// Verteilt meinen Status an die Kontakte und merkt sich ihren.
class Statusliste extends Verteiler {
  Statusliste(super.tresor, super.jetzt) : super(art: 'status', feld: 'status');

  Status lesen(String code) {
    final bytes = von(code);
    return bytes == null ? const Status() : _auspacken(bytes);
  }

  /// null = nichts eingestellt. Ohne Zeilenumbrüche und unsichtbare Zeichen.
  static Uint8List? packen(Status s) {
    final text = s.text.trim().isEmpty
        ? ''
        : Gruppe.saubererName(s.text, Status.maxText);
    if (s.lage == Lage.da && text.isEmpty) return null;
    return utf8.encode(jsonEncode([s.lage.index, text]));
  }

  static Status _auspacken(Uint8List bytes) {
    final [lage as int, text as String] = jsonDecode(utf8.decode(bytes)) as List;
    return Status(Lage.values[lage], text);
  }

  @override
  Uint8List pruefen(Uint8List roh) {
    final sauber = packen(_auspacken(roh));
    if (sauber == null || base64Encode(sauber) != base64Encode(roh)) {
      throw const FormatException('status');
    }
    return sauber;
  }
}
