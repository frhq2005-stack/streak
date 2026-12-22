import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/sync/data/sync_merge.dart';
import 'package:streak/features/sync/data/sync_models.dart';

SyncOperation _op({
  String id = 'op1',
  String device = 'device-a',
  SyncEntity entity = SyncEntity.habitDay,
  String entityId = 'habit-1|01-01-2026',
  SyncKind kind = SyncKind.put,
  int base = 0,
  int revision = 1,
  Map<String, dynamic>? baseMap,
  Map<String, dynamic>? payload,
  DateTime? at,
}) => SyncOperation(
  id: id,
  deviceId: device,
  seq: revision,
  entity: entity,
  entityId: entityId,
  kind: kind,
  baseRevision: base,
  revision: revision,
  createdAt: at ?? DateTime.utc(2026, 1, 1),
  base: baseMap,
  payload: payload,
);

SyncRecordState _state({
  SyncEntity entity = SyncEntity.habitDay,
  String entityId = 'habit-1|01-01-2026',
  int revision = 1,
  bool tombstone = false,
  String device = 'device-a',
  Map<String, dynamic>? payload,
  DateTime? at,
}) => SyncRecordState(
  entity: entity,
  entityId: entityId,
  revision: revision,
  lastOpId: 'local-op',
  tombstone: tombstone,
  snapshotHash: hashPayload(payload),
  updatedAt: at ?? DateTime.utc(2026, 1, 1),
  deviceId: device,
);

void main() {
  const merge = SyncMergeEngine();

  test('the first operation applies and establishes a revision', () {
    final result = merge.merge(
      op: _op(payload: {'count': 1}),
      local: null,
      localPayload: null,
      seenOpIds: const {},
    );

    expect(result.changed, isTrue);
    expect(result.payload, {'count': 1});
    expect(result.state!.revision, 1);
    expect(result.state!.tombstone, isFalse);
  });

  test('a replayed operation is a duplicate', () {
    final op = _op(payload: {'count': 1});
    final result = merge.merge(
      op: op,
      local: _state(payload: {'count': 1}),
      localPayload: {'count': 1},
      seenOpIds: {op.id},
    );

    expect(result.action, SyncMergeAction.duplicate);
    expect(result.changed, isFalse);
  });

  test('two independent records both survive', () {
    final first = merge.merge(
      op: _op(entityId: 'habit-1|01-01-2026', payload: {'count': 1}),
      local: null,
      localPayload: null,
      seenOpIds: const {},
    );
    final second = merge.merge(
      op: _op(
        id: 'op2',
        entityId: 'habit-2|01-01-2026',
        payload: {'count': 2},
      ),
      local: null,
      localPayload: null,
      seenOpIds: const {},
    );

    expect(first.payload, {'count': 1});
    expect(second.payload, {'count': 2});
  });

  test('a tick followed by an untick ends as a tombstone', () {
    final tick = merge.merge(
      op: _op(payload: {'count': 10}),
      local: null,
      localPayload: null,
      seenOpIds: const {},
    );
    final untick = merge.merge(
      op: _op(
        id: 'op2',
        kind: SyncKind.delete,
        base: 1,
        revision: 2,
        baseMap: {'count': 10},
      ),
      local: tick.state,
      localPayload: tick.payload,
      seenOpIds: {tick.state!.lastOpId},
    );

    expect(untick.action, SyncMergeAction.tombstoned);
    expect(untick.payload, isNull);
    expect(untick.state!.tombstone, isTrue);
  });

  test('different fields changed concurrently merge without a conflict', () {
    final result = merge.merge(
      op: _op(
        id: 'remote',
        device: 'device-b',
        baseMap: {'count': 1, 'steps': <String>[]},
        payload: {
          'count': 1,
          'steps': ['b'],
        },
      ),
      local: _state(
        payload: {'count': 5, 'steps': <String>[]},
      ),
      localPayload: {'count': 5, 'steps': <String>[]},
      seenOpIds: const {},
    );

    expect(result.action, SyncMergeAction.mergedFields);
    expect(result.payload, {
      'count': 5,
      'steps': ['b'],
    });
    expect(result.conflict, isNull);
  });

  test('the same field changed concurrently follows the documented tuple', () {
    final result = merge.merge(
      op: _op(
        id: 'remote',
        device: 'device-b',
        payload: {'count': 2},
        at: DateTime.utc(2026, 1, 2),
      ),
      local: _state(
        payload: {'count': 1},
        at: DateTime.utc(2026, 1, 1),
      ),
      localPayload: {'count': 1},
      seenOpIds: const {},
    );

    expect(result.action, SyncMergeAction.conflictResolved);
    expect(result.payload, {'count': 2});
    expect(result.conflict, isNotNull);
  });

  test('a concurrent tombstone wins over an update and is kept for review', () {
    final result = merge.merge(
      op: _op(
        id: 'delete',
        device: 'device-b',
        kind: SyncKind.delete,
        base: 0,
        revision: 1,
      ),
      local: _state(payload: {'count': 3}),
      localPayload: {'count': 3},
      seenOpIds: const {},
    );

    expect(result.action, SyncMergeAction.tombstoned);
    expect(result.payload, isNull);
    expect(result.state!.tombstone, isTrue);
    expect(result.conflict, isNotNull);
  });

  test('an update that saw the tombstone can resurrect', () {
    final deleted = _state(
      revision: 2,
      tombstone: true,
      device: 'device-b',
      payload: null,
    );
    final result = merge.merge(
      op: _op(
        id: 'resurrect',
        base: 2,
        revision: 3,
        payload: {'count': 4},
      ),
      local: deleted,
      localPayload: null,
      seenOpIds: const {},
    );

    expect(result.action, SyncMergeAction.resurrected);
    expect(result.payload, {'count': 4});
    expect(result.state!.tombstone, isFalse);
  });

  test('a first remote habit-day never overwrites an unsynced manual day', () {
    final result = merge.merge(
      op: _op(payload: {'count': 10}),
      local: null,
      localPayload: {'count': 3},
      seenOpIds: const {},
    );

    expect(result.payload, {'count': 3});
    expect(result.changed, isFalse);
    expect(result.state, isNotNull);
    expect(result.conflict, isNotNull);
  });

  test('a first remote habit-day converges when the payload is equal', () {
    final result = merge.merge(
      op: _op(payload: {'count': 3}),
      local: null,
      localPayload: {'count': 3},
      seenOpIds: const {},
    );

    expect(result.action, SyncMergeAction.applied);
    expect(result.payload, {'count': 3});
    expect(result.conflict, isNull);
  });

  test('the settings filter drops every secret and keeps ordinary prefs', () {
    final filtered = SyncScope.filterSettings({
      'accentColor': 42,
      'appLockPin': 'hash',
      'appLockRecovery': 'hash',
      'githubToken': 'ghp_x',
      'chessComCookie': 'x',
      'syncKeys': 'x',
      'autoBackupFolder': '/tmp/x',
    });

    expect(filtered.keys, ['accentColor']);
  });

  test('the deny list covers lock, pairing and connector material', () {
    for (final key in [
      'appLockPin',
      'appLockPinSalt',
      'appLockRecovery',
      'syncKeys',
      'syncPairing',
      'githubToken',
      'chessComToken',
      'deviceId',
    ]) {
      expect(SyncScope.isSecretKey(key), isTrue, reason: key);
    }
  });

  test('pairing metadata carries no key material', () {
    final map = SyncPairing(
      id: 'pair',
      peerDeviceId: 'device-b',
      peerName: 'B',
      createdAt: DateTime.utc(2026, 1, 1),
    ).toMap();

    expect(map.containsKey('key'), isFalse);
    expect(map.containsKey('secret'), isFalse);
    expect(map.toString(), isNot(contains('private')));
  });
}
