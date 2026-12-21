import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:streak/core/database/local_store.dart';
import 'package:streak/features/habits/state/habits_controller.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/integration_ledger.dart';
import 'package:streak/features/integrations/data/integration_link.dart';
import 'package:streak/features/integrations/data/integration_store.dart';
import 'package:streak/features/integrations/services/external_event_sync.dart';
import 'package:streak/features/integrations/services/gymmane_import.dart';
import 'package:streak/features/integrations/state/integrations_controller.dart';
import 'package:streak/features/sync/data/sync_merge.dart';
import 'package:streak/features/sync/data/sync_store.dart';
import 'package:streak/features/sync/services/sync_engine.dart';

import 'support/app_harness.dart';

const _csv =
    'date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,'
    'distance_km,duration_s,set_type,rpe,rir,note\n'
    '2026-03-01,Squat,quads,1,5,100,500,120,,,normal,,\n';

void main() {
  useEmptyStore();

  late SyncStore storeA;
  late SyncStore storeB;
  late SyncEngine engineA;
  late SyncEngine engineB;
  late ExternalEventSync pipelineA;

  setUp(() async {
    storeA = await SyncStore.open(name: 'sync_ext_a');
    storeB = await SyncStore.open(name: 'sync_ext_b');
    engineA = SyncEngine(deviceId: 'device-a', store: storeA)
      ..register(const ExternalEventSyncApplier());
    engineB = SyncEngine(deviceId: 'device-b', store: storeB)
      ..register(const ExternalEventSyncApplier());
    pipelineA = ExternalEventSync(engineA);
  });

  test('a locally imported event is published once', () async {
    final event = GymManeImport.parseCsvText(_csv).events.single;
    await IntegrationStore.saveEvent(
      StoredEvent(event: event, importedAt: DateTime.now().toUtc()),
    );

    final ops = await pipelineA.publish([event]);
    await engineB.accept(ops.single);
    await engineB.accept(ops.single);

    expect(ops, hasLength(1));
    expect(IntegrationStore.storedEvents(), hasLength(1));
  });

  test('a synced event is accepted once and replayed safely', () async {
    final event = GymManeImport.parseCsvText(_csv).events.single;
    final ops = await pipelineA.publish([event]);
    final op = ops.single;

    final first = await engineB.accept(op);
    final second = await engineB.accept(op);

    expect(first.changed, isTrue);
    expect(second.action, SyncMergeAction.duplicate);
    expect(IntegrationStore.storedEvents(), hasLength(1));
  });

  test('publishing a converged event produces no echo operation', () async {
    final event = GymManeImport.parseCsvText(_csv).events.single;
    final first = await pipelineA.publish([event]);
    await storeA.removeOperation(first.single.id);
    await engineB.accept(first.single);

    final echo = await pipelineA.publish([event]);

    expect(echo, isEmpty);
    expect(storeA.outbox(), isEmpty);
  });

  test('a file import after sync reports the event as a duplicate', () async {
    final event = GymManeImport.parseCsvText(_csv).events.single;
    final op = (await pipelineA.publish([event])).single;
    await engineB.accept(op);
    final controller = IntegrationsController();
    addTearDown(controller.dispose);

    final report = await controller.importGymMane(utf8.encode(_csv));

    expect(report.added, 0);
    expect(report.duplicates, 1);
    expect(IntegrationStore.storedEvents(), hasLength(1));
  });

  test('a synced event feeds the linked habit through reconcile', () async {
    await LocalStore.writeHabit(testHabit(id: 'h1', name: 'Workout'));
    final habits = HabitsController();
    addTearDown(habits.dispose);
    final controller = IntegrationsController();
    addTearDown(controller.dispose);
    await controller.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
      ),
    );
    final event = GymManeImport.parseCsvText(_csv).events.single;
    final op = (await pipelineA.publish([event])).single;
    await engineB.accept(op);

    final reconciled = await controller.reconcile(habits);

    expect(reconciled.applied, 1);
    expect(
      habits.byId('h1')!.completions.containsKey('01-03-2026'),
      isTrue,
    );
  });
}
