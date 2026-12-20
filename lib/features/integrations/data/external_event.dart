import 'package:streak/core/extensions/date_extensions.dart';

/// The outside app or service an event came from.
enum IntegrationSource { gymMane, chessCom, gitHub }

extension IntegrationSourceInfo on IntegrationSource {
  String get id => switch (this) {
    IntegrationSource.gymMane => 'gymmane',
    IntegrationSource.chessCom => 'chesscom',
    IntegrationSource.gitHub => 'github',
  };
}

IntegrationSource? integrationSourceFromId(String id) {
  for (final source in IntegrationSource.values) {
    if (source.id == id) return source;
  }
  return null;
}

/// A number an imported event can add to a habit.
enum IntegrationMetric { volumeKg, sets, minutes, games, contributions }

extension IntegrationMetricInfo on IntegrationMetric {
  String get id => switch (this) {
    IntegrationMetric.volumeKg => 'volumeKg',
    IntegrationMetric.sets => 'sets',
    IntegrationMetric.minutes => 'minutes',
    IntegrationMetric.games => 'games',
    IntegrationMetric.contributions => 'contributions',
  };
}

IntegrationMetric? integrationMetricFromId(String id) {
  for (final metric in IntegrationMetric.values) {
    if (metric.id == id) return metric;
  }
  return null;
}

/// One thing that happened outside Streak, in a shape every source can share.
///
/// [externalId] must be stable for the same real-world event, so importing the
/// same export twice never counts it twice. [occurredAt] is the UTC instant and
/// [utcOffsetMinutes] is the source's offset at that instant, kept separately so
/// the event lands on the day the person actually lived, not on the server's.
class ExternalEvent {
  const ExternalEvent({
    required this.source,
    required this.externalId,
    required this.occurredAt,
    this.utcOffsetMinutes = 0,
    this.kind = '',
    this.metrics = const {},
  }) : assert(externalId != '');

  final IntegrationSource source;
  final String externalId;
  final DateTime occurredAt;
  final int utcOffsetMinutes;
  final String kind;
  final Map<String, double> metrics;

  String get idempotencyKey => '${source.id}:$externalId';

  DateTime get localTime =>
      occurredAt.toUtc().add(Duration(minutes: utcOffsetMinutes));

  /// The day this event belongs to in the person's own timezone, honouring the
  /// app's configurable day cutoff.
  String localDayKey({int cutoffHour = 0}) =>
      localTime.subtract(Duration(hours: cutoffHour)).dayKey;

  double metric(IntegrationMetric metric) => metrics[metric.id] ?? 0;

  ExternalEvent copyWith({
    IntegrationSource? source,
    String? externalId,
    DateTime? occurredAt,
    int? utcOffsetMinutes,
    String? kind,
    Map<String, double>? metrics,
  }) => ExternalEvent(
    source: source ?? this.source,
    externalId: externalId ?? this.externalId,
    occurredAt: occurredAt ?? this.occurredAt,
    utcOffsetMinutes: utcOffsetMinutes ?? this.utcOffsetMinutes,
    kind: kind ?? this.kind,
    metrics: metrics ?? this.metrics,
  );

  Map<String, dynamic> toMap() => {
    'source': source.id,
    'externalId': externalId,
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'utcOffsetMinutes': utcOffsetMinutes,
    if (kind.isNotEmpty) 'kind': kind,
    if (metrics.isNotEmpty) 'metrics': metrics,
  };

  factory ExternalEvent.fromMap(Map<String, dynamic> map) {
    final source =
        integrationSourceFromId((map['source'] ?? '') as String) ??
        IntegrationSource.gymMane;
    final metrics = <String, double>{};
    final rawMetrics = map['metrics'];
    if (rawMetrics is Map) {
      for (final entry in rawMetrics.entries) {
        final value = entry.value;
        if (value is num) metrics['${entry.key}'] = value.toDouble();
      }
    }
    return ExternalEvent(
      source: source,
      externalId: (map['externalId'] ?? '') as String,
      occurredAt:
          DateTime.tryParse((map['occurredAt'] ?? '') as String)?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      utcOffsetMinutes: ((map['utcOffsetMinutes'] ?? 0) as num).toInt(),
      kind: (map['kind'] ?? '') as String,
      metrics: metrics,
    );
  }
}
