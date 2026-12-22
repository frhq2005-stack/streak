import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/sync/services/sync_crypto.dart';
import 'package:streak/features/sync/services/sync_pairing.dart';

void main() {
  test('two devices that exchange invites derive the same code', () async {
    final vaultA = MemorySyncKeyVault();
    final vaultB = MemorySyncKeyVault();
    final pairingA = SyncPairingService(vaultA);
    final pairingB = SyncPairingService(vaultB);

    final inviteA = await pairingA.createInvite(
      deviceId: 'device-a',
      deviceName: 'Phone A',
    );
    final inviteB = await pairingB.createInvite(
      deviceId: 'device-b',
      deviceName: 'Phone B',
      pairingId: inviteA.pairingId,
    );
    final secretsA = await pairingA.derive(
      peer: inviteB,
      pairingId: inviteA.pairingId,
      ownDeviceId: 'device-a',
    );
    final secretsB = await pairingB.derive(
      peer: inviteA,
      pairingId: inviteA.pairingId,
      ownDeviceId: 'device-b',
    );

    expect(secretsA.confirmationCode, secretsB.confirmationCode);
    expect(secretsA.pairingId, secretsB.pairingId);
    expect(secretsA.peerDeviceId, 'device-b');
    expect(secretsB.peerDeviceId, 'device-a');
    expect(inviteB.pairingId, inviteA.pairingId);
  });

  test('a mismatched pairing id derives a different code and keys', () async {
    final vaultA = MemorySyncKeyVault();
    final vaultB = MemorySyncKeyVault();
    final pairingA = SyncPairingService(vaultA);
    final pairingB = SyncPairingService(vaultB);
    final inviteA = await pairingA.createInvite(
      deviceId: 'device-a',
      deviceName: 'Phone A',
    );
    final inviteB = await pairingB.createInvite(
      deviceId: 'device-b',
      deviceName: 'Phone B',
    );
    final secretsA = await pairingA.derive(
      peer: inviteB,
      pairingId: inviteA.pairingId,
      ownDeviceId: 'device-a',
    );
    final secretsB = await pairingB.derive(
      peer: inviteA,
      pairingId: inviteB.pairingId,
      ownDeviceId: 'device-b',
    );

    expect(secretsA.confirmationCode, isNot(secretsB.confirmationCode));
    expect(
      await secretsA.sendKey.extractBytes(),
      isNot(await secretsB.receiveKey.extractBytes()),
    );
  });

  test('each invite has a fresh pairing id and only public material', () async {
    final service = SyncPairingService(MemorySyncKeyVault());
    final first = await service.createInvite(
      deviceId: 'device-a',
      deviceName: 'Phone A',
    );
    final second = await service.createInvite(
      deviceId: 'device-a',
      deviceName: 'Phone A',
    );

    expect(first.pairingId, isNot(second.pairingId));
    expect(first.publicKey, hasLength(32));
    expect(first.toCode(), contains('pk='));
    expect(first.toCode(), isNot(contains('private')));
  });

  test('derived pairing keys live in the key vault, not in a map', () async {
    final vaultA = MemorySyncKeyVault();
    final vaultB = MemorySyncKeyVault();
    final pairingA = SyncPairingService(vaultA);
    final pairingB = SyncPairingService(vaultB);
    final inviteA = await pairingA.createInvite(
      deviceId: 'device-a',
      deviceName: 'Phone A',
    );
    final inviteB = await pairingB.createInvite(
      deviceId: 'device-b',
      deviceName: 'Phone B',
      pairingId: inviteA.pairingId,
    );
    final secrets = await pairingA.derive(
      peer: inviteB,
      pairingId: inviteA.pairingId,
      ownDeviceId: 'device-a',
    );
    final pairingVault = SyncPairingVault(vaultA);

    await pairingVault.save(secrets);
    final loaded = await pairingVault.load(secrets.pairingId);

    expect(loaded!.confirmationCode, secrets.confirmationCode);
    expect(
      await loaded.sendKey.extractBytes(),
      await secrets.sendKey.extractBytes(),
    );
    await pairingVault.delete(secrets.pairingId);
    expect(await pairingVault.load(secrets.pairingId), isNull);
  });
}
