import 'dart:convert';

import 'sync_models.dart';

enum SyncMergeAction {
  applied,
  mergedFields,
  conflictResolved,
  tombstoned,
  resurrected,
  duplicate,
  noChange,
}

class SyncMergeResult {
  const SyncMergeResult({
    required this.action,
    required this.payload,
    required this.state,
    this.changed = false,
    this.conflict,
  });

  final SyncMergeAction action;

  /// The record after the merge (null means tombstone).
  final Map<String, dynamic>? payload;
  final SyncRecordState? state;
  final bool changed;
  final SyncConflict? conflict;
}

/// Deterministic operation merge.
///
/// Rules, in order:
/// 1. an operation id already seen is a duplicate;
/// 2. with no local state, or a base at least as new as the local revision,
///    the operation fast-forwards;
/// 3. a tombstone against a tombstone converges;
/// 4. a tombstone wins over a concurrent update (the update is kept in the
///    conflict inbox); an update that had already seen the tombstone can
///    resurrect;
/// 5. two updates are merged field by field. A field changed on both sides is
///    resolved by (revision, createdAt, deviceId, id), the larger winning, and
///    recorded as a conflict.
class SyncMergeEngine {
  const SyncMergeEngine();

  SyncMergeResult merge({
    required SyncOperation op,
    required SyncRecordState? local,
    required Map<String, dynamic>? localPayload,
    required Set<String> seenOpIds,
  }) {
    final now = DateTime.now().toUtc();
    if (seenOpIds.contains(op.id) || local?.lastOpId == op.id) {
      return SyncMergeResult(
        action: SyncMergeAction.duplicate,
        payload: localPayload,
        state: local,
      );
    }

    if (local == null &&
        localPayload != null &&
        op.entity == SyncEntity.habitDay) {
      if (hashPayload(localPayload) != op.payloadHash) {
        // The person's day has never been synchronized. A remote import must
        // not overwrite it; keep it and let the conflict inbox ask.
        final synthetic = SyncOperation(
          id: 'local-unsynced',
          deviceId: 'local',
          seq: 0,
          entity: op.entity,
          entityId: op.entityId,
          kind: SyncKind.put,
          baseRevision: 0,
          revision: 0,
          createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          payload: localPayload,
        );
        return SyncMergeResult(
          action: SyncMergeAction.noChange,
          payload: localPayload,
          state: SyncRecordState(
            entity: op.entity,
            entityId: op.entityId,
            revision: op.revision + 1,
            lastOpId: op.id,
            tombstone: false,
            snapshotHash: hashPayload(localPayload),
            updatedAt: now,
            deviceId: 'local',
          ),
          conflict: SyncConflict(
            local: synthetic,
            incoming: op,
            createdAt: now,
          ),
        );
      }
    }

    if (local == null) {
      return _apply(op, op.payload, local: null, now: now);
    }

    if (op.baseRevision >= local.revision) {
      final action = local.tombstone && !op.isTombstone
          ? SyncMergeAction.resurrected
          : op.isTombstone
          ? SyncMergeAction.tombstoned
          : SyncMergeAction.applied;
      final result = _apply(op, op.payload, local: local, now: now);
      return SyncMergeResult(
        action: action,
        payload: result.payload,
        state: result.state,
        changed: result.changed,
        conflict: result.conflict,
      );
    }

    if (local.tombstone && op.isTombstone) {
      return SyncMergeResult(
        action: SyncMergeAction.noChange,
        payload: null,
        state: local,
      );
    }

    if (local.tombstone && !op.isTombstone) {
      // The update did not know about the tombstone: it does not resurrect it.
      return _keepLocal(local, localPayload, op, now);
    }

    if (!local.tombstone && op.isTombstone) {
      // A concurrent delete wins. The update stays in the conflict inbox.
      final applied = _apply(op, null, local: local, now: now);
      return SyncMergeResult(
        action: SyncMergeAction.tombstoned,
        payload: null,
        state: applied.state,
        changed: true,
        conflict: _conflict(local, localPayload, op, now),
      );
    }

    final localOp = _localOperation(local, localPayload);
    final remoteWins = compareOperationOrder(op, localOp) > 0;
    final merged = _mergeFields(
      op.base ?? const {},
      localPayload ?? const {},
      op.payload ?? const {},
      remoteWins: remoteWins,
    );
    final same = _same(merged.value, localPayload);
    if (same && !merged.conflict) {
      return SyncMergeResult(
        action: SyncMergeAction.noChange,
        payload: localPayload,
        state: local,
      );
    }
    final revision =
        (local.revision > op.revision ? local.revision : op.revision) + 1;
    final state = SyncRecordState(
      entity: local.entity,
      entityId: local.entityId,
      revision: revision,
      lastOpId: op.id,
      tombstone: false,
      snapshotHash: hashPayload(merged.value),
      updatedAt: now,
      deviceId: deviceIdOfWinner(op, localOp),
    );
    return SyncMergeResult(
      action: merged.conflict
          ? SyncMergeAction.conflictResolved
          : SyncMergeAction.mergedFields,
      payload: merged.value,
      state: state,
      changed: !same,
      conflict: merged.conflict
          ? _conflict(local, localPayload, op, now)
          : null,
    );
  }

  SyncMergeResult _apply(
    SyncOperation op,
    Map<String, dynamic>? payload, {
    required SyncRecordState? local,
    required DateTime now,
  }) {
    final revision = local == null
        ? op.revision
        : (local.revision > op.revision ? local.revision : op.revision);
    final state = SyncRecordState(
      entity: op.entity,
      entityId: op.entityId,
      revision: revision,
      lastOpId: op.id,
      tombstone: op.isTombstone,
      snapshotHash: hashPayload(payload),
      updatedAt: now,
      deviceId: op.deviceId,
    );
    return SyncMergeResult(
      action: op.isTombstone
          ? SyncMergeAction.tombstoned
          : SyncMergeAction.applied,
      payload: payload,
      state: state,
      changed: true,
    );
  }

  SyncMergeResult _keepLocal(
    SyncRecordState local,
    Map<String, dynamic>? localPayload,
    SyncOperation op,
    DateTime now,
  ) => SyncMergeResult(
    action: SyncMergeAction.noChange,
    payload: localPayload,
    state: local,
    conflict: _conflict(local, localPayload, op, now),
  );

  SyncConflict _conflict(
    SyncRecordState local,
    Map<String, dynamic>? localPayload,
    SyncOperation incoming,
    DateTime now,
  ) => SyncConflict(
    local: _localOperation(local, localPayload),
    incoming: incoming,
    createdAt: now,
  );

  SyncOperation _localOperation(
    SyncRecordState local,
    Map<String, dynamic>? payload,
  ) => SyncOperation(
    id: local.lastOpId,
    deviceId: local.deviceId,
    seq: 0,
    entity: local.entity,
    entityId: local.entityId,
    kind: local.tombstone ? SyncKind.delete : SyncKind.put,
    baseRevision: local.revision - 1,
    revision: local.revision,
    createdAt: local.updatedAt,
    payload: payload,
  );

  ({Map<String, dynamic> value, bool conflict}) _mergeFields(
    Map<String, dynamic> base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote, {
    required bool remoteWins,
  }) {
    final keys = {...base.keys, ...local.keys, ...remote.keys};
    final out = <String, dynamic>{};
    var conflict = false;
    for (final key in keys) {
      final inBase = base.containsKey(key);
      final inLocal = local.containsKey(key);
      final inRemote = remote.containsKey(key);
      final b = base[key];
      final l = local[key];
      final r = remote[key];
      final localChanged = inLocal != inBase || !_same(l, b);
      final remoteChanged = inRemote != inBase || !_same(r, b);
      if (localChanged && remoteChanged) {
        if (_same(l, r)) {
          if (inLocal) out[key] = l;
        } else {
          conflict = true;
          if (remoteWins) {
            if (inRemote) out[key] = r;
          } else if (inLocal) {
            out[key] = l;
          }
        }
      } else if (localChanged) {
        if (inLocal) out[key] = l;
      } else if (remoteChanged) {
        if (inRemote) out[key] = r;
      } else if (inLocal) {
        out[key] = l;
      }
    }
    return (value: out, conflict: conflict);
  }

  static bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

  static String deviceIdOfWinner(SyncOperation remote, SyncOperation local) =>
      compareOperationOrder(remote, local) > 0
      ? remote.deviceId
      : local.deviceId;
}
