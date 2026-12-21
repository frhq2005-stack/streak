import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/services/sync_crypto.dart';

class _XorWrapper implements SyncKeyWrapper {
  const _XorWrapper(this.mask);

  final int mask;

  @override
  Future<List<int>> wrap(List<int> plain) async => [
    for (final byte in plain) byte ^ mask,
  ];

  @override
  Future<List<int>> unwrap(List<int> wrapped) async => [
    for (final byte in wrapped) byte ^ mask,
  ];
}

SyncOperation _op({String id = 'op-1', int seq = 1}) => SyncOperation(
  id: id,
  deviceId: 'device-a',
  seq: seq,
  entity: SyncEntity.habitDay,
  entityId: 'habit-1|01-01-2026',
  kind: SyncKind.put,
  baseRevision: 0,
  revision: 1,
  createdAt: DateTime.utc(2026, 1, 1),
  payload: const {'count': 2},
);

Future<({SyncPairingSecrets a, SyncPairingSecrets b})> _pair() async {
  final keyA = await X25519().newKeyPair();
  final keyB = await X25519().newKeyPair();
  final publicA = await keyA.extractPublicKey();
  final publicB = await keyB.extractPublicKey();
  final a = await SyncCrypto.derivePairing(
    ownKeyPair: keyA,
    peerPublicKey: publicB,
    pairingId: 'pairing-1',
    ownDeviceId: 'device-a',
    peerDeviceId: 'device-b',
  );
  final b = await SyncCrypto.derivePairing(
    ownKeyPair: keyB,
    peerPublicKey: publicA,
    pairingId: 'pairing-1',
    ownDeviceId: 'device-b',
    peerDeviceId: 'device-a',
  );
  return (a: a, b: b);
}

void main() {
  test(
    'both devices derive the same confirmation code and directional keys',
    () async {
      final pair = await _pair();

      expect(pair.a.confirmationCode, pair.b.confirmationCode);
      expect(pair.a.confirmationCode, matches(RegExp(r'^\d{6}$')));
      expect(
        await pair.a.sendKey.extractBytes(),
        await pair.b.receiveKey.extractBytes(),
      );
      expect(
        await pair.b.sendKey.extractBytes(),
        await pair.a.receiveKey.extractBytes(),
      );
    },
  );

  test('an envelope round-trips between the paired devices', () async {
    final pair = await _pair();
    final codecA = SyncEnvelopeCodec(
      pairingId: 'pairing-1',
      deviceId: 'device-a',
      secrets: pair.a,
    );
    final codecB = SyncEnvelopeCodec(
      pairingId: 'pairing-1',
      deviceId: 'device-b',
      secrets: pair.b,
    );
    final op = _op();

    final opened = await codecB.open(await codecA.seal(op));

    expect(opened.id, op.id);
    expect(opened.payload, op.payload);
  });

  test('a tampered ciphertext, nonce or MAC is rejected', () async {
    final pair = await _pair();
    final codecA = SyncEnvelopeCodec(
      pairingId: 'pairing-1',
      deviceId: 'device-a',
      secrets: pair.a,
    );
    final codecB = SyncEnvelopeCodec(
      pairingId: 'pairing-1',
      deviceId: 'device-b',
      secrets: pair.b,
    );
    final envelope = await codecA.seal(_op());
    final bad = SyncEnvelope(
      pairingId: envelope.pairingId,
      senderDeviceId: envelope.senderDeviceId,
      messageId: envelope.messageId,
      seq: envelope.seq,
      createdAt: envelope.createdAt,
      nonce: [...envelope.nonce]..[0] ^= 1,
      ciphertext: [...envelope.ciphertext]..[0] ^= 1,
      mac: [...envelope.mac]..[0] ^= 1,
    );

    await expectLater(
      codecB.open(bad),
      throwsA(isA<SyncCryptoException>()),
    );
  });

  test('an envelope round-trips through JSON without plaintext', () async {
    final pair = await _pair();
    final codecA = SyncEnvelopeCodec(
      pairingId: 'pairing-1',
      deviceId: 'device-a',
      secrets: pair.a,
    );
    final codecB = SyncEnvelopeCodec(
      pairingId: 'pairing-1',
      deviceId: 'device-b',
      secrets: pair.b,
    );
    final envelope = await codecA.seal(_op());

    final json = envelope.toJson();
    final copy = SyncEnvelope.fromJson(json);
    final opened = await codecB.open(copy);

    expect(json, isNot(contains('count')));
    expect(copy.messageId, envelope.messageId);
    expect(opened.payload, {'count': 2});
  });

  test(
    'a message from another pairing or the device itself is rejected',
    () async {
      final pair = await _pair();
      final codecA = SyncEnvelopeCodec(
        pairingId: 'pairing-1',
        deviceId: 'device-a',
        secrets: pair.a,
      );
      final own = SyncEnvelopeCodec(
        pairingId: 'pairing-1',
        deviceId: 'device-a',
        secrets: pair.a,
      );
      final other = SyncEnvelopeCodec(
        pairingId: 'pairing-2',
        deviceId: 'device-b',
        secrets: pair.b,
      );
      final envelope = await codecA.seal(_op());

      await expectLater(
        own.open(envelope),
        throwsA(isA<SyncCryptoException>()),
      );
      await expectLater(
        other.open(envelope),
        throwsA(isA<SyncCryptoException>()),
      );
    },
  );

  test('a pairing invite contains only public material', () async {
    final key = await X25519().newKeyPair();
    final public = await key.extractPublicKey();
    final invite = SyncPairingInvite(
      pairingId: 'pairing-1',
      deviceId: 'device-a',
      deviceName: 'Phone',
      publicKey: public.bytes,
    );

    final decoded = SyncPairingInvite.fromCode(invite.toCode());

    expect(decoded.pairingId, invite.pairingId);
    expect(decoded.publicKey, invite.publicKey);
    expect(invite.toCode(), isNot(contains('private')));
  });

  test('the encrypted vault wraps and unwraps, and deletes', () async {
    final inner = MemorySyncKeyVault();
    final vault = EncryptedSyncKeyVault(inner, const _XorWrapper(0x5A));

    await vault.write('identity', [1, 2, 3, 4]);
    final raw = await inner.read('identity');
    final read = await vault.read('identity');
    await vault.delete('identity');

    expect(raw, isNot([1, 2, 3, 4]));
    expect(read, [1, 2, 3, 4]);
    expect(await vault.read('identity'), isNull);
  });

  test('pairing secrets never print key material', () async {
    final pair = await _pair();
    final printed = pair.a.toString();
    final keyBytes = await pair.a.sendKey.extractBytes();

    expect(printed, contains(pair.a.confirmationCode));
    expect(printed, isNot(contains('$keyBytes')));
  });
}
