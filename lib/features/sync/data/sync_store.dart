import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:streak/features/sync/data/sync_models.dart';

/// Device-local sync bookkeeping: outbox, seen operation ids, per-record
/// revisions, conflicts, pairing metadata and cursors.
///
/// It is deliberately not part of Streak's backup payload. Pairing private
/// keys live in the platform key store, so restoring metadata alone would be
/// useless and misleading.
class SyncStore {
  SyncStore(this._box);

  static const boxName = 'sync';
  static const _opPrefix = 'op:';
  static const _seenPrefix = 'seen:';
  static const _recordPrefix = 'record:';
  static const _conflictPrefix = 'conflict:';
  static const _pairingPrefix = 'pairing:';
  static const _cursorPrefix = 'cursor:';
  static const _sequenceKey = 'meta:sequence';

  final Box _box;

  static Future<SyncStore> open({String name = boxName}) async =>
      SyncStore(await Hive.openBox(name));

  Box get _open {
    if (!_box.isOpen) throw StateError('SyncStore box is closed');
    return _box;
  }

  bool get isOpen => _box.isOpen;

  int nextSequence() {
    final next = ((_open.get(_sequenceKey) ?? 0) as num).toInt() + 1;
    _open.put(_sequenceKey, next);
    return next;
  }

  Future<void> saveOperation(SyncOperation op) =>
      _open.put('$_opPrefix${op.id}', op.toMap());

  List<SyncOperation> outbox() {
    final ops = <SyncOperation>[];
    for (final key in _open.keys) {
      if (key is! String || !key.startsWith(_opPrefix)) continue;
      final raw = _open.get(key);
      if (raw is Map) {
        ops.add(SyncOperation.fromMap(Map<String, dynamic>.from(raw)));
      }
    }
    ops.sort((a, b) {
      final bySeq = a.seq.compareTo(b.seq);
      return bySeq != 0 ? bySeq : a.id.compareTo(b.id);
    });
    return ops;
  }

  Future<void> removeOperation(String id) => _open.delete('$_opPrefix$id');

  Set<String> seenOpIds() => {
    for (final key in _open.keys)
      if (key is String && key.startsWith(_seenPrefix))
        key.substring(_seenPrefix.length),
  };

  Future<void> markSeen(String opId) => _open.put('$_seenPrefix$opId', 1);

  SyncRecordState? record(SyncEntity entity, String entityId) {
    final raw = _open.get('$_recordPrefix${entity.id}:$entityId');
    if (raw is! Map) return null;
    try {
      return SyncRecordState.fromMap(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveRecord(SyncRecordState state) =>
      _open.put('$_recordPrefix${state.key}', state.toMap());

  List<SyncRecordState> records() {
    final result = <SyncRecordState>[];
    for (final key in _open.keys) {
      if (key is! String || !key.startsWith(_recordPrefix)) continue;
      final raw = _open.get(key);
      if (raw is Map) {
        try {
          result.add(SyncRecordState.fromMap(Map<String, dynamic>.from(raw)));
        } catch (_) {
          continue;
        }
      }
    }
    return result;
  }

  List<SyncConflict> conflicts() {
    final result = <SyncConflict>[];
    for (final key in _open.keys) {
      if (key is! String || !key.startsWith(_conflictPrefix)) continue;
      final raw = _open.get(key);
      if (raw is Map) {
        result.add(SyncConflict.fromMap(Map<String, dynamic>.from(raw)));
      }
    }
    return result;
  }

  Future<void> saveConflict(SyncConflict conflict) =>
      _open.put('$_conflictPrefix${conflict.id}', conflict.toMap());

  Future<void> resolveConflict(String id) async {
    final raw = _open.get('$_conflictPrefix$id');
    if (raw is! Map) return;
    final conflict = SyncConflict.fromMap(Map<String, dynamic>.from(raw));
    await saveConflict(
      SyncConflict(
        local: conflict.local,
        incoming: conflict.incoming,
        createdAt: conflict.createdAt,
        resolved: true,
      ),
    );
  }

  SyncPairing? pairing(String id) {
    final raw = _open.get('$_pairingPrefix$id');
    if (raw is! Map) return null;
    try {
      return SyncPairing.fromMap(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  List<SyncPairing> pairings() {
    final result = <SyncPairing>[];
    for (final key in _open.keys) {
      if (key is! String || !key.startsWith(_pairingPrefix)) continue;
      final raw = _open.get(key);
      if (raw is Map) {
        result.add(SyncPairing.fromMap(Map<String, dynamic>.from(raw)));
      }
    }
    return result;
  }

  Future<void> savePairing(SyncPairing pairing) =>
      _open.put('$_pairingPrefix${pairing.id}', pairing.toMap());

  Future<void> removePairing(String id) => _open.delete('$_pairingPrefix$id');

  int cursor(String peerDeviceId) =>
      ((_open.get('$_cursorPrefix$peerDeviceId') ?? 0) as num).toInt();

  Future<void> setCursor(String peerDeviceId, int seq) =>
      _open.put('$_cursorPrefix$peerDeviceId', seq);

  Future<void> clear() => _open.clear();
}
