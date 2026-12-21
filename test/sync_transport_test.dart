import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/services/sync_transport.dart';

SyncEnvelope _envelope({String id = 'message-1', int seq = 1}) => SyncEnvelope(
  pairingId: 'pair/../1',
  senderDeviceId: 'device-a',
  messageId: id,
  seq: seq,
  createdAt: DateTime.utc(2026, 1, 1),
  nonce: const [1, 2, 3],
  ciphertext: const [4, 5, 6],
  mac: const [7, 8, 9],
);

void main() {
  test('the folder mailbox delivers once and honours acks', () async {
    final dir = await Directory.systemTemp.createTemp('streak_mailbox');
    addTearDown(() => dir.delete(recursive: true));
    final a = FolderMailboxTransport(
      root: dir,
      pairingId: 'pair/../1',
      deviceId: 'device-a',
    );
    final b = FolderMailboxTransport(
      root: dir,
      pairingId: 'pair/../1',
      deviceId: 'device-b',
    );
    final envelope = _envelope();

    await a.send(envelope);
    final first = await b.receive();
    final replay = await b.receive();

    expect(first.single.messageId, envelope.messageId);
    expect(replay.single.messageId, envelope.messageId);

    await b.ack(envelope);
    expect(await b.receive(), isEmpty);
  });

  test('a malformed mailbox file is skipped', () async {
    final dir = await Directory.systemTemp.createTemp('streak_mailbox_bad');
    addTearDown(() => dir.delete(recursive: true));
    final a = FolderMailboxTransport(
      root: dir,
      pairingId: 'pair',
      deviceId: 'device-a',
    );
    final b = FolderMailboxTransport(
      root: dir,
      pairingId: 'pair',
      deviceId: 'device-b',
    );
    final inbox = Directory('${dir.path}/streak_sync/pair/device-a');
    await inbox.create(recursive: true);
    await File('${inbox.path}/bad.json').writeAsString('not json');

    expect(await b.receive(), isEmpty);
    expect(b.skippedFiles, 1);
    expect(await a.receive(), isEmpty);
  });
}
