import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streak/core/extensions/date_extensions.dart';
import 'package:streak/core/database/local_store.dart';
import 'package:streak/features/focus/data/focus_session.dart';
import 'package:streak/features/habits/data/category.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/data/sync_store.dart';
import 'package:streak/features/sync/services/record_sync_appliers.dart';
import 'package:streak/features/sync/services/sync_engine.dart';
import 'package:streak/features/todos/data/todo_tag.dart';

import 'support/app_harness.dart';

void main() {
  useEmptyStore();

  late SyncStore storeA;
  late SyncStore storeB;
  late SyncEngine engineA;
  late SyncEngine engineB;

  setUp(() async {
    storeA = await SyncStore.open(name: 'sync_rec_a');
    storeB = await SyncStore.open(name: 'sync_rec_b');
    engineA = SyncEngine(deviceId: 'device-a', store: storeA)
      ..register(const HabitRecordApplier())
      ..register(const CategoryApplier())
      ..register(const HabitNoteApplier())
      ..register(const TodoApplier())
      ..register(const TodoTagApplier())
      ..register(const FocusSessionApplier());
    engineB = SyncEngine(deviceId: 'device-b', store: storeB)
      ..register(const HabitRecordApplier())
      ..register(const CategoryApplier())
      ..register(const HabitNoteApplier())
      ..register(const TodoApplier())
      ..register(const TodoTagApplier())
      ..register(const FocusSessionApplier());
  });

  test(
    'habit metadata leaves out completions and media, and keeps them local',
    () async {
      final day = AppClock.today();
      final habit = testHabit(id: 'h1', name: 'Run', done: [day]).copyWith(
        coverPath: '/local/cover.jpg',
        soundUri: '/local/sound.mp3',
      );
      await LocalStore.writeHabit(habit);

      final first = await engineA.capture(SyncEntity.habit, 'h1');
      expect(first!.payload!.containsKey('completions'), isFalse);
      expect(first.payload!.containsKey('coverPath'), isFalse);
      expect(first.payload!.containsKey('soundUri'), isFalse);

      await LocalStore.writeHabit(
        LocalStore.habit('h1')!.copyWith(name: 'Walked'),
      );
      final rename = await engineA.capture(SyncEntity.habit, 'h1');
      await engineB.accept(rename!);

      final after = LocalStore.habit('h1')!;
      expect(after.name, 'Walked');
      expect(after.completions.containsKey(day.dayKey), isTrue);
      expect(after.coverPath, '/local/cover.jpg');
      expect(after.soundUri, '/local/sound.mp3');
    },
  );

  test('a habit delete cascades its notes and focus sessions', () async {
    await LocalStore.writeHabit(testHabit(id: 'h1', name: 'Run'));
    await LocalStore.writeNote(
      testNote(id: 'n1', habitId: 'h1', day: AppClock.today(), text: 'note'),
    );
    await LocalStore.writeFocusSession(
      FocusSession(
        id: 'f1',
        habitId: 'h1',
        targetMinutes: 25,
        seconds: 1500,
        completed: true,
        startedAt: AppClock.today(),
      ),
    );

    final put = await engineA.capture(SyncEntity.habit, 'h1');
    await engineB.accept(put!);
    expect(LocalStore.habit('h1')!.name, 'Run');

    final delete = await engineA.capture(
      SyncEntity.habit,
      'h1',
      delete: true,
    );
    await engineB.accept(delete!);

    expect(LocalStore.habit('h1'), isNull);
    expect(LocalStore.note('n1'), isNull);
    expect(LocalStore.focusSession('f1'), isNull);
  });

  test('todos and their tags sync and delete', () async {
    await LocalStore.writeTodo(
      testTodo(id: 't1', text: 'Buy milk', createdAt: AppClock.today()),
    );
    await LocalStore.writeTodoTag(
      TodoTag(id: 'tag1', name: 'Errands', color: const Color(0xFFFF0000)),
    );

    for (final (entity, id) in [
      (SyncEntity.todo, 't1'),
      (SyncEntity.todoTag, 'tag1'),
    ]) {
      final put = await engineA.capture(entity, id);
      await engineB.accept(put!);
    }
    expect(LocalStore.todo('t1')!.text, 'Buy milk');
    expect(LocalStore.todoTag('tag1')!.name, 'Errands');

    final delete = await engineA.capture(SyncEntity.todo, 't1', delete: true);
    await engineB.accept(delete!);
    expect(LocalStore.todo('t1'), isNull);
  });

  test('categories, notes and focus sessions sync', () async {
    await LocalStore.writeCategory(
      Category(id: 'c1', name: 'Health', color: const Color(0xFF00FF00)),
    );
    await LocalStore.writeNote(
      testNote(id: 'n2', habitId: 'h1', day: AppClock.today(), text: 'note'),
    );
    await LocalStore.writeFocusSession(
      FocusSession(
        id: 'f2',
        habitId: 'h1',
        targetMinutes: 10,
        seconds: 600,
        completed: true,
        startedAt: AppClock.today(),
      ),
    );

    for (final (entity, id) in [
      (SyncEntity.category, 'c1'),
      (SyncEntity.note, 'n2'),
      (SyncEntity.focusSession, 'f2'),
    ]) {
      final put = await engineA.capture(entity, id);
      await engineB.accept(put!);
    }

    expect(LocalStore.readCategories().single.name, 'Health');
    expect(LocalStore.note('n2')!.text, 'note');
    expect(LocalStore.focusSession('f2')!.seconds, 600);
  });
}
