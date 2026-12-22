import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:streak/features/sync/services/sync_crypto.dart';

/// Creates and joins pairing invites.
///
/// The private key never leaves [SyncKeyVault]; only the public key is put in
/// the invite code. Both sides derive the same secret once they have each
/// other's invite.
class SyncPairingService {
  const SyncPairingService(this._vault);

  final SyncKeyVault _vault;

  Future<SyncPairingInvite> createInvite({
    required String deviceId,
    required String deviceName,
    String? pairingId,
  }) async {
    final keyPair = await SyncIdentityService(_vault).agreementKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    return SyncPairingInvite(
      pairingId: pairingId ?? SyncCrypto.newPairingId(),
      deviceId: deviceId,
      deviceName: deviceName,
      publicKey: publicKey.bytes,
    );
  }

  Future<SyncPairingSecrets> derive({
    required SyncPairingInvite peer,
    required String pairingId,
    required String ownDeviceId,
  }) async {
    final ownKeyPair = await SyncIdentityService(_vault).agreementKeyPair();
    return SyncCrypto.derivePairing(
      ownKeyPair: ownKeyPair,
      peerPublicKey: SimplePublicKey(
        peer.publicKey,
        type: KeyPairType.x25519,
      ),
      pairingId: pairingId,
      ownDeviceId: ownDeviceId,
      peerDeviceId: peer.deviceId,
    );
  }

  Future<void> forgetIdentity() => _vault.delete('identity:x25519');
}

/// Keeps the derived pairing keys in the (encrypted in production) key vault.
/// This is the only place they are written; they never enter a SyncOperation.
class SyncPairingVault {
  const SyncPairingVault(this._vault);

  final SyncKeyVault _vault;

  static String _key(String pairingId) => 'pairing:$pairingId';

  Future<void> save(SyncPairingSecrets secrets) async {
    final data = {
      'pairingId': secrets.pairingId,
      'ownDeviceId': secrets.ownDeviceId,
      'peerDeviceId': secrets.peerDeviceId,
      'send': base64Encode(await secrets.sendKey.extractBytes()),
      'receive': base64Encode(await secrets.receiveKey.extractBytes()),
      'code': secrets.confirmationCode,
    };
    await _vault.write(
      _key(secrets.pairingId),
      utf8.encode(jsonEncode(data)),
    );
  }

  Future<SyncPairingSecrets?> load(String pairingId) async {
    final raw = await _vault.read(_key(pairingId));
    if (raw == null) return null;
    try {
      final data = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
      return SyncPairingSecrets(
        pairingId: (data['pairingId'] ?? '') as String,
        ownDeviceId: (data['ownDeviceId'] ?? '') as String,
        peerDeviceId: (data['peerDeviceId'] ?? '') as String,
        sendKey: SecretKey(base64Decode((data['send'] ?? '') as String)),
        receiveKey: SecretKey(
          base64Decode((data['receive'] ?? '') as String),
        ),
        confirmationCode: (data['code'] ?? '') as String,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(String pairingId) => _vault.delete(_key(pairingId));
}
