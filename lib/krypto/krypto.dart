import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import '../code.dart';
import '../sprache.dart';
import 'code_bindung.dart';
import 'signal_speicher.dart';
import 'tresor.dart';

/// Ein Fehler, dessen Text wir direkt anzeigen können.
class KryptoFehler implements Exception {
  final String _text;
  const KryptoFehler(this._text);
  String get text => tr(_text);
  @override
  String toString() => 'KryptoFehler: $text';
}

/// Diese Sendung wurde schon einmal entschlüsselt (kein echter Fehler).
class SchonVerarbeitet implements Exception {
  const SchonVerarbeitet();
}

/// Die Ende-zu-Ende-Verschlüsselung.
///
/// Die eigentliche Mathematik macht libsignal, die Original-Bibliothek von
/// Signal. Diese Klasse sorgt nur dafür, dass wir sie richtig benutzen:
/// PQXDH für den Sitzungsaufbau, danach der Double Ratchet mit einem neuen
/// Schlüssel für jede einzelne Nachricht.
///
/// Wie bei Signal haben die zwei Geräte eines Kontos dieselbe Identität, aber
/// jedes seine eigenen Sitzungen. Ein Kontakt verschlüsselt darum für jedes
/// Gerät einzeln. Wo hier „geraet“ steht, ist ein Code gemeint, beim zweiten
/// Gerät mit „/2“ dahinter.
class Krypto {
  Krypto._(this._tresor, this._ich, this.regId, this.code, this.geraet)
      : _sitzungen = SitzungsSpeicher(_tresor),
        _identitaeten = IdentitaetsSpeicher(_tresor, _ich, regId, code),
        _einmal = EinmalSpeicher(_tresor),
        _signiert = SigniertSpeicher(_tresor),
        _kyber = KyberSpeicher(_tresor);

  final Tresor _tresor;
  final IdentityKeyPair _ich;
  final int regId;
  final String code;

  /// Dieses Gerät. Beim ersten dasselbe wie [code].
  final String geraet;
  bool get istZweites => geraet != code;

  /// Mein anderes Gerät. Ob es eines gibt, weiß Krypto nicht.
  String get anderesGeraet => istZweites ? code : zweitesVon(code);

  final SitzungsSpeicher _sitzungen;
  final IdentitaetsSpeicher _identitaeten;
  final EinmalSpeicher _einmal;
  final SigniertSpeicher _signiert;
  final KyberSpeicher _kyber;

  static const _ungueltig = 'Eine Nachricht war ungültig und wurde verworfen.';
  static const _maxInhalt = 8000; // passt sicher durch die Grenze am Server
  static const _vorrat = 10;
  static const _wechselNach = Duration(days: 7);
  static const _aufhebenFuer = Duration(days: 30);

  /// Der öffentliche Schlüssel. Den darf jeder sehen.
  Uint8List get identitaet => _ich.publicKey;

  Tresor get tresor => _tresor;

  // ---------------------------------------------------------------
  // Anlegen und laden
  // ---------------------------------------------------------------

  static Future<Krypto> neu(Tresor tresor) async {
    final ich = IdentityKeyPair.generate();
    final regId = _neueRegId();
    final code = await codeAusSchluessel(ich.publicKey);
    await tresor.transaktion(() async {
      tresor.schreiben('ich/schluessel', ich.serialize());
      tresor.schreiben('ich/reg_id', utf8.encode('$regId'));
      tresor.schreiben('ich/code', utf8.encode(code));
    });
    return Krypto._(tresor, ich, regId, code, code);
  }

  static int _neueRegId() {
    final zufall = Tresor.zufall(2);
    return ((zufall[0] << 8 | zufall[1]) % 16380) + 1;
  }

  /// Der Anfang für den Tresor eines zweiten Geräts.
  ({int regId, Map<String, Uint8List> eintraege}) fuerZweites() {
    final regId = _neueRegId();
    return (
      regId: regId,
      eintraege: {
        'ich/schluessel': _ich.serialize(),
        'ich/reg_id': utf8.encode('$regId'),
        'ich/code': utf8.encode(code),
        'ich/zweites': Uint8List.fromList([1]),
      },
    );
  }

  /// null, wenn im Tresor noch kein Konto liegt.
  static Krypto? laden(Tresor tresor) {
    final ich = tresor.lesen('ich/schluessel');
    final regId = tresor.lesen('ich/reg_id');
    final code = tresor.lesen('ich/code');
    if (ich == null || regId == null || code == null) return null;
    final konto = utf8.decode(code);
    return Krypto._(
      tresor,
      IdentityKeyPair.deserialize(bytes: ich),
      int.parse(utf8.decode(regId)),
      konto,
      tresor.lesen('ich/zweites') == null ? konto : zweitesVon(konto),
    );
  }

  // ---------------------------------------------------------------
  // Öffentliche Schlüssel für den Server
  // ---------------------------------------------------------------

  /// Erzeugt neue Schlüssel, wenn der Vorrat am Server klein wird oder der
  /// Dauer-Schlüssel älter als eine Woche ist. null = nichts zu tun.
  Future<Map<String, dynamic>?> schluesselNachfuellen({
    required int einmal,
    required int dauer,
    DateTime? jetzt,
  }) {
    final zeit = (jetzt ?? DateTime.now()).toUtc();
    return _tresor.transaktion(() async {
      final paket = <String, dynamic>{};

      final signierte = nummern(_tresor, 'signiert/');
      var zuAlt = true;
      if (signierte.isNotEmpty) {
        final neuester = (await _signiert.loadSignedPreKey(signierte.last))!;
        zuAlt = zeit.difference(_zeit(neuester.timestamp())) > _wechselNach;
      }
      if (dauer == 0 || zuAlt) {
        final privat = PrivateKey.generate();
        final oeffentlich = privat.getPublicKey();
        final id = _naechsteNummer();
        final unterschrift = _ich.sign(message: oeffentlich.serialize());
        await _signiert.storeSignedPreKey(
          id,
          SignedPreKeyRecord(
            id: id,
            timestamp: BigInt.from(zeit.millisecondsSinceEpoch),
            publicKey: oeffentlich,
            privateKey: privat,
            signature: unterschrift,
          ),
        );
        paket['signiert'] = [
          _eintrag(id, oeffentlich.serialize(), unterschrift),
        ];
        paket['kyber_dauer'] = [_kyberErzeugen(zeit, dauerhaft: true)];
        await _alteLoeschen(zeit);
      }

      if (einmal < _vorrat ~/ 2) {
        final neue = <Map<String, dynamic>>[];
        final neueKyber = <Map<String, dynamic>>[];
        for (var i = 0; i < _vorrat; i++) {
          final privat = PrivateKey.generate();
          final oeffentlich = privat.getPublicKey();
          final id = _naechsteNummer();
          await _einmal.storePreKey(
            id,
            PreKeyRecord(id: id, publicKey: oeffentlich, privateKey: privat),
          );
          neue.add(_eintrag(id, oeffentlich.serialize()));
          neueKyber.add(_kyberErzeugen(zeit, dauerhaft: false));
        }
        paket['einmal'] = neue;
        paket['kyber_einmal'] = neueKyber;
        // Nie benutzte, uralte Einmal-Schlüssel wegräumen.
        for (final sorte in ['einmal/', 'kyber_einmal/']) {
          final alle = nummern(_tresor, sorte);
          for (final id in alle.take(alle.length > 60 ? alle.length - 60 : 0)) {
            _tresor.schreiben('$sorte$id', null);
          }
        }
      }
      return paket.isEmpty ? null : {'typ': 'schluessel', ...paket};
    });
  }

  Map<String, dynamic> _kyberErzeugen(DateTime zeit, {required bool dauerhaft}) {
    final paar = KyberKeyPair.generate();
    final oeffentlich = paar.getPublicKey().serialize();
    final id = _naechsteNummer();
    final unterschrift = _ich.sign(message: oeffentlich);
    final eintrag = KyberPreKeyRecord.create(
      id: id,
      timestamp: BigInt.from(zeit.millisecondsSinceEpoch),
      keyPair: paar,
      signature: unterschrift,
    );
    if (dauerhaft) {
      _kyber.dauerSpeichern(id, eintrag);
    } else {
      _tresor.schreiben('kyber_einmal/$id', eintrag.serialize());
    }
    return _eintrag(id, oeffentlich, unterschrift);
  }

  Future<void> _alteLoeschen(DateTime zeit) async {
    for (final id in nummern(_tresor, 'signiert/')) {
      final alt = (await _signiert.loadSignedPreKey(id))!;
      if (zeit.difference(_zeit(alt.timestamp())) > _aufhebenFuer) {
        await _signiert.removeSignedPreKey(id);
      }
    }
    for (final id in nummern(_tresor, 'kyber_dauer/')) {
      final alt = (await _kyber.loadKyberPreKey(id))!;
      if (zeit.difference(_zeit(alt.timestamp())) > _aufhebenFuer) {
        await _kyber.removeKyberPreKey(id);
      }
    }
  }

  static DateTime _zeit(BigInt ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true);

  int _naechsteNummer() {
    final alt = _tresor.lesen('ich/nummer');
    final neu = (alt == null ? 0 : int.parse(utf8.decode(alt))) + 1;
    _tresor.schreiben('ich/nummer', utf8.encode('$neu'));
    return neu;
  }

  static Map<String, dynamic> _eintrag(int id, Uint8List oeffentlich,
          [Uint8List? unterschrift]) =>
      {
        'id': id,
        'schluessel': base64Encode(oeffentlich),
        if (unterschrift != null) 'unterschrift': base64Encode(unterschrift),
      };

  // ---------------------------------------------------------------
  // Kontakte und Sitzungen
  // ---------------------------------------------------------------

  Uint8List? identitaetVon(String code) => code == this.code
      ? identitaet
      : _tresor.lesen(IdentitaetsSpeicher.name(code));

  /// Prüft, ob der Schlüssel vom Server wirklich zum Code gehört, und merkt
  /// ihn sich für immer. false = Betrugsversuch oder Fehler am Server.
  Future<bool> kontaktMerken(String code, Uint8List schluessel) async {
    final bekannt = identitaetVon(code);
    if (bekannt != null) return _gleich(bekannt, schluessel);
    try {
      PublicKey.deserialize(bytes: schluessel);
    } on LibSignalException {
      return false;
    }
    if (await codeAusSchluessel(schluessel) != code) return false;
    await _tresor.transaktion(() async {
      _tresor.schreiben(
        IdentitaetsSpeicher.name(code),
        Uint8List.fromList(schluessel),
      );
    });
    return true;
  }

  Future<void> kontaktVergessen(String code) => _tresor.transaktion(() async {
        await _sitzungen.deleteAllSessions(code);
        _tresor.schreiben(IdentitaetsSpeicher.name(code), null);
        _tresor.schreiben('verglichen/$code', null);
      });

  List<String> get gemerkteKontakte => [
        for (final name in _tresor.namen('kontakt/'))
          name.substring('kontakt/'.length),
      ];

  static ProtocolAddress _adresse(String geraet) {
    final code = kontoVon(geraet);
    return ProtocolAddress(name: code, deviceId: geraet == code ? 1 : 2);
  }

  /// Gibt es überhaupt eine Sitzung, auch eine alte?
  bool sitzungDa(String geraet) =>
      _tresor.lesen(SitzungsSpeicher.name(_adresse(geraet))) != null;

  /// Nur in einer Transaktion.
  void sitzungVergessen(String geraet) =>
      _tresor.schreiben(SitzungsSpeicher.name(_adresse(geraet)), null);

  Future<bool> hatSitzung(String geraet) async {
    final sitzung = await _sitzungen.loadSession(_adresse(geraet));
    return sitzung != null &&
        sitzung.hasUsableSenderChain(
          nowMillis: BigInt.from(DateTime.now().millisecondsSinceEpoch),
        );
  }

  /// Beginnt eine Sitzung mit den Schlüsseln, die der Server geschickt hat.
  /// libsignal prüft dabei die Unterschriften. Der Server kann also keine
  /// eigenen Schlüssel hineinschmuggeln.
  Future<void> sitzungAufbauen(String geraet, Map<String, dynamic> buendel) async {
    final bekannt = identitaetVon(kontoVon(geraet));
    final adresse = _adresse(geraet);
    if (bekannt == null) {
      throw const KryptoFehler('Der Schlüssel dieses Kontakts ist nicht geprüft.');
    }
    try {
      final identitaet = base64Decode(buendel['identitaet'] as String);
      if (!_gleich(bekannt, identitaet)) {
        throw const KryptoFehler('Falscher Schlüssel vom Server! Nicht gesendet.');
      }
      final signiert = buendel['signiert'] as Map<String, dynamic>;
      final einmal = buendel['einmal'] as Map<String, dynamic>?;
      final kyber = (buendel['kyber_einmal'] ?? buendel['kyber_dauer'])
          as Map<String, dynamic>;
      final paket = PreKeyBundle(
        registrationId: buendel['reg_id'] as int,
        deviceId: adresse.deviceId(),
        preKeyId: einmal?['id'] as int?,
        preKeyPublic:
            einmal == null ? null : base64Decode(einmal['schluessel'] as String),
        signedPreKeyId: signiert['id'] as int,
        signedPreKeyPublic: base64Decode(signiert['schluessel'] as String),
        signedPreKeySignature: base64Decode(signiert['unterschrift'] as String),
        identityKey: identitaet,
        kyberPreKeyId: kyber['id'] as int,
        kyberPreKeyPublic: base64Decode(kyber['schluessel'] as String),
        kyberPreKeySignature: base64Decode(kyber['unterschrift'] as String),
      );
      await _tresor.transaktion(
        () => SessionBuilder(
          localAddress: _adresse(this.geraet),
          sessionStore: _sitzungen,
          identityKeyStore: _identitaeten,
        ).processPreKeyBundle(adresse, paket),
      );
    } on KryptoFehler {
      rethrow;
    } catch (_) {
      // LibSignalException oder kaputte Daten: in jedem Fall nicht senden.
      throw const KryptoFehler('Die Schlüssel vom Server sind ungültig.');
    }
  }

  SessionCipher get _chiffre => SessionCipher(
        localAddress: _adresse(geraet),
        sessionStore: _sitzungen,
        identityKeyStore: _identitaeten,
        preKeyStore: _einmal,
        signedPreKeyStore: _signiert,
        kyberPreKeyStore: _kyber,
      );

  // ---------------------------------------------------------------
  // Ver- und entschlüsseln
  // ---------------------------------------------------------------

  /// Verschlüsselt [inhalt] für jedes Gerät einzeln, immer mit der eigenen
  /// Sitzung. Mein anderes Gerät bekommt [fuerMich]. [speichern] bekommt jeden
  /// Geheimtext und läuft in derselben Transaktion: Entweder ist danach alles
  /// gespeichert oder nichts.
  Future<void> verschluesseln(
    List<String> empfaenger,
    Map<String, dynamic> inhalt, {
    Map<String, dynamic>? fuerMich,
    required void Function(String an, int art, Uint8List geheim) speichern,
  }) async {
    if (empfaenger.any((an) => identitaetVon(kontoVon(an)) == null)) {
      throw const KryptoFehler('Der Schlüssel dieses Kontakts ist nicht geprüft.');
    }
    final bytes = utf8.encode(jsonEncode(inhalt));
    // Meine Kopie ist etwas länger, weil dabeisteht, an wen es ging.
    final kopie =
        fuerMich == null ? bytes : utf8.encode(jsonEncode(fuerMich));
    if (empfaenger.any((an) => kontoVon(an) == code
        ? kopie.length > _maxInhalt + 1000
        : bytes.length > _maxInhalt)) {
      throw const KryptoFehler('Die Nachricht ist zu lang.');
    }
    try {
      await _tresor.transaktion(() async {
        for (final an in empfaenger) {
          final ergebnis = await _chiffre.encrypt(
            _adresse(an),
            polstern(kontoVon(an) == code ? kopie : bytes),
          );
          // 3 = erste Nachricht einer Sitzung, 2 = alle weiteren
          speichern(an, ergebnis.isPreKeyMessage ? 3 : 2, ergebnis.ciphertext);
        }
      });
    } on LibSignalException {
      throw const KryptoFehler('Verschlüsseln fehlgeschlagen. Nicht gesendet.');
    }
  }

  /// Entschlüsselt eine Sendung und gibt den Inhalt an [verarbeiten], das in
  /// derselben Transaktion speichern darf. Alles, was gefälscht oder
  /// verändert ist, endet mit einem [KryptoFehler]. Fehler beim Speichern
  /// kommen dagegen unverändert heraus, damit nichts verloren geht.
  Future<T> entschluesseln<T>(
    String von,
    int art,
    Uint8List bytes,
    T Function(Map<String, dynamic> inhalt) verarbeiten,
  ) async {
    if (identitaetVon(kontoVon(von)) == null) {
      throw const KryptoFehler('Nachricht von einem ungeprüften Schlüssel.');
    }
    try {
      return await _tresor.transaktion(() async {
        final gepolstert = art == 3
            ? await _chiffre.decryptPreKeyMessage(_adresse(von), bytes)
            : await _chiffre.decryptSignalMessage(_adresse(von), bytes);
        final inhalt = jsonDecode(utf8.decode(entpolstern(gepolstert)));
        return verarbeiten(inhalt as Map<String, dynamic>);
      });
    } on LibSignalException catch (fehler) {
      if (fehler.code == LibSignalErrorCode.duplicatedMessage) {
        throw const SchonVerarbeitet();
      }
      throw const KryptoFehler(_ungueltig);
    } on FileSystemException {
      rethrow;
    } on TresorGeschlossen {
      rethrow;
    } catch (_) {
      throw const KryptoFehler(_ungueltig);
    }
  }

  /// Füllt auf ein Vielfaches von 256 Bytes auf. Sonst könnte der Server an
  /// der Länge erkennen, ob du „ja“ oder „nein“ geschrieben hast.
  static Uint8List polstern(List<int> inhalt) {
    final laenge = ((inhalt.length + 1) / 256).ceil() * 256;
    return Uint8List(laenge)
      ..setAll(0, inhalt)
      ..[inhalt.length] = 0x80;
  }

  static Uint8List entpolstern(Uint8List gepolstert) {
    final ende = gepolstert.lastIndexWhere((byte) => byte != 0);
    if (ende < 0 || gepolstert[ende] != 0x80) {
      throw const FormatException('Falsche Füllung');
    }
    return Uint8List.sublistView(gepolstert, 0, ende);
  }

  // ---------------------------------------------------------------
  // Sicherheitsnummer
  // ---------------------------------------------------------------

  /// 60 Ziffern, die auf beiden Geräten gleich sein müssen. Gleiches
  /// Verfahren wie bei Signal.
  String? sicherheitsnummer(String anderer) {
    final schluessel = identitaetVon(anderer);
    if (schluessel == null) return null;
    return Fingerprint(
      iterations: 5200,
      version: 2,
      localIdentifier: utf8.encode(code),
      localPublicKey: identitaet,
      remoteIdentifier: utf8.encode(anderer),
      remotePublicKey: schluessel,
    ).displayString();
  }

  bool verglichen(String code) => _tresor.lesen('verglichen/$code') != null;

  Future<void> verglichenSetzen(String code, bool wert) =>
      _tresor.transaktion(() async => _tresor.schreiben(
            'verglichen/$code',
            wert ? Uint8List.fromList([1]) : null,
          ));

  static bool _gleich(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var unterschied = 0;
    for (var i = 0; i < a.length; i++) {
      unterschied |= a[i] ^ b[i];
    }
    return unterschied == 0;
  }
}
