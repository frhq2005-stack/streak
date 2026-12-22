import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:streak/features/sync/data/sync_models.dart';

/// Stores private key material. Production implementations must wrap the
/// bytes with an Android Keystore key; the in-memory one is for tests only.
abstract interface class SyncKeyVault {
  Future<List<int>?> read(String id);
  Future<void> write(String id, List<int> value);
  Future<void> delete(String id);
}

class MemorySyncKeyVault implements SyncKeyVault {
  final Map<String, List<int>> _values = {};

  @override
  Future<List<int>?> read(String id) async => _values[id];

  @override
  Future<void> write(String id, List<int> value) async {
    _values[id] = List<int>.of(value);
  }

  @override
  Future<void> delete(String id) async {
    _values.remove(id);
  }
}

/// Wraps a key with a non-exportable platform key (Android Keystore in
/// production). Tests use a pass-through implementation.
abstract interface class SyncKeyWrapper {
  Future<List<int>> wrap(List<int> plain);
  Future<List<int>> unwrap(List<int> wrapped);
}

class EncryptedSyncKeyVault implements SyncKeyVault {
  EncryptedSyncKeyVault(this._inner, this._wrapper);

  final SyncKeyVault _inner;
  final SyncKeyWrapper _wrapper;

  @override
  Future<List<int>?> read(String id) async {
    final wrapped = await _inner.read(id);
    return wrapped == null ? null : _wrapper.unwrap(wrapped);
  }

  @override
  Future<void> write(String id, List<int> value) async {
    await _inner.write(id, await _wrapper.wrap(value));
  }

  @override
  Future<void> delete(String id) => _inner.delete(id);
}

class SyncIdentityService {
  const SyncIdentityService(this._vault);

  static const _agreementKey = 'identity:x25519';

  final SyncKeyVault _vault;

  Future<SimpleKeyPair> agreementKeyPair() async {
    final saved = await _vault.read(_agreementKey);
    if (saved != null) return X25519().newKeyPairFromSeed(saved);
    final pair = await X25519().newKeyPair();
    await _vault.write(_agreementKey, await pair.extractPrivateKeyBytes());
    return pair;
  }
}

/// A pairing invite is public: it contains no private key and no shared
/// secret. It is safe to put in a QR code.
class SyncPairingInvite {
  const SyncPairingInvite({
    required this.pairingId,
    required this.deviceId,
    required this.deviceName,
    required this.publicKey,
  });

  final String pairingId;
  final String deviceId;
  final String deviceName;
  final List<int> publicKey;

  static const _scheme = 'streak-sync';

  String toCode() => Uri(
    scheme: _scheme,
    host: 'pair',
    queryParameters: {
      'v': '1',
      'pairing': pairingId,
      'device': deviceId,
      'name': deviceName,
      'pk': base64UrlEncode(publicKey),
    },
  ).toString();

  factory SyncPairingInvite.fromCode(String code) {
    final uri = Uri.parse(code);
    if (uri.scheme != _scheme || uri.host != 'pair') {
      throw const FormatException('Not a Streak pairing code');
    }
    final params = uri.queryParameters;
    if (params['v'] != '1') {
      throw const FormatException('Unsupported pairing version');
    }
    return SyncPairingInvite(
      pairingId: params['pairing'] ?? '',
      deviceId: params['device'] ?? '',
      deviceName: params['name'] ?? '',
      publicKey: base64Url.decode(params['pk'] ?? ''),
    );
  }

  @override
  String toString() =>
      'SyncPairingInvite($pairingId, $deviceId, $deviceName, public key only)';
}

/// Directional AEAD keys plus the short confirmation code. Never serialize
/// this object, log it or put it in an operation.
class SyncPairingSecrets {
  const SyncPairingSecrets({
    required this.pairingId,
    required this.ownDeviceId,
    required this.peerDeviceId,
    required this.sendKey,
    required this.receiveKey,
    required this.confirmationCode,
  });

  final String pairingId;
  final String ownDeviceId;
  final String peerDeviceId;
  final SecretKey sendKey;
  final SecretKey receiveKey;
  final String confirmationCode;

  @override
  String toString() =>
      'SyncPairingSecrets($pairingId, $ownDeviceId -> $peerDeviceId, '
      'code $confirmationCode, keys redacted)';
}

class SyncCrypto {
  const SyncCrypto._();

  static Future<SyncPairingSecrets> derivePairing({
    required SimpleKeyPair ownKeyPair,
    required SimplePublicKey peerPublicKey,
    required String pairingId,
    required String ownDeviceId,
    required String peerDeviceId,
  }) async {
    final shared = await X25519().sharedSecretKey(
      keyPair: ownKeyPair,
      remotePublicKey: peerPublicKey,
    );
    final sharedBytes = await shared.extractBytes();
    final master =
        await Hkdf(
          hmac: Hmac.sha256(),
          outputLength: 32,
        ).deriveKey(
          secretKey: SecretKey(sharedBytes),
          nonce: utf8.encode(pairingId),
          info: utf8.encode('streak-sync-v1'),
        );
    final masterBytes = await master.extractBytes();
    final lowToHigh = await _subkey(masterBytes, pairingId, 'msg:low->high');
    final highToLow = await _subkey(masterBytes, pairingId, 'msg:high->low');
    final confirm = await _subkey(masterBytes, pairingId, 'confirm');
    final ownFirst = ownDeviceId.compareTo(peerDeviceId) < 0;
    return SyncPairingSecrets(
      pairingId: pairingId,
      ownDeviceId: ownDeviceId,
      peerDeviceId: peerDeviceId,
      sendKey: ownFirst ? lowToHigh : highToLow,
      receiveKey: ownFirst ? highToLow : lowToHigh,
      confirmationCode: _code(await confirm.extractBytes()),
    );
  }

  static Future<SecretKey> _subkey(
    List<int> master,
    String pairingId,
    String label,
  ) => Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: SecretKey(master),
    nonce: utf8.encode(pairingId),
    info: utf8.encode(label),
  );

  static String _code(List<int> bytes) {
    var value = 0;
    for (var i = 0; i < 4; i++) {
      value = (value << 8) | bytes[i];
    }
    return (value % 1000000).toString().padLeft(6, '0');
  }

  static String newPairingId() {
    final random = Random.secure();
    return base64UrlEncode(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
  }
}

class SyncCryptoException implements Exception {
  const SyncCryptoException(this.message);

  final String message;

  @override
  String toString() => 'SyncCryptoException: $message';
}

/// Seals operations with AES-256-GCM. The header (pairing, sender, sequence
/// and operation id) is authenticated as AAD, so it cannot be swapped.
class SyncEnvelopeCodec {
  SyncEnvelopeCodec({
    required this.pairingId,
    required this.deviceId,
    required this.secrets,
    AesGcm? cipher,
  }) : _cipher = cipher ?? AesGcm.with256bits();

  final String pairingId;
  final String deviceId;
  final SyncPairingSecrets secrets;
  final AesGcm _cipher;

  Future<SyncEnvelope> seal(SyncOperation op) async {
    final nonce = _cipher.newNonce();
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(op.toMap())),
      secretKey: secrets.sendKey,
      nonce: nonce,
      aad: _aad(pairingId, deviceId, op.seq, op.id),
    );
    return SyncEnvelope(
      pairingId: pairingId,
      senderDeviceId: deviceId,
      messageId: op.id,
      seq: op.seq,
      createdAt: op.createdAt,
      nonce: nonce,
      ciphertext: box.cipherText,
      mac: box.mac.bytes,
    );
  }

  Future<SyncOperation> open(SyncEnvelope envelope) async {
    if (envelope.pairingId != pairingId) {
      throw const SyncCryptoException('Wrong pairing');
    }
    if (envelope.senderDeviceId == deviceId) {
      throw const SyncCryptoException('Own message');
    }
    final box = SecretBox(
      envelope.ciphertext,
      nonce: envelope.nonce,
      mac: Mac(envelope.mac),
    );
    final List<int> clear;
    try {
      clear = await _cipher.decrypt(
        box,
        secretKey: secrets.receiveKey,
        aad: _aad(
          envelope.pairingId,
          envelope.senderDeviceId,
          envelope.seq,
          envelope.messageId,
        ),
      );
    } catch (_) {
      throw const SyncCryptoException('Cannot authenticate message');
    }
    final decoded = jsonDecode(utf8.decode(clear));
    if (decoded is! Map) {
      throw const SyncCryptoException('Malformed operation');
    }
    final op = SyncOperation.fromMap(Map<String, dynamic>.from(decoded));
    if (op.id != envelope.messageId || op.seq != envelope.seq) {
      throw const SyncCryptoException('Header does not match operation');
    }
    return op;
  }

  static List<int> _aad(
    String pairingId,
    String sender,
    int seq,
    String opId,
  ) => utf8.encode('v1|$pairingId|$sender|$seq|$opId');
}
