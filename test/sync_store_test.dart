import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/data/sync_store.dart';

import 'support/app_harness.dart';

SyncOperation _op({required String id, required int seq}) => SyncOperation(
  id: id,
  deviceId: 'device-a',
  seq: seq,
  entity: SyncEntity.habitDay,
  entityId: 'h1|01-01-2026',
  kind: SyncKind.put,
  baseRevision: 0,
  revision: 1,
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(seconds: seq)),
  payload: {'count': seq},
);

void main() {
  useEmptyStore();

  late SyncStore store;

  setUp(() async {
    store = await SyncStore.open(name: 'sync_store_test');
  });

  test('sequence numbers are monotonic', () {
    expect(store.nextSequence(), 1);
    expect(store.nextSequence(), 2);
    expect(store.nextSequence(), 3);
  });

  test('the outbox is ordered and removable', () async {
    await store.saveOperation(_op(id: 'b', seq: 2));
    await store.saveOperation(_op(id: 'a', seq: 1));

    expect(store.outbox().map((op) => op.id), ['a', 'b']);

    await store.removeOperation('a');
    expect(store.outbox().map((op) => op.id), ['b']);
  });

  test('seen ids, records and conflicts persist', () async {
    await store.markSeen('op-1');
    await store.saveRecord(
      SyncRecordState(
        entity: SyncEntity.habitDay,
        entityId: 'h1|01-01-2026',
        revision: 2,
        lastOpId: 'op-1',
        tombstone: false,
        snapshotHash: 'hash',
        updatedAt: DateTime.utc(2026, 1, 1),
        deviceId: 'device-a',
      ),
    );
    final conflict = SyncConflict(
      local: _op(id: 'local', seq: 1),
      incoming: _op(id: 'remote', seq: 2),
      createdAt: DateTime.utc(2026, 1, 2),
    );
    await store.saveConflict(conflict);
    await store.resolveConflict(conflict.id);

    expect(store.seenOpIds(), {'op-1'});
    expect(store.record(SyncEntity.habitDay, 'h1|01-01-2026')!.revision, 2);
    expect(store.conflicts().single.resolved, isTrue);
  });

  test('pairing pause, revoke and cursors are local state', () async {
    final pairing = SyncPairing(
      id: 'pair',
      peerDeviceId: 'device-b',
      peerName: 'B',
      createdAt: DateTime.utc(2026, 1, 1),
    );
    await store.savePairing(pairing);
    await store.savePairing(pairing.copyWith(paused: true, revoked: true));
    await store.setCursor('device-b', 7);

    expect(store.pairing('pair')!.paused, isTrue);
    expect(store.pairing('pair')!.revoked, isTrue);
    expect(store.cursor('device-b'), 7);
    expect(store.cursor('nobody'), 0);
  });
}
