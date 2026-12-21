import 'package:flutter/foundation.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/services/sync_crypto.dart';
import 'package:streak/features/sync/services/sync_engine.dart';
import 'package:streak/features/sync/services/sync_transport.dart';

class SyncStatus {
  const SyncStatus({
    this.pairing,
    this.pending = 0,
    this.conflicts = 0,
    this.lastError,
  });

  final SyncPairing? pairing;
  final int pending;
  final int conflicts;
  final String? lastError;

  bool get configured => pairing != null;

  bool get active => pairing != null && !pairing!.revoked && !pairing!.paused;
}

/// Headless status and controls for one pairing. The UI can be built on top
/// without learning the store or the transport.
class SyncController extends ChangeNotifier {
  SyncController({
    required this.engine,
    required this.transport,
    required this.codec,
    required this.pairingId,
  });

  final SyncEngine engine;
  final SyncTransport transport;
  final SyncEnvelopeCodec codec;
  final String pairingId;

  String? _lastError;

  SyncStatus get status => SyncStatus(
    pairing: engine.store.pairing(pairingId),
    pending: engine.store.outbox().length,
    conflicts: engine.store
        .conflicts()
        .where((conflict) => !conflict.resolved)
        .length,
    lastError: _lastError,
  );

  /// Runs one pump. A transport failure becomes a status error instead of an
  /// exception with a payload in its message.
  Future<SyncPumpResult> syncNow() async {
    try {
      final result = await engine.pump(
        transport: transport,
        codec: codec,
        pairingId: pairingId,
      );
      _lastError = result.ok ? null : 'some_messages_failed';
      notifyListeners();
      return result;
    } catch (_) {
      _lastError = 'transport_unavailable';
      notifyListeners();
      return const SyncPumpResult(failed: 1);
    }
  }

  Future<void> pause() => _setPaused(true);

  Future<void> resume() => _setPaused(false);

  Future<void> revoke() async {
    await engine.revoke(pairingId);
    notifyListeners();
  }

  Future<void> _setPaused(bool paused) async {
    final pairing = engine.store.pairing(pairingId);
    if (pairing == null) return;
    await engine.store.savePairing(pairing.copyWith(paused: paused));
    notifyListeners();
  }
}
