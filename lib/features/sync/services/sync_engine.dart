import 'package:streak/features/sync/data/sync_merge.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/data/sync_store.dart';
import 'package:streak/features/sync/services/sync_crypto.dart';
import 'package:streak/features/sync/services/sync_transport.dart';
import 'package:uuid/uuid.dart';

/// Reads and writes one kind of local record. Appliers must be idempotent:
/// writing the same payload twice has the same effect as writing it once.
abstract interface class SyncApplier {
  SyncEntity get entity;
  Future<Map<String, dynamic>?> read(String entityId);
  Future<void> apply(String entityId, Map<String, dynamic>? payload);
}

class SyncPumpResult {
  const SyncPumpResult({
    this.sent = 0,
    this.applied = 0,
    this.failed = 0,
  });

  final int sent;
  final int applied;
  final int failed;

  bool get ok => failed == 0;
}

class SyncEngine {
  SyncEngine({
    required this.deviceId,
    required this.store,
    this.merge = const SyncMergeEngine(),
  });

  final String deviceId;
  final SyncStore store;
  final SyncMergeEngine merge;
  final Map<SyncEntity, SyncApplier> _appliers = {};

  static const _uuid = Uuid();

  void register(SyncApplier applier) {
    _appliers[applier.entity] = applier;
  }

  SyncApplier? applierFor(SyncEntity entity) => _appliers[entity];

  /// Records a local change as an operation. Returns null when nothing
  /// changed, so a listener can call this after every edit safely.
  Future<SyncOperation?> capture(
    SyncEntity entity,
    String entityId, {
    Map<String, dynamic>? payload,
    bool delete = false,
    SyncOrigin origin = SyncOrigin.local,
  }) async {
    final applier = _appliers[entity];
    if (applier == null) {
      throw StateError('No applier registered for ${entity.id}');
    }
    final current = await applier.read(entityId);
    final next = delete ? null : (payload ?? current);
    final state = store.record(entity, entityId);
    if (!delete &&
        state != null &&
        state.snapshotHash == hashPayload(next) &&
        !state.tombstone) {
      return null;
    }
    if (delete && current == null && (state == null || state.tombstone)) {
      return null;
    }

    final revision = (state?.revision ?? 0) + 1;
    final createdAt = DateTime.now().toUtc();
    final op = SyncOperation(
      id: _uuid.v4(),
      deviceId: deviceId,
      seq: store.nextSequence(),
      entity: entity,
      entityId: entityId,
      kind: delete ? SyncKind.delete : SyncKind.put,
      baseRevision: state?.revision ?? 0,
      revision: revision,
      createdAt: createdAt,
      base: current,
      payload: next,
      origin: origin,
    );
    await store.saveOperation(op);
    await store.saveRecord(
      SyncRecordState(
        entity: entity,
        entityId: entityId,
        revision: revision,
        lastOpId: op.id,
        tombstone: delete,
        snapshotHash: hashPayload(next),
        updatedAt: createdAt,
        deviceId: deviceId,
      ),
    );
    return op;
  }

  /// Merges one operation from a peer (or a test) and applies the winner.
  Future<SyncMergeResult> accept(SyncOperation op) async {
    final applier = _appliers[op.entity];
    if (applier == null) {
      return const SyncMergeResult(
        action: SyncMergeAction.noChange,
        payload: null,
        state: null,
      );
    }
    final local = store.record(op.entity, op.entityId);
    final localPayload = await applier.read(op.entityId);
    final result = merge.merge(
      op: op,
      local: local,
      localPayload: localPayload,
      seenOpIds: store.seenOpIds(),
    );
    if (result.changed) await applier.apply(op.entityId, result.payload);
    if (result.state != null && result.action != SyncMergeAction.duplicate) {
      await store.saveRecord(result.state!);
    }
    if (result.conflict != null) {
      await store.saveConflict(result.conflict!);
    }
    await store.markSeen(op.id);
    final cursor = store.cursor(op.deviceId);
    if (op.seq > cursor) await store.setCursor(op.deviceId, op.seq);
    return result;
  }

  /// Sends the outbox, then reads and merges incoming envelopes. Safe to call
  /// repeatedly: duplicates are acknowledged and ignored.
  Future<SyncPumpResult> pump({
    required SyncTransport transport,
    required SyncEnvelopeCodec codec,
    required String pairingId,
  }) async {
    final pairing = store.pairing(pairingId);
    if (pairing == null || pairing.revoked || pairing.paused) {
      return const SyncPumpResult();
    }

    var sent = 0;
    var applied = 0;
    var failed = 0;

    for (final op in store.outbox()) {
      try {
        await transport.send(await codec.seal(op));
        await store.removeOperation(op.id);
        sent++;
      } catch (_) {
        failed++;
        break;
      }
    }

    for (final envelope in await transport.receive()) {
      if (envelope.pairingId != pairingId) continue;
      try {
        final op = await codec.open(envelope);
        final result = await accept(op);
        if (result.state == null) {
          failed++;
          continue;
        }
        await transport.ack(envelope);
        if (result.changed) applied++;
      } catch (_) {
        // A malformed or hostile envelope must never take the app down. It is
        // left unacknowledged so a fixed build can retry it.
        failed++;
      }
    }

    if (sent > 0 || applied > 0) {
      await store.savePairing(
        pairing.copyWith(lastSyncAt: DateTime.now().toUtc()),
      );
    }
    return SyncPumpResult(sent: sent, applied: applied, failed: failed);
  }

  Future<void> revoke(String pairingId) async {
    final pairing = store.pairing(pairingId);
    if (pairing == null) return;
    await store.savePairing(pairing.copyWith(revoked: true));
  }
}
