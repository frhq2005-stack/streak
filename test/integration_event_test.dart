import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/integrations/data/external_event.dart';

void main() {
  test('the idempotency key survives a map round trip', () {
    final event = ExternalEvent(
      source: IntegrationSource.gymMane,
      externalId: 'csv:01-03-2026',
      occurredAt: DateTime.utc(2026, 3, 1, 17),
      utcOffsetMinutes: -300,
      kind: 'workout',
      metrics: {IntegrationMetric.sets.id: 12},
    );

    final copy = ExternalEvent.fromMap(event.toMap());

    expect(copy.idempotencyKey, 'gymmane:csv:01-03-2026');
    expect(copy.idempotencyKey, event.idempotencyKey);
    expect(copy.occurredAt.isUtc, isTrue);
    expect(copy.utcOffsetMinutes, -300);
    expect(copy.metric(IntegrationMetric.sets), 12);
  });

  test('the local day follows the source offset, not UTC', () {
    final event = ExternalEvent(
      source: IntegrationSource.gymMane,
      externalId: 'late',
      occurredAt: DateTime.utc(2026, 3, 1, 2, 30),
      utcOffsetMinutes: -300,
    );

    expect(event.localTime.day, 28);
    expect(event.localDayKey(), '28-02-2026');
  });

  test('the day cutoff moves an early morning event back a day', () {
    final event = ExternalEvent(
      source: IntegrationSource.gymMane,
      externalId: 'early',
      occurredAt: DateTime.utc(2026, 3, 2, 3, 30),
    );

    expect(event.localDayKey(), '02-03-2026');
    expect(event.localDayKey(cutoffHour: 4), '01-03-2026');
  });
}
