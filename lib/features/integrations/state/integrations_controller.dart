import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:streak/core/extensions/date_extensions.dart';
import 'package:streak/features/habits/data/habit.dart';
import 'package:streak/features/habits/state/habits_controller.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/import_issue.dart';
import 'package:streak/features/integrations/data/integration_ledger.dart';
import 'package:streak/features/integrations/data/integration_link.dart';
import 'package:streak/features/integrations/data/integration_store.dart';
import 'package:streak/features/integrations/services/gymmane_import.dart';

class ImportReport {
  const ImportReport({
    required this.added,
    required this.duplicates,
    required this.rowsRead,
    required this.issues,
  });

  final int added;
  final int duplicates;
  final int rowsRead;
  final List<ImportIssue> issues;

  int get skippedRows => issues.where((issue) => issue.row > 0).length;
}

class ReconcileReport {
  const ReconcileReport({
    required this.applied,
    required this.skipped,
    required this.waiting,
  });

  final int applied;
  final int skipped;

  /// Events with no habit linked yet. They stay pending on purpose.
  final int waiting;
}

class IntegrationsController extends ChangeNotifier {
  IntegrationsController() {
    _reloadFromStore();
  }

  List<StoredEvent> _events = const [];
  Map<IntegrationSource, IntegrationLink> _links = const {};

  List<StoredEvent> get events => _events;

  Map<IntegrationSource, IntegrationLink> get links => _links;

  IntegrationLink? linkFor(IntegrationSource source) => _links[source];

  int get pendingCount =>
      _events.where((event) => event.status == EventStatus.pending).length;

  void _reloadFromStore() {
    if (!IntegrationStore.isOpen) return;
    _events = IntegrationStore.storedEvents();
    _links = IntegrationStore.links();
  }

  void reload() {
    _reloadFromStore();
    notifyListeners();
  }

  Future<ImportReport> importGymMane(List<int> bytes) async {
    await IntegrationStore.init();
    final parsed = GymManeImport.parse(bytes);
    final now = DateTime.now().toUtc();
    var added = 0;
    var duplicates = 0;
    for (final event in parsed.events) {
      if (IntegrationStore.hasEvent(event.idempotencyKey)) {
        duplicates++;
        continue;
      }
      await IntegrationStore.saveEvent(
        StoredEvent(event: event, importedAt: now),
      );
      added++;
    }
    _reloadFromStore();
    notifyListeners();
    return ImportReport(
      added: added,
      duplicates: duplicates,
      rowsRead: parsed.rowsRead,
      issues: parsed.issues,
    );
  }

  Future<void> setLink(IntegrationLink link) async {
    await IntegrationStore.init();
    await IntegrationStore.saveLink(link);
    _reloadFromStore();
    notifyListeners();
  }

  Future<void> removeLink(IntegrationSource source) async {
    await IntegrationStore.init();
    await IntegrationStore.removeLink(source);
    _reloadFromStore();
    notifyListeners();
  }

  Future<void> clearProgress() async {
    await IntegrationStore.init();
    await IntegrationStore.clearProgress();
    _reloadFromStore();
    notifyListeners();
  }

  Future<void> clear() async {
    await IntegrationStore.init();
    await IntegrationStore.clear();
    _reloadFromStore();
    notifyListeners();
  }

  Future<ReconcileReport> reconcile(
    HabitsController habits, {
    int? cutoffHour,
  }) async {
    await IntegrationStore.init();
    final cutoff = cutoffHour ?? AppClock.cutoffHour;
    final today = AppClock.today();
    var applied = 0;
    var skipped = 0;
    var waiting = 0;

    for (final stored in IntegrationStore.storedEvents()) {
      if (stored.status.isSettled) continue;
      final link = _links[stored.event.source];
      if (link == null) {
        waiting++;
        continue;
      }
      final habit = habits.byId(link.habitId);
      if (habit == null) {
        await _settle(stored, EventStatus.skipped, 'habit_missing');
        skipped++;
        continue;
      }
      final dayKey = stored.event.localDayKey(cutoffHour: cutoff);
      final date = parseDayKey(dayKey);
      if (date.isAfter(today)) {
        await _settle(stored, EventStatus.skipped, 'future_day');
        skipped++;
        continue;
      }
      if (habit.kind == HabitKind.negative) {
        await _settle(stored, EventStatus.skipped, 'avoid_habit');
        skipped++;
        continue;
      }
      if (habit.isPausedOn(date)) {
        await _settle(stored, EventStatus.skipped, 'paused');
        skipped++;
        continue;
      }
      if (link.rule == IntegrationRule.historyOnly) {
        await _settle(
          stored,
          EventStatus.applied,
          'history_only',
          habitId: habit.id,
          dayKey: dayKey,
        );
        applied++;
        continue;
      }

      final previous = IntegrationStore.appliedDay(
        link.source,
        habit.id,
        dayKey,
      );
      final current = habit.completions[dayKey];
      if (previous == null && current != null) {
        await _settle(stored, EventStatus.skipped, 'already_logged');
        skipped++;
        continue;
      }
      if (previous != null) {
        if (current == null) {
          await _settle(stored, EventStatus.skipped, 'cleared_by_user');
          skipped++;
          continue;
        }
        if (jsonEncode(current.toMap()) != jsonEncode(previous.completion)) {
          await _settle(stored, EventStatus.skipped, 'edited_by_user');
          skipped++;
          continue;
        }
      }

      var amount = 0.0;
      if (link.rule == IntegrationRule.addAmount) {
        amount = stored.event.metric(link.metric);
        if (amount <= 0) {
          await _settle(
            stored,
            EventStatus.applied,
            'nothing_to_add',
            habitId: habit.id,
            dayKey: dayKey,
          );
          applied++;
          continue;
        }
        await habits.addProgress(habit.id, date, amount, chime: false);
      } else if (!habit.isCompletedOn(date)) {
        await habits.toggle(habit.id, date);
      }

      final after = habits.byId(habit.id);
      final completion = after?.completions[dayKey];
      if (after == null || completion == null) {
        await _settle(stored, EventStatus.skipped, 'not_counted');
        skipped++;
        continue;
      }
      await IntegrationStore.saveAppliedDay(
        AppliedDay(
          source: link.source,
          habitId: habit.id,
          dayKey: dayKey,
          completion: completion.toMap(),
          amount: (previous?.amount ?? 0) + amount,
          eventKeys: [...?previous?.eventKeys, stored.key],
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      await _settle(
        stored,
        EventStatus.applied,
        '',
        habitId: habit.id,
        dayKey: dayKey,
        amount: amount,
      );
      applied++;
    }

    _reloadFromStore();
    notifyListeners();
    return ReconcileReport(
      applied: applied,
      skipped: skipped,
      waiting: waiting,
    );
  }

  Future<void> _settle(
    StoredEvent stored,
    EventStatus status,
    String reason, {
    String habitId = '',
    String dayKey = '',
    double amount = 0,
  }) => IntegrationStore.saveEvent(
    stored.copyWith(
      status: status,
      reason: reason,
      habitId: habitId,
      dayKey: dayKey,
      amount: amount,
      updatedAt: DateTime.now().toUtc(),
    ),
  );
}
