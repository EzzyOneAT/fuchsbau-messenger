import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import 'krypto/tresor.dart';
import 'nachricht.dart';

/// Die Datei ist unvollständig, verändert oder gehört nicht zum Schlüssel.
class DateiFehler implements Exception {
  const DateiFehler();
}

/// Verschlüsselte Bilder und Aufnahmen auf der Festplatte des Geräts.
///
/// Jede Datei hat einen eigenen Zufallsschlüssel (AES-256). Der Schlüssel
/// steht nur in der Nachricht, und die liegt im Tresor. Wird die Nachricht
/// gelöscht, ist die Datei selbst dann nur noch Zufallsmüll, wenn jemand sie
/// wiederherstellen könnte.
///
/// Dieselbe verschlüsselte Datei geht auch über den Server. Sie besteht aus
/// gleich langen Stücken, und jedes ist einzeln gegen Fälschung geschützt.
class Dateien {
  Dateien(this.ordner);

  final Directory ordner;

  static const inhaltProStueck = 40 * 1024;
  static const stueck = inhaltProStueck + 16; // plus Echtheits-Siegel
  static const maxStuecke = 1300; // etwa 50 MB, genau wie am Server

  static final _zusatz = utf8.encode('Fuchsbau-Datei-1');

  File datei(String code, String id) =>
      File('${ordner.path}${Platform.pathSeparator}${code}_$id');

  // Der Schlüssel gilt nur für diese eine Datei. Darum darf die Nonce einfach
  // die Stücknummer sein. Die letzte Stelle sagt „das ist das letzte Stück“.
  // So fällt auf, wenn Stücke vertauscht oder am Ende abgeschnitten werden.
  static Uint8List _nonce(int nr, int stuecke) => Uint8List(12)
    ..buffer.asByteData().setUint32(4, nr)
    ..[11] = nr == stuecke - 1 ? 1 : 0;

  /// Verschlüsselt [inhalt] und legt ihn ab. Gibt den neuen Schlüssel zurück.
  Future<({Uint8List schluessel, int stuecke})> ablegen(
    String code,
    String id,
    Uint8List inhalt,
  ) async {
    final stuecke = (inhalt.length / inhaltProStueck).ceil();
    if (stuecke < 1 || stuecke > maxStuecke) throw const DateiFehler();
    final schluessel = Tresor.zufall(32);
    final chiffre = Aes256GcmSiv(key: schluessel);
    await ordner.create(recursive: true);
    final ziel = await datei(code, id).open(mode: FileMode.write);
    try {
      for (var nr = 0; nr < stuecke; nr++) {
        final ab = nr * inhaltProStueck;
        // Das letzte Stück wird mit Nullen aufgefüllt.
        final klar = Uint8List(inhaltProStueck);
        final laenge = (inhalt.length - ab).clamp(0, inhaltProStueck);
        klar.setRange(0, laenge, inhalt, ab);
        await ziel.writeFrom(chiffre.encrypt(
          nonce: _nonce(nr, stuecke),
          plaintext: klar,
          associatedData: _zusatz,
        ));
      }
      await ziel.flush();
    } finally {
      await ziel.close();
    }
    return (schluessel: schluessel, stuecke: stuecke);
  }

  static Uint8List _oeffnen(Aes256GcmSiv chiffre, Anhang anhang, int nr, Uint8List s) {
    try {
      return chiffre.decrypt(
        nonce: _nonce(nr, anhang.stuecke),
        ciphertext: s,
        associatedData: _zusatz,
      );
    } on LibSignalException {
      throw const DateiFehler();
    }
  }

  /// Entschlüsselt eine ganze Datei. Der Klartext bleibt im Arbeitsspeicher.
  Future<Uint8List> lesen(String code, String id, Anhang anhang) async {
    final chiffre = Aes256GcmSiv(key: anhang.schluessel);
    final ergebnis = Uint8List(anhang.groesse);
    final RandomAccessFile quelle;
    try {
      quelle = await datei(code, id).open();
    } on FileSystemException {
      throw const DateiFehler(); // inzwischen gelöscht
    }
    try {
      for (var nr = 0; nr < anhang.stuecke; nr++) {
        final klar =
            _oeffnen(chiffre, anhang, nr, await quelle.read(stueck));
        final ab = nr * inhaltProStueck;
        final laenge = (anhang.groesse - ab).clamp(0, inhaltProStueck);
        ergebnis.setRange(ab, ab + laenge, klar);
      }
    } finally {
      await quelle.close();
    }
    return ergebnis;
  }

  // ---------------------------------------------------------------
  // Einzelne Stücke für die Übertragung. Absichtlich ohne „await“: So kann
  // die Datei nicht mittendrin gelöscht und dann wieder angelegt werden.
  // ---------------------------------------------------------------

  /// null, wenn es die Datei nicht mehr gibt.
  Uint8List? stueckLesen(String code, String id, int nr) {
    final f = datei(code, id);
    if (!f.existsSync()) return null;
    final quelle = f.openSync();
    try {
      quelle.setPositionSync(nr * stueck);
      final daten = quelle.readSync(stueck);
      return daten.length == stueck ? daten : null;
    } finally {
      quelle.closeSync();
    }
  }

  /// Wie viele ganze Stücke schon heruntergeladen sind.
  int vorhanden(String code, String id) {
    final f = datei(code, id);
    return f.existsSync() ? f.lengthSync() ~/ stueck : 0;
  }

  /// Prüft ein heruntergeladenes Stück und hängt es an.
  void stueckAnhaengen(String code, String id, Anhang anhang, int nr, Uint8List daten) {
    if (daten.length != stueck) throw const DateiFehler();
    _oeffnen(Aes256GcmSiv(key: anhang.schluessel), anhang, nr, daten);
    ordner.createSync(recursive: true);
    final ziel = datei(code, id).openSync(mode: FileMode.append);
    try {
      // Nach einem Absturz kann am Ende ein halbes Stück stehen.
      ziel
        ..truncateSync(nr * stueck)
        ..setPositionSync(nr * stueck)
        ..writeFromSync(daten);
      if (nr == anhang.stuecke - 1) ziel.flushSync();
    } finally {
      ziel.closeSync();
    }
  }

  // ---------------------------------------------------------------
  // Löschen
  // ---------------------------------------------------------------

  void loeschen(String code, String id) {
    try {
      final f = datei(code, id);
      if (f.existsSync()) f.deleteSync();
    } on FileSystemException {
      // Wird gerade noch gelesen (Windows). Der Schlüssel ist schon weg,
      // und beim nächsten Start räumt [aufraeumen] die Datei weg.
    }
  }

  /// Löscht alles, was zu keiner Nachricht mehr gehört.
  void aufraeumen(Set<String> bekannt) {
    if (!ordner.existsSync()) return;
    for (final f in ordner.listSync().whereType<File>()) {
      if (bekannt.contains(f.uri.pathSegments.last)) continue;
      try {
        f.deleteSync();
      } on FileSystemException {
        // Beim nächsten Mal.
      }
    }
  }
}
