import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streak/core/database/local_store.dart';
import 'package:streak/core/extensions/date_extensions.dart';
import 'package:streak/features/habits/data/completion.dart';
import 'package:streak/features/habits/data/habit.dart';
import 'package:streak/features/habits/data/vacation.dart';
import 'package:streak/features/habits/state/habits_controller.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/integration_ledger.dart';
import 'package:streak/features/integrations/data/integration_link.dart';
import 'package:streak/features/integrations/data/integration_store.dart';
import 'package:streak/features/integrations/state/integrations_controller.dart';

import 'support/app_harness.dart';

const _header =
    'date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,'
    'distance_km,duration_s,set_type,rpe,rir,note\n';

String _csv(DateTime day, {int sets = 1, double volume = 500}) {
  final date =
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';
  final rows = StringBuffer(_header);
  for (var index = 0; index < sets; index++) {
    rows.writeln(
      '$date,Squat,quads,${index + 1},5,100,$volume,120,,,normal,,',
    );
  }
  return rows.toString();
}

ExternalEvent _event(
  String id, {
  double volume = 0,
  double sets = 0,
  DateTime? day,
}) {
  final date = day ?? AppClock.today();
  final noon = DateTime(date.year, date.month, date.day, 12);
  return ExternalEvent(
    source: IntegrationSource.gymMane,
    externalId: id,
    occurredAt: noon.toUtc(),
    utcOffsetMinutes: noon.timeZoneOffset.inMinutes,
    metrics: {
      if (volume > 0) IntegrationMetric.volumeKg.id: volume,
      if (sets > 0) IntegrationMetric.sets.id: sets,
    },
  );
}

Habit _habit({
  String id = 'h1',
  HabitKind kind = HabitKind.quantitative,
  double target = 10,
  Map<String, Completion> completions = const {},
  List<VacationPeriod> vacations = const [],
}) => Habit(
  id: id,
  name: 'Workout',
  color: const Color(0xFF7C5CFF),
  order: 0,
  kind: kind,
  perDayTarget: target,
  unitLabel: 'sets',
  completions: completions,
  vacations: vacations,
  createdAt: AppClock.today().subtract(const Duration(days: 30)),
);

Future<HabitsController> _seed(Habit habit) async {
  await LocalStore.writeHabit(habit);
  return HabitsController();
}

void main() {
  useEmptyStore();

  late IntegrationsController integrations;

  setUp(() {
    integrations = IntegrationsController();
  });

  tearDown(() {
    integrations.dispose();
  });

  test('an imported workout completes the linked habit once', () async {
    final today = AppClock.today();
    final habits = await _seed(_habit());
    await integrations.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
      ),
    );

    final report = await integrations.importGymMane(
      utf8.encode(_csv(today)),
    );
    expect(report.added, 1);
    expect(report.duplicates, 0);

    final reconciled = await integrations.reconcile(habits);

    expect(reconciled.applied, 1);
    expect(reconciled.skipped, 0);
    expect(habits.byId('h1')!.isCompletedOn(today), isTrue);
  });

  test('importing the same export twice changes nothing', () async {
    final today = AppClock.today();
    final habits = await _seed(_habit());
    await integrations.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
      ),
    );
    await integrations.importGymMane(utf8.encode(_csv(today)));
    await integrations.reconcile(habits);
    final count = habits.byId('h1')!.completions[today.dayKey]!.count;

    final again = await integrations.importGymMane(utf8.encode(_csv(today)));
    final reconciled = await integrations.reconcile(habits);

    expect(again.added, 0);
    expect(again.duplicates, 1);
    expect(reconciled.applied, 0);
    expect(habits.byId('h1')!.completions[today.dayKey]!.count, count);
  });

  test('a day the person already logged is left alone', () async {
    final today = AppClock.today();
    final habits = await _seed(
      _habit(
        completions: {
          today.dayKey: Completion(date: today.dayKey, count: 3),
        },
      ),
    );
    await integrations.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
      ),
    );
    await integrations.importGymMane(utf8.encode(_csv(today)));

    final reconciled = await integrations.reconcile(habits);

    expect(reconciled.skipped, 1);
    expect(habits.byId('h1')!.completions[today.dayKey]!.count, 3);
  });

  test('an edit after an import stops later events for that day', () async {
    final today = AppClock.today();
    final habits = await _seed(_habit(target: 100));
    await integrations.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
        rule: IntegrationRule.addAmount,
        metric: IntegrationMetric.volumeKg,
      ),
    );
    await IntegrationStore.saveEvent(
      StoredEvent(event: _event('first', volume: 500)),
    );
    await integrations.reconcile(habits);
    expect(habits.byId('h1')!.completions[today.dayKey]!.count, 500);

    await habits.addProgress('h1', today, 25);
    await IntegrationStore.saveEvent(
      StoredEvent(event: _event('second', volume: 300)),
    );
    final reconciled = await integrations.reconcile(habits);

    expect(reconciled.skipped, 1);
    expect(habits.byId('h1')!.completions[today.dayKey]!.count, 525);
  });

  test('amount events from the same day add up', () async {
    final today = AppClock.today();
    final habits = await _seed(_habit(target: 100));
    await integrations.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
        rule: IntegrationRule.addAmount,
        metric: IntegrationMetric.volumeKg,
      ),
    );
    await IntegrationStore.saveEvent(
      StoredEvent(event: _event('first', volume: 500)),
    );
    await IntegrationStore.saveEvent(
      StoredEvent(event: _event('second', volume: 300)),
    );

    final reconciled = await integrations.reconcile(habits);

    expect(reconciled.applied, 2);
    expect(habits.byId('h1')!.completions[today.dayKey]!.count, 800);
  });

  test('history-only imports never touch the habit', () async {
    final today = AppClock.today();
    final habits = await _seed(_habit());
    await integrations.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
        rule: IntegrationRule.historyOnly,
      ),
    );
    await integrations.importGymMane(utf8.encode(_csv(today)));

    final reconciled = await integrations.reconcile(habits);

    expect(reconciled.applied, 1);
    expect(habits.byId('h1')!.completions, isEmpty);
  });

  test('a paused habit is not counted', () async {
    final today = AppClock.today();
    final habits = await _seed(
      _habit(
        vacations: [VacationPeriod(start: today, end: today)],
      ),
    );
    await integrations.setLink(
      const IntegrationLink(
        source: IntegrationSource.gymMane,
        habitId: 'h1',
      ),
    );
    await integrations.importGymMane(utf8.encode(_csv(today)));

    final reconciled = await integrations.reconcile(habits);

    expect(reconciled.skipped, 1);
    expect(habits.byId('h1')!.completions, isEmpty);
  });

  test('an event with no link waits instead of being discarded', () async {
    final habits = await _seed(_habit());
    await IntegrationStore.saveEvent(StoredEvent(event: _event('lonely')));

    final reconciled = await integrations.reconcile(habits);

    expect(reconciled.waiting, 1);
    expect(
      IntegrationStore.storedEvent('gymmane:lonely')!.status,
      EventStatus.pending,
    );
  });

  test('the ledger survives an export and import', () async {
    await IntegrationStore.saveEvent(StoredEvent(event: _event('kept')));
    final entries = IntegrationStore.exportEntries();

    await IntegrationStore.clear();
    expect(IntegrationStore.storedEvents(), isEmpty);

    await IntegrationStore.importEntries(entries);
    expect(IntegrationStore.storedEvents(), hasLength(1));
    expect(IntegrationStore.storedEvents().single.key, 'gymmane:kept');
  });
}
