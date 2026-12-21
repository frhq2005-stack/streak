import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/integration_ledger.dart';
import 'package:streak/features/integrations/data/integration_store.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/services/sync_engine.dart';

/// Moves external events between devices using the existing integration
/// ledger. Applying an event never changes its reconciliation status, so a
/// remote event cannot undo a local manual correction; the per-device
/// reconcile step still backs off when the person edited the day.
class ExternalEventSyncApplier implements SyncApplier {
  const ExternalEventSyncApplier();

  @override
  SyncEntity get entity => SyncEntity.externalEvent;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async =>
      IntegrationStore.storedEvent(entityId)?.event.toMap();

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      await IntegrationStore.removeEvent(entityId);
      return;
    }
    if (IntegrationStore.hasEvent(entityId)) return;
    await IntegrationStore.saveEvent(
      StoredEvent(
        event: ExternalEvent.fromMap(payload),
        importedAt: DateTime.now().toUtc(),
      ),
    );
  }
}

class ExternalEventSync {
  const ExternalEventSync(this.engine);

  final SyncEngine engine;

  Future<List<SyncOperation>> publish(Iterable<ExternalEvent> events) async {
    final operations = <SyncOperation>[];
    for (final event in events) {
      final op = await engine.capture(
        SyncEntity.externalEvent,
        event.idempotencyKey,
        payload: event.toMap(),
      );
      if (op != null) operations.add(op);
    }
    return operations;
  }
}
