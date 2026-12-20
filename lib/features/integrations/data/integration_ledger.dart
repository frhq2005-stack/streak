import 'external_event.dart';

enum EventStatus { pending, applied, skipped }

extension EventStatusInfo on EventStatus {
  String get id => name;

  bool get isSettled => this != EventStatus.pending;
}

EventStatus eventStatusFromId(String id) => EventStatus.values.firstWhere(
  (status) => status.id == id,
  orElse: () => EventStatus.pending,
);

/// An imported event plus what happened when Streak tried to count it.
class StoredEvent {
  const StoredEvent({
    required this.event,
    this.status = EventStatus.pending,
    this.reason = '',
    this.habitId = '',
    this.dayKey = '',
    this.amount = 0,
    this.importedAt,
    this.updatedAt,
  });

  final ExternalEvent event;
  final EventStatus status;

  /// A short code, translated by the page, never a sentence.
  final String reason;
  final String habitId;
  final String dayKey;
  final double amount;
  final DateTime? importedAt;
  final DateTime? updatedAt;

  String get key => event.idempotencyKey;

  StoredEvent copyWith({
    EventStatus? status,
    String? reason,
    String? habitId,
    String? dayKey,
    double? amount,
    DateTime? importedAt,
    DateTime? updatedAt,
  }) => StoredEvent(
    event: event,
    status: status ?? this.status,
    reason: reason ?? this.reason,
    habitId: habitId ?? this.habitId,
    dayKey: dayKey ?? this.dayKey,
    amount: amount ?? this.amount,
    importedAt: importedAt ?? this.importedAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toMap() => {
    'event': event.toMap(),
    'status': status.id,
    if (reason.isNotEmpty) 'reason': reason,
    if (habitId.isNotEmpty) 'habitId': habitId,
    if (dayKey.isNotEmpty) 'dayKey': dayKey,
    if (amount != 0) 'amount': amount,
    if (importedAt != null) 'importedAt': importedAt!.toUtc().toIso8601String(),
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
  };

  factory StoredEvent.fromMap(Map<String, dynamic> map) => StoredEvent(
    event: ExternalEvent.fromMap(
      Map<String, dynamic>.from((map['event'] as Map?) ?? const {}),
    ),
    status: eventStatusFromId((map['status'] ?? '') as String),
    reason: (map['reason'] ?? '') as String,
    habitId: (map['habitId'] ?? '') as String,
    dayKey: (map['dayKey'] ?? '') as String,
    amount: ((map['amount'] ?? 0) as num).toDouble(),
    importedAt: DateTime.tryParse((map['importedAt'] ?? '') as String),
    updatedAt: DateTime.tryParse((map['updatedAt'] ?? '') as String),
  );
}

/// The last completion Streak itself wrote to a habit-day for one source.
///
/// Before writing again, the day is compared with this snapshot: a different
/// value means the person edited it by hand, and the import must back off.
class AppliedDay {
  const AppliedDay({
    required this.source,
    required this.habitId,
    required this.dayKey,
    required this.completion,
    this.amount = 0,
    this.eventKeys = const [],
    this.updatedAt,
  });

  final IntegrationSource source;
  final String habitId;
  final String dayKey;
  final Map<String, dynamic> completion;
  final double amount;
  final List<String> eventKeys;
  final DateTime? updatedAt;

  String get key => '${source.id}:$habitId:$dayKey';

  AppliedDay copyWith({
    Map<String, dynamic>? completion,
    double? amount,
    List<String>? eventKeys,
    DateTime? updatedAt,
  }) => AppliedDay(
    source: source,
    habitId: habitId,
    dayKey: dayKey,
    completion: completion ?? this.completion,
    amount: amount ?? this.amount,
    eventKeys: eventKeys ?? this.eventKeys,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toMap() => {
    'source': source.id,
    'habitId': habitId,
    'dayKey': dayKey,
    'completion': completion,
    if (amount != 0) 'amount': amount,
    if (eventKeys.isNotEmpty) 'eventKeys': eventKeys,
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
  };

  factory AppliedDay.fromMap(Map<String, dynamic> map) => AppliedDay(
    source:
        integrationSourceFromId((map['source'] ?? '') as String) ??
        IntegrationSource.gymMane,
    habitId: (map['habitId'] ?? '') as String,
    dayKey: (map['dayKey'] ?? '') as String,
    completion: Map<String, dynamic>.from(
      (map['completion'] as Map?) ?? const {},
    ),
    amount: ((map['amount'] ?? 0) as num).toDouble(),
    eventKeys: [
      for (final key in (map['eventKeys'] as List?) ?? const []) '$key',
    ],
    updatedAt: DateTime.tryParse((map['updatedAt'] ?? '') as String),
  );
}
