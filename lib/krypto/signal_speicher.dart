import 'dart:convert';
import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import 'tresor.dart';

// Die fünf „Speicher“, die libsignal verlangt. Alle benutzen den Tresor.
// Vorbild ist das Beispiel example_cli/lib/stores aus dem Paket.

class SitzungsSpeicher implements SessionStore {
  SitzungsSpeicher(this._tresor);
  final Tresor _tresor;

  static String name(ProtocolAddress a) => 'sitzung/${a.name()}/${a.deviceId()}';

  @override
  Future<SessionRecord?> loadSession(ProtocolAddress address) async {
    final bytes = _tresor.lesen(name(address));
    return bytes == null ? null : SessionRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storeSession(ProtocolAddress address, SessionRecord record) async =>
      _tresor.schreiben(name(address), record.serialize());

  @override
  Future<bool> containsSession(ProtocolAddress address) async =>
      _tresor.lesen(name(address)) != null;

  @override
  Future<void> deleteSession(ProtocolAddress address) async =>
      _tresor.schreiben(name(address), null);

  @override
  Future<void> deleteAllSessions(String name) async {
    for (final eintrag in _tresor.namen('sitzung/$name/')) {
      _tresor.schreiben(eintrag, null);
    }
  }

  @override
  Future<List<int>> getSubDeviceSessions(String name) async => [
        for (final eintrag in _tresor.namen('sitzung/$name/'))
          int.parse(eintrag.split('/').last),
      ];
}

/// Merkt sich, welcher Schlüssel zu welchem Kontakt gehört.
///
/// Strenger als üblich: Unbekannte Schlüssel werden NIE automatisch
/// übernommen. Nur Krypto.kontaktMerken() trägt sie ein, nachdem der
/// FUX-Code nachgerechnet wurde.
class IdentitaetsSpeicher implements IdentityKeyStore {
  IdentitaetsSpeicher(this._tresor, this._ich, this._regId, this._code);
  final Tresor _tresor;
  final IdentityKeyPair _ich;
  final int _regId;
  final String _code;

  static String name(String code) => 'kontakt/$code';

  @override
  Future<IdentityKeyPair> getIdentityKeyPair() async => _ich;

  @override
  Future<int> getLocalRegistrationId() async => _regId;

  @override
  Future<PublicKey?> getIdentity(ProtocolAddress address) async {
    // Mein anderes Gerät hat dieselbe Identität wie dieses.
    final bytes = address.name() == _code
        ? _ich.publicKey
        : _tresor.lesen(name(address.name()));
    return bytes == null ? null : PublicKey.deserialize(bytes: bytes);
  }

  @override
  Future<bool> saveIdentity(ProtocolAddress address, PublicKey identityKey) async {
    // Absichtlich leer. Krypto prüft vorher, dass der Schlüssel bekannt ist.
    return false;
  }

  @override
  Future<bool> isTrustedIdentity(
    ProtocolAddress address,
    PublicKey identityKey,
    Direction direction,
  ) async {
    final bekannt = await getIdentity(address);
    return bekannt != null && bekannt.equals(other: identityKey);
  }
}

class EinmalSpeicher implements PreKeyStore {
  EinmalSpeicher(this._tresor);
  final Tresor _tresor;

  @override
  Future<PreKeyRecord?> loadPreKey(int preKeyId) async {
    final bytes = _tresor.lesen('einmal/$preKeyId');
    return bytes == null ? null : PreKeyRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storePreKey(int preKeyId, PreKeyRecord record) async =>
      _tresor.schreiben('einmal/$preKeyId', record.serialize());

  @override
  Future<bool> containsPreKey(int preKeyId) async =>
      _tresor.lesen('einmal/$preKeyId') != null;

  @override
  Future<void> removePreKey(int preKeyId) async =>
      _tresor.schreiben('einmal/$preKeyId', null);

  @override
  Future<List<int>> getAllPreKeyIds() async => nummern(_tresor, 'einmal/');
}

class SigniertSpeicher implements SignedPreKeyStore {
  SigniertSpeicher(this._tresor);
  final Tresor _tresor;

  @override
  Future<SignedPreKeyRecord?> loadSignedPreKey(int signedPreKeyId) async {
    final bytes = _tresor.lesen('signiert/$signedPreKeyId');
    return bytes == null ? null : SignedPreKeyRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storeSignedPreKey(int signedPreKeyId, SignedPreKeyRecord record) async =>
      _tresor.schreiben('signiert/$signedPreKeyId', record.serialize());

  @override
  Future<bool> containsSignedPreKey(int signedPreKeyId) async =>
      _tresor.lesen('signiert/$signedPreKeyId') != null;

  @override
  Future<void> removeSignedPreKey(int signedPreKeyId) async =>
      _tresor.schreiben('signiert/$signedPreKeyId', null);

  @override
  Future<List<int>> getAllSignedPreKeyIds() async => nummern(_tresor, 'signiert/');
}

/// Kyber-Schlüssel schützen auch vor zukünftigen Quantencomputern.
/// Es gibt sie als Einmal-Schlüssel und als Dauer-Schlüssel (falls der
/// Server gerade keine Einmal-Schlüssel mehr hat).
class KyberSpeicher implements KyberPreKeyStore {
  KyberSpeicher(this._tresor);
  final Tresor _tresor;

  bool _istDauer(int id) => _tresor.lesen('kyber_dauer/$id') != null;

  @override
  Future<KyberPreKeyRecord?> loadKyberPreKey(int kyberPreKeyId) async {
    final bytes = _tresor.lesen('kyber_dauer/$kyberPreKeyId') ??
        _tresor.lesen('kyber_einmal/$kyberPreKeyId');
    return bytes == null ? null : KyberPreKeyRecord.deserialize(bytes: bytes);
  }

  @override
  Future<void> storeKyberPreKey(int kyberPreKeyId, KyberPreKeyRecord record) async =>
      _tresor.schreiben('kyber_einmal/$kyberPreKeyId', record.serialize());

  void dauerSpeichern(int id, KyberPreKeyRecord record) =>
      _tresor.schreiben('kyber_dauer/$id', record.serialize());

  @override
  Future<bool> containsKyberPreKey(int kyberPreKeyId) async =>
      await loadKyberPreKey(kyberPreKeyId) != null;

  /// false bedeutet: Diese Nachricht wurde schon einmal verarbeitet.
  @override
  Future<bool> markKyberPreKeyUsed(
    int kyberPreKeyId,
    int signedPreKeyId,
    PublicKey baseKey,
  ) async {
    if (!_istDauer(kyberPreKeyId)) {
      _tresor.schreiben('kyber_einmal/$kyberPreKeyId', null);
      return true;
    }
    final spur = 'benutzt/$kyberPreKeyId/$signedPreKeyId/'
        '${base64Url.encode(baseKey.serialize())}';
    if (_tresor.lesen(spur) != null) return false;
    _tresor.schreiben(spur, Uint8List.fromList([1]));
    return true;
  }

  @override
  Future<void> removeKyberPreKey(int kyberPreKeyId) async {
    _tresor.schreiben('kyber_einmal/$kyberPreKeyId', null);
    _tresor.schreiben('kyber_dauer/$kyberPreKeyId', null);
    for (final spur in _tresor.namen('benutzt/$kyberPreKeyId/')) {
      _tresor.schreiben(spur, null);
    }
  }

  @override
  Future<List<int>> getAllKyberPreKeyIds() async => [
        ...nummern(_tresor, 'kyber_einmal/'),
        ...nummern(_tresor, 'kyber_dauer/'),
      ];
}

/// Alle Nummern unter einem Namen, aufsteigend sortiert.
List<int> nummern(Tresor tresor, String anfang) => [
      for (final name in tresor.namen(anfang))
        int.parse(name.substring(anfang.length)),
    ]..sort();
