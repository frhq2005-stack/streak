import 'dart:async';

import 'package:streak/features/habits/data/completion.dart';
import 'package:streak/features/habits/state/habits_controller.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/services/sync_engine.dart';

/// Syncs habit completions one habit-day at a time.
///
/// A tick, an untick, an amount and a correction are all just a new completion
/// map for that day. The merge engine decides which side wins.
class HabitDayApplier implements SyncApplier {
  HabitDayApplier(this.habits);

  final HabitsController habits;

  static String idFor(String habitId, String dayKey) => '$habitId|$dayKey';

  static (String habitId, String dayKey) split(String entityId) {
    final at = entityId.indexOf('|');
    if (at < 0) return (entityId, '');
    return (entityId.substring(0, at), entityId.substring(at + 1));
  }

  @override
  SyncEntity get entity => SyncEntity.habitDay;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async {
    final (habitId, dayKey) = split(entityId);
    return habits.byId(habitId)?.completions[dayKey]?.toMap();
  }

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    final (habitId, dayKey) = split(entityId);
    final habit = habits.byId(habitId);
    if (habit == null || dayKey.isEmpty) return;
    final completions = {...habit.completions};
    if (payload == null) {
      completions.remove(dayKey);
    } else {
      completions[dayKey] = Completion.fromMap(payload);
    }
    await habits.applySyncedCompletions(habit.id, completions);
  }
}

class HabitDaySync {
  HabitDaySync(this.engine, this.applier);

  final SyncEngine engine;
  final HabitDayApplier applier;

  Future<SyncOperation?> captureDay(String habitId, String dayKey) async {
    final entityId = HabitDayApplier.idFor(habitId, dayKey);
    final current = await applier.read(entityId);
    final state = engine.store.record(SyncEntity.habitDay, entityId);
    final shouldDelete = current == null && state != null && !state.tombstone;
    return engine.capture(
      SyncEntity.habitDay,
      entityId,
      delete: shouldDelete,
    );
  }

  /// Diffs every completion against the last synchronized state. It captures
  /// additions, changes and removals, so an untick becomes a tombstone.
  Future<List<SyncOperation>> captureChanged() async {
    final captured = <SyncOperation>[];
    final present = <String>{};
    for (final habit in applier.habits.withArchived) {
      for (final dayKey in habit.completions.keys) {
        final entityId = HabitDayApplier.idFor(habit.id, dayKey);
        present.add(entityId);
        final op = await captureDay(habit.id, dayKey);
        if (op != null) captured.add(op);
      }
    }
    for (final state in engine.store.records()) {
      if (state.entity != SyncEntity.habitDay || state.tombstone) continue;
      if (present.contains(state.entityId)) continue;
      final (habitId, dayKey) = HabitDayApplier.split(state.entityId);
      if (habitId.isEmpty || dayKey.isEmpty) continue;
      final op = await engine.capture(
        SyncEntity.habitDay,
        state.entityId,
        delete: true,
      );
      if (op != null) captured.add(op);
    }
    return captured;
  }
}

/// Listens to habit changes and captures them after a short debounce.
class HabitDaySyncRecorder {
  HabitDaySyncRecorder({
    required this.habits,
    required this.sync,
    this.debounce = const Duration(milliseconds: 400),
  });

  final HabitsController habits;
  final HabitDaySync sync;
  final Duration debounce;
  Timer? _timer;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    habits.addListener(_onChanged);
  }

  void dispose() {
    if (!_started) return;
    _started = false;
    habits.removeListener(_onChanged);
    _timer?.cancel();
  }

  void _onChanged() {
    _timer?.cancel();
    _timer = Timer(debounce, () {
      unawaited(sync.captureChanged());
    });
  }
}
