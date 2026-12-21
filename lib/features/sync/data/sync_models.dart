import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Every kind of record the sync allowlist knows about.
///
/// Adding an entity here is a deliberate scope decision: the scope matrix in
/// docs/integrations/sync.md must be updated in the same change.
enum SyncEntity {
  habit,
  habitDay,
  note,
  category,
  todo,
  todoTag,
  focusSession,
  focusGateItem,
  integrationLink,
  externalEvent,
}

extension SyncEntityInfo on SyncEntity {
  String get id => switch (this) {
    SyncEntity.habit => 'habit',
    SyncEntity.habitDay => 'habitDay',
    SyncEntity.note => 'note',
    SyncEntity.category => 'category',
    SyncEntity.todo => 'todo',
    SyncEntity.todoTag => 'todoTag',
    SyncEntity.focusSession => 'focusSession',
    SyncEntity.focusGateItem => 'focusGateItem',
    SyncEntity.integrationLink => 'integrationLink',
    SyncEntity.externalEvent => 'externalEvent',
  };
}

SyncEntity? syncEntityFromId(String id) {
  for (final entity in SyncEntity.values) {
    if (entity.id == id) return entity;
  }
  return null;
}

enum SyncKind { put, delete }

extension SyncKindInfo on SyncKind {
  String get id => name;
}

SyncKind syncKindFromId(String id) => SyncKind.values.firstWhere(
  (kind) => kind.id == id,
  orElse: () => SyncKind.put,
);

enum SyncOrigin { local, remote, external }

extension SyncOriginInfo on SyncOrigin {
  String get id => name;
}

SyncOrigin syncOriginFromId(String id) => SyncOrigin.values.firstWhere(
  (origin) => origin.id == id,
  orElse: () => SyncOrigin.local,
);

/// One immutable operation. Payloads are habit data, never credentials.
class SyncOperation {
  const SyncOperation({
    required this.id,
    required this.deviceId,
    required this.seq,
    required this.entity,
    required this.entityId,
    required this.kind,
    required this.baseRevision,
    required this.revision,
    required this.createdAt,
    this.base,
    this.payload,
    this.origin = SyncOrigin.local,
  });

  final String id;
  final String deviceId;
  final int seq;
  final SyncEntity entity;
  final String entityId;
  final SyncKind kind;

  /// The revision the author saw.
  final int baseRevision;

  /// The revision the author produced (base + 1, or a Lamport bump).
  final int revision;
  final DateTime createdAt;

  /// The record as the author saw it, for a three-way merge.
  final Map<String, dynamic>? base;

  /// The new record, or null for a tombstone.
  final Map<String, dynamic>? payload;
  final SyncOrigin origin;

  String get recordKey => '${entity.id}:$entityId';

  bool get isTombstone => kind == SyncKind.delete;

  String get payloadHash => hashPayload(payload);

  Map<String, dynamic> toMap() => {
    'id': id,
    'deviceId': deviceId,
    'seq': seq,
    'entity': entity.id,
    'entityId': entityId,
    'kind': kind.id,
    'baseRevision': baseRevision,
    'revision': revision,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (base != null) 'base': base,
    if (payload != null) 'payload': payload,
    'origin': origin.id,
  };

  factory SyncOperation.fromMap(Map<String, dynamic> map) => SyncOperation(
    id: (map['id'] ?? '') as String,
    deviceId: (map['deviceId'] ?? '') as String,
    seq: ((map['seq'] ?? 0) as num).toInt(),
    entity:
        syncEntityFromId((map['entity'] ?? '') as String) ?? SyncEntity.habit,
    entityId: (map['entityId'] ?? '') as String,
    kind: syncKindFromId((map['kind'] ?? '') as String),
    baseRevision: ((map['baseRevision'] ?? 0) as num).toInt(),
    revision: ((map['revision'] ?? 1) as num).toInt(),
    createdAt:
        DateTime.tryParse((map['createdAt'] ?? '') as String)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    base: map['base'] is Map
        ? Map<String, dynamic>.from(map['base'] as Map)
        : null,
    payload: map['payload'] is Map
        ? Map<String, dynamic>.from(map['payload'] as Map)
        : null,
    origin: syncOriginFromId((map['origin'] ?? '') as String),
  );

  @override
  String toString() =>
      'SyncOperation($id, $deviceId#$seq, ${entity.id}/$entityId, '
      '${kind.id}, $baseRevision->$revision)';
}

/// The merge tuple. Larger wins a same-field conflict.
int compareOperationOrder(SyncOperation a, SyncOperation b) {
  final byRevision = a.revision.compareTo(b.revision);
  if (byRevision != 0) return byRevision;
  final byTime = a.createdAt.compareTo(b.createdAt);
  if (byTime != 0) return byTime;
  final byDevice = a.deviceId.compareTo(b.deviceId);
  if (byDevice != 0) return byDevice;
  return a.id.compareTo(b.id);
}

/// What a device knows about one record after applying operations.
class SyncRecordState {
  const SyncRecordState({
    required this.entity,
    required this.entityId,
    required this.revision,
    required this.lastOpId,
    required this.tombstone,
    required this.snapshotHash,
    required this.updatedAt,
    required this.deviceId,
  });

  final SyncEntity entity;
  final String entityId;
  final int revision;
  final String lastOpId;
  final bool tombstone;
  final String snapshotHash;
  final DateTime updatedAt;
  final String deviceId;

  String get key => '${entity.id}:$entityId';

  SyncRecordState copyWith({
    int? revision,
    String? lastOpId,
    bool? tombstone,
    String? snapshotHash,
    DateTime? updatedAt,
    String? deviceId,
  }) => SyncRecordState(
    entity: entity,
    entityId: entityId,
    revision: revision ?? this.revision,
    lastOpId: lastOpId ?? this.lastOpId,
    tombstone: tombstone ?? this.tombstone,
    snapshotHash: snapshotHash ?? this.snapshotHash,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );

  Map<String, dynamic> toMap() => {
    'entity': entity.id,
    'entityId': entityId,
    'revision': revision,
    'lastOpId': lastOpId,
    'tombstone': tombstone,
    'snapshotHash': snapshotHash,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deviceId': deviceId,
  };

  factory SyncRecordState.fromMap(Map<String, dynamic> map) => SyncRecordState(
    entity:
        syncEntityFromId((map['entity'] ?? '') as String) ?? SyncEntity.habit,
    entityId: (map['entityId'] ?? '') as String,
    revision: ((map['revision'] ?? 0) as num).toInt(),
    lastOpId: (map['lastOpId'] ?? '') as String,
    tombstone: map['tombstone'] == true,
    snapshotHash: (map['snapshotHash'] ?? '') as String,
    updatedAt:
        DateTime.tryParse((map['updatedAt'] ?? '') as String)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    deviceId: (map['deviceId'] ?? '') as String,
  );
}

/// A losing operation kept for the person to inspect. Nothing is discarded
/// silently.
class SyncConflict {
  const SyncConflict({
    required this.local,
    required this.incoming,
    required this.createdAt,
    this.resolved = false,
  });

  final SyncOperation local;
  final SyncOperation incoming;
  final DateTime createdAt;
  final bool resolved;

  String get id => incoming.id;

  Map<String, dynamic> toMap() => {
    'local': local.toMap(),
    'incoming': incoming.toMap(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (resolved) 'resolved': true,
  };

  factory SyncConflict.fromMap(Map<String, dynamic> map) => SyncConflict(
    local: SyncOperation.fromMap(
      Map<String, dynamic>.from((map['local'] as Map?) ?? const {}),
    ),
    incoming: SyncOperation.fromMap(
      Map<String, dynamic>.from((map['incoming'] as Map?) ?? const {}),
    ),
    createdAt:
        DateTime.tryParse((map['createdAt'] ?? '') as String)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    resolved: map['resolved'] == true,
  );
}

/// A paired device. Contains no keys or secrets.
class SyncPairing {
  const SyncPairing({
    required this.id,
    required this.peerDeviceId,
    required this.peerName,
    required this.createdAt,
    this.lastSyncAt,
    this.revoked = false,
    this.paused = false,
  });

  final String id;
  final String peerDeviceId;
  final String peerName;
  final DateTime createdAt;
  final DateTime? lastSyncAt;
  final bool revoked;
  final bool paused;

  SyncPairing copyWith({
    DateTime? lastSyncAt,
    bool? revoked,
    bool? paused,
  }) => SyncPairing(
    id: id,
    peerDeviceId: peerDeviceId,
    peerName: peerName,
    createdAt: createdAt,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    revoked: revoked ?? this.revoked,
    paused: paused ?? this.paused,
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'peerDeviceId': peerDeviceId,
    'peerName': peerName,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (lastSyncAt != null) 'lastSyncAt': lastSyncAt!.toUtc().toIso8601String(),
    if (revoked) 'revoked': true,
    if (paused) 'paused': true,
  };

  factory SyncPairing.fromMap(Map<String, dynamic> map) => SyncPairing(
    id: (map['id'] ?? '') as String,
    peerDeviceId: (map['peerDeviceId'] ?? '') as String,
    peerName: (map['peerName'] ?? '') as String,
    createdAt:
        DateTime.tryParse((map['createdAt'] ?? '') as String)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    lastSyncAt: DateTime.tryParse((map['lastSyncAt'] ?? '') as String)?.toUtc(),
    revoked: map['revoked'] == true,
    paused: map['paused'] == true,
  );
}

/// The encrypted wire format. The transport sees only ids, sizes and timing.
class SyncEnvelope {
  const SyncEnvelope({
    required this.pairingId,
    required this.senderDeviceId,
    required this.messageId,
    required this.seq,
    required this.createdAt,
    required this.nonce,
    required this.ciphertext,
    required this.mac,
  });

  final String pairingId;
  final String senderDeviceId;
  final String messageId;
  final int seq;
  final DateTime createdAt;
  final List<int> nonce;
  final List<int> ciphertext;
  final List<int> mac;

  Map<String, dynamic> toMap() => {
    'v': 1,
    'pairingId': pairingId,
    'sender': senderDeviceId,
    'messageId': messageId,
    'seq': seq,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'nonce': base64Encode(nonce),
    'ciphertext': base64Encode(ciphertext),
    'mac': base64Encode(mac),
  };

  String toJson() => jsonEncode(toMap());

  factory SyncEnvelope.fromMap(Map<String, dynamic> map) => SyncEnvelope(
    pairingId: (map['pairingId'] ?? '') as String,
    senderDeviceId: (map['sender'] ?? '') as String,
    messageId: (map['messageId'] ?? '') as String,
    seq: ((map['seq'] ?? 0) as num).toInt(),
    createdAt:
        DateTime.tryParse((map['createdAt'] ?? '') as String)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    nonce: _bytes(map['nonce']),
    ciphertext: _bytes(map['ciphertext']),
    mac: _bytes(map['mac']),
  );

  factory SyncEnvelope.fromJson(String raw) =>
      SyncEnvelope.fromMap(Map<String, dynamic>.from(jsonDecode(raw) as Map));

  static List<int> _bytes(Object? raw) =>
      raw is String ? base64Decode(raw) : const [];

  @override
  String toString() =>
      'SyncEnvelope(${_short(pairingId)}, from ${_short(senderDeviceId)}, '
      'seq $seq, ${ciphertext.length} bytes)';

  static String _short(String value) =>
      value.length <= 8 ? value : value.substring(0, 8);
}

String hashPayload(Map<String, dynamic>? payload) => sha256
    .convert(utf8.encode(payload == null ? 'null' : jsonEncode(payload)))
    .toString();

/// The allowlist and the explicit deny list. No settings are synchronized in
/// v1; this filter exists so future settings sync starts from a safe set.
class SyncScope {
  const SyncScope._();

  static const syncedEntities = {
    SyncEntity.habit,
    SyncEntity.habitDay,
    SyncEntity.note,
    SyncEntity.category,
    SyncEntity.todo,
    SyncEntity.todoTag,
    SyncEntity.focusSession,
    SyncEntity.focusGateItem,
    SyncEntity.integrationLink,
    SyncEntity.externalEvent,
  };

  static const neverSyncSettingKeys = {
    'appLock',
    'appLockMode',
    'appLockDelay',
    'appLockPin',
    'appLockPinSalt',
    'appLockPinLength',
    'appLockRecovery',
    'appLockMisses',
    'appLockStrikes',
    'appLockBlockedUntil',
    'deviceId',
    'autoBackupFolder',
    'folderSeenAt',
    'folderSeenBy',
    'syncPairing',
    'syncKeys',
    'syncFolder',
    'syncEnabled',
    'syncDeviceId',
    'integrationTokens',
    'githubToken',
    'chessComToken',
  };

  static bool allows(SyncEntity entity) => syncedEntities.contains(entity);

  static bool isSecretKey(String key) {
    if (neverSyncSettingKeys.contains(key)) return true;
    final lower = key.toLowerCase();
    return lower.contains('token') ||
        lower.contains('secret') ||
        lower.contains('password') ||
        lower.contains('privatekey') ||
        lower.contains('recovery') ||
        lower.contains('cookie') ||
        lower.contains('credential') ||
        lower.contains('apikey') ||
        lower.contains('api_key');
  }

  static Map<String, dynamic> filterSettings(Map<String, dynamic> settings) => {
    for (final entry in settings.entries)
      if (!isSecretKey(entry.key)) entry.key: entry.value,
  };
}
