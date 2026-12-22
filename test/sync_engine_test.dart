import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streak/core/database/local_store.dart';
import 'package:streak/core/extensions/date_extensions.dart';
import 'package:streak/features/habits/data/habit.dart';
import 'package:streak/features/habits/state/habits_controller.dart';
import 'package:streak/features/sync/data/sync_merge.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/data/sync_store.dart';
import 'package:streak/features/sync/services/focus_gate_sync.dart';
import 'package:streak/features/sync/services/habit_day_sync.dart';
import 'package:streak/features/sync/services/sync_crypto.dart';
import 'package:streak/features/sync/services/sync_engine.dart';
import 'package:streak/features/sync/services/sync_transport.dart';
import 'package:streak/features/sync/state/sync_controller.dart';

import 'support/app_harness.dart';

SyncEngine _engine(
  String deviceId,
  SyncStore store,
  HabitsController habits,
  FocusGateRuleSet rules,
) {
  final engine = SyncEngine(deviceId: deviceId, store: store);
  engine.register(HabitDayApplier(habits));
  engine.register(FocusGateApplier(rules));
  return engine;
}

Future<void> _pair(
  SyncStore store,
  String pairingId,
  String peerDeviceId,
) => store.savePairing(
  SyncPairing(
    id: pairingId,
    peerDeviceId: peerDeviceId,
    peerName: peerDeviceId,
    createdAt: DateTime.utc(2026, 1, 1),
  ),
);

Future<({SyncEnvelopeCodec a, SyncEnvelopeCodec b})> _codecs(
  String pairingId,
) async {
  final a = await X25519().newKeyPair();
  final b = await X25519().newKeyPair();
  final aPublic = await a.extractPublicKey();
  final bPublic = await b.extractPublicKey();
  final secretsA = await SyncCrypto.derivePairing(
    ownKeyPair: a,
    peerPublicKey: bPublic,
    pairingId: pairingId,
    ownDeviceId: 'device-a',
    peerDeviceId: 'device-b',
  );
  final secretsB = await SyncCrypto.derivePairing(
    ownKeyPair: b,
    peerPublicKey: aPublic,
    pairingId: pairingId,
    ownDeviceId: 'device-b',
    peerDeviceId: 'device-a',
  );
  expect(secretsA.confirmationCode, secretsB.confirmationCode);
  return (
    a: SyncEnvelopeCodec(
      pairingId: pairingId,
      deviceId: 'device-a',
      secrets: secretsA,
    ),
    b: SyncEnvelopeCodec(
      pairingId: pairingId,
      deviceId: 'device-b',
      secrets: secretsB,
    ),
  );
}

void main() {
  useEmptyStore();

  late SyncStore storeA;
  late SyncStore storeB;
  late HabitsController habitsA;
  late HabitsController habitsB;
  late FocusGateRuleSet rulesA;
  late FocusGateRuleSet rulesB;
  late SyncEngine engineA;
  late SyncEngine engineB;

  setUp(() async {
    storeA = await SyncStore.open(name: 'sync_a');
    storeB = await SyncStore.open(name: 'sync_b');
    habitsA = HabitsController();
    habitsB = HabitsController();
    rulesA = FocusGateRuleSet();
    rulesB = FocusGateRuleSet();
    engineA = _engine('device-a', storeA, habitsA, rulesA);
    engineB = _engine('device-b', storeB, habitsB, rulesB);
  });

  tearDown(() {
    habitsA.dispose();
    habitsB.dispose();
  });

  Future<void> seedHabit({double target = 10}) async {
    await LocalStore.writeHabit(
      testHabit(
        id: 'h1',
        name: 'Workout',
        kind: HabitKind.quantitative,
        perDayTarget: target,
      ),
    );
    await habitsA.reload();
    await habitsB.reload();
  }

  test('a tick on A appears exactly once on B', () async {
    await seedHabit();
    final today = AppClock.today();
    await habitsA.toggle('h1', today);

    final ops = await HabitDaySync(
      engineA,
      HabitDayApplier(habitsA),
    ).captureChanged();
    expect(ops, hasLength(1));

    final applied = await engineB.accept(ops.single);
    expect(applied.changed, isTrue);
    expect(habitsB.byId('h1')!.isCompletedOn(today), isTrue);
    final count = habitsB.byId('h1')!.completions[today.dayKey]!.count;

    final replay = await engineB.accept(ops.single);
    expect(replay.action, SyncMergeAction.duplicate);
    expect(habitsB.byId('h1')!.completions[today.dayKey]!.count, count);
  });

  test('an untick propagates as a tombstone', () async {
    await seedHabit();
    final today = AppClock.today();
    await habitsA.toggle('h1', today);
    final tick = await HabitDaySync(
      engineA,
      HabitDayApplier(habitsA),
    ).captureChanged();
    await engineB.accept(tick.single);

    await habitsB.toggle('h1', today);
    final untick = await HabitDaySync(
      engineB,
      HabitDayApplier(habitsB),
    ).captureChanged();
    expect(untick, hasLength(1));
    expect(untick.single.isTombstone, isTrue);

    await engineA.accept(untick.single);
    expect(habitsA.byId('h1')!.completions.containsKey(today.dayKey), isFalse);
  });

  test('amounts and corrections travel both ways', () async {
    await seedHabit(target: 100);
    final today = AppClock.today();
    final syncA = HabitDaySync(engineA, HabitDayApplier(habitsA));
    final syncB = HabitDaySync(engineB, HabitDayApplier(habitsB));

    await habitsA.addProgress('h1', today, 30, chime: false);
    final first = await syncA.captureChanged();
    await engineB.accept(first.single);
    expect(habitsB.byId('h1')!.completions[today.dayKey]!.count, 30);

    await habitsB.addProgress('h1', today, 20, chime: false);
    final second = await syncB.captureChanged();
    await engineA.accept(second.single);
    expect(habitsA.byId('h1')!.completions[today.dayKey]!.count, 50);

    await habitsA.setProgress('h1', today, 5);
    final correction = await syncA.captureChanged();
    await engineB.accept(correction.single);
    expect(habitsB.byId('h1')!.completions[today.dayKey]!.count, 5);
  });

  test(
    'blocked-app additions and removals travel in both directions',
    () async {
      final syncA = FocusGateSync(engineA);
      final syncB = FocusGateSync(engineB);

      await syncA.setBlocked('com.instagram.android');
      final add = engineA.store.outbox();
      await engineB.accept(add.single);
      expect(rulesB.blocked, ['com.instagram.android']);

      await syncB.remove('com.instagram.android');
      final removal = engineB.store.outbox().single;
      expect(removal.isTombstone, isTrue);
      await engineA.accept(removal);
      expect(rulesA.blocked, isEmpty);
    },
  );

  test('removing one blocked app keeps the others', () async {
    final syncA = FocusGateSync(engineA);
    await syncA.setBlocked('app.one');
    await syncA.setBlocked('app.two');
    final ops = engineA.store.outbox();
    for (final op in ops) {
      await engineB.accept(op);
    }
    expect(rulesB.blocked, ['app.one', 'app.two']);

    await FocusGateSync(engineB).remove('app.one');
    await engineA.accept(engineB.store.outbox().single);

    expect(rulesA.blocked, ['app.two']);
  });

  test('a queued change syncs when the transport is used later', () async {
    const pairingId = 'pair-1';
    await _pair(storeA, pairingId, 'device-b');
    await _pair(storeB, pairingId, 'device-a');
    final codecs = await _codecs(pairingId);
    final (transportA, transportB) = LoopbackTransport.pair();
    await seedHabit();

    await habitsA.toggle('h1', AppClock.today());
    await HabitDaySync(
      engineA,
      HabitDayApplier(habitsA),
    ).captureChanged();
    expect(engineA.store.outbox(), hasLength(1));

    final sent = await engineA.pump(
      transport: transportA,
      codec: codecs.a,
      pairingId: pairingId,
    );
    expect(sent.sent, 1);
    expect(engineA.store.outbox(), isEmpty);

    final received = await engineB.pump(
      transport: transportB,
      codec: codecs.b,
      pairingId: pairingId,
    );
    expect(received.applied, 1);
    expect(habitsB.byId('h1')!.isCompletedOn(AppClock.today()), isTrue);
  });

  test('a revoked pairing stops sending', () async {
    const pairingId = 'pair-2';
    await _pair(storeA, pairingId, 'device-b');
    await storeA.savePairing(
      storeA.pairing(pairingId)!.copyWith(revoked: true),
    );
    await _pair(storeB, pairingId, 'device-a');
    final codecs = await _codecs(pairingId);
    final (transportA, transportB) = LoopbackTransport.pair();

    await seedHabit();
    await habitsA.toggle('h1', AppClock.today());
    await HabitDaySync(
      engineA,
      HabitDayApplier(habitsA),
    ).captureChanged();
    final result = await engineA.pump(
      transport: transportA,
      codec: codecs.a,
      pairingId: pairingId,
    );

    expect(result.sent, 0);
    expect(await transportB.receive(), isEmpty);
  });

  test('the status controller syncs, pauses, resumes and revokes', () async {
    const pairingId = 'pair-5';
    await _pair(storeA, pairingId, 'device-b');
    await _pair(storeB, pairingId, 'device-a');
    final codecs = await _codecs(pairingId);
    final (transportA, _) = LoopbackTransport.pair();
    final controller = SyncController(
      engine: engineA,
      transport: transportA,
      codec: codecs.a,
      pairingId: pairingId,
    );
    addTearDown(controller.dispose);
    await seedHabit();
    await habitsA.toggle('h1', AppClock.today());
    await HabitDaySync(
      engineA,
      HabitDayApplier(habitsA),
    ).captureChanged();

    expect(controller.status.active, isTrue);
    expect((await controller.syncNow()).sent, 1);

    await controller.pause();
    expect(controller.status.active, isFalse);
    await controller.resume();
    expect(controller.status.active, isTrue);

    await controller.revoke();
    expect(controller.status.active, isFalse);
  });

  test('a hostile operation does not crash the pump', () async {
    const pairingId = 'pair-4';
    await _pair(storeA, pairingId, 'device-b');
    await _pair(storeB, pairingId, 'device-a');
    final codecs = await _codecs(pairingId);
    final (transportA, transportB) = LoopbackTransport.pair();
    await seedHabit();
    await habitsA.toggle('h1', AppClock.today());
    await HabitDaySync(
      engineA,
      HabitDayApplier(habitsA),
    ).captureChanged();
    engineB.register(_ThrowingApplier());

    await engineA.pump(
      transport: transportA,
      codec: codecs.a,
      pairingId: pairingId,
    );
    final result = await engineB.pump(
      transport: transportB,
      codec: codecs.b,
      pairingId: pairingId,
    );

    expect(result.failed, 1);
    expect(result.applied, 0);
  });

  test('a tampered envelope is rejected', () async {
    const pairingId = 'pair-3';
    final codecs = await _codecs(pairingId);
    final op = SyncOperation(
      id: 'op-1',
      deviceId: 'device-a',
      seq: 1,
      entity: SyncEntity.habitDay,
      entityId: 'h1|01-01-2026',
      kind: SyncKind.put,
      baseRevision: 0,
      revision: 1,
      createdAt: DateTime.utc(2026, 1, 1),
      payload: const {'count': 1},
    );
    final envelope = await codecs.a.seal(op);
    final tampered = SyncEnvelope(
      pairingId: envelope.pairingId,
      senderDeviceId: envelope.senderDeviceId,
      messageId: envelope.messageId,
      seq: envelope.seq,
      createdAt: envelope.createdAt,
      nonce: envelope.nonce,
      ciphertext: [...envelope.ciphertext]..[0] ^= 1,
      mac: envelope.mac,
    );

    await expectLater(
      codecs.b.open(tampered),
      throwsA(isA<SyncCryptoException>()),
    );
  });
}

class _ThrowingApplier implements SyncApplier {
  @override
  SyncEntity get entity => SyncEntity.habitDay;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async => null;

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    throw StateError('hostile payload');
  }
}
