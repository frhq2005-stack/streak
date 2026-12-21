import 'dart:io';

import 'package:streak/features/sync/data/sync_models.dart';

abstract interface class SyncTransport {
  Future<void> send(SyncEnvelope envelope);
  Future<List<SyncEnvelope>> receive();
  Future<void> ack(SyncEnvelope envelope);
  Future<void> close();
}

/// Two in-memory endpoints for tests. Delivery is at-least-once: receive does
/// not remove a message until ack, so a test can replay it on purpose.
class LoopbackTransport implements SyncTransport {
  LoopbackTransport(this.deviceId);

  final String deviceId;
  final List<SyncEnvelope> _inbox = [];
  final List<SyncEnvelope> _sent = [];
  LoopbackTransport? peer;

  static (LoopbackTransport, LoopbackTransport) pair() {
    final a = LoopbackTransport('device-a');
    final b = LoopbackTransport('device-b');
    a.peer = b;
    b.peer = a;
    return (a, b);
  }

  List<SyncEnvelope> get sent => List.unmodifiable(_sent);

  @override
  Future<void> send(SyncEnvelope envelope) async {
    final other = peer;
    if (other == null) throw StateError('Loopback is closed');
    other._inbox.add(envelope);
    _sent.add(envelope);
  }

  @override
  Future<List<SyncEnvelope>> receive() async => List.of(_inbox);

  @override
  Future<void> ack(SyncEnvelope envelope) async {
    _inbox.removeWhere((item) => item.messageId == envelope.messageId);
  }

  @override
  Future<void> close() async {
    peer = null;
  }
}

/// A mailbox in a folder the person already controls (for example the folder
/// Streak uses for automatic backups, carried by Syncthing or a cable).
///
/// Layout:
///   root/streak_sync/pairingId/deviceId/seq-messageId.json
///   root/streak_sync/pairingId/deviceId/acks/messageId.ack
///
/// The envelope is already encrypted. File names contain only random ids and
/// sequence numbers.
class FolderMailboxTransport implements SyncTransport {
  FolderMailboxTransport({
    required this.root,
    required this.pairingId,
    required this.deviceId,
  });

  final Directory root;
  final String pairingId;
  final String deviceId;
  int skippedFiles = 0;

  Directory get _pairingDir =>
      Directory('${root.path}/streak_sync/${_safe(pairingId)}');

  Directory get _ownDir => Directory('${_pairingDir.path}/${_safe(deviceId)}');

  Directory get _ackDir => Directory('${_ownDir.path}/acks');

  static String _safe(String value) =>
      value.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

  @override
  Future<void> send(SyncEnvelope envelope) async {
    await _ownDir.create(recursive: true);
    final name =
        '${envelope.seq.toString().padLeft(10, '0')}-'
        '${_safe(envelope.messageId)}.json';
    final target = File('${_ownDir.path}/$name');
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(envelope.toJson(), flush: true);
    await temp.rename(target.path);
  }

  @override
  Future<List<SyncEnvelope>> receive() async {
    if (!_pairingDir.existsSync()) return const [];
    final acked = _ackedIds();
    final result = <SyncEnvelope>[];
    final seen = <String>{};
    for (final entry in _pairingDir.listSync()) {
      if (entry is! Directory) continue;
      if (entry.path == _ownDir.path) continue;
      for (final file in entry.listSync()) {
        if (file is! File || !file.path.endsWith('.json')) continue;
        try {
          final envelope = SyncEnvelope.fromJson(file.readAsStringSync());
          if (acked.contains(envelope.messageId)) continue;
          if (!seen.add(envelope.messageId)) continue;
          result.add(envelope);
        } catch (_) {
          skippedFiles++;
        }
      }
    }
    result.sort((a, b) {
      final bySeq = a.seq.compareTo(b.seq);
      return bySeq != 0 ? bySeq : a.messageId.compareTo(b.messageId);
    });
    return result;
  }

  Set<String> _ackedIds() {
    if (!_ackDir.existsSync()) return const {};
    return {
      for (final file in _ackDir.listSync())
        if (file is File && file.path.endsWith('.ack'))
          file.uri.pathSegments.last.replaceFirst('.ack', ''),
    };
  }

  @override
  Future<void> ack(SyncEnvelope envelope) async {
    await _ackDir.create(recursive: true);
    await File(
      '${_ackDir.path}/${_safe(envelope.messageId)}.ack',
    ).writeAsString('1', flush: true);
  }

  @override
  Future<void> close() async {}
}
