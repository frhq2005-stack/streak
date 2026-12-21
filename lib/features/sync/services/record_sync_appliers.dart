import 'package:streak/core/database/local_store.dart';
import 'package:streak/features/habits/data/category.dart';
import 'package:streak/features/habits/data/habit.dart';
import 'package:streak/features/habits/data/habit_note.dart';
import 'package:streak/features/focus/data/focus_session.dart';
import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/services/sync_engine.dart';
import 'package:streak/features/todos/data/todo.dart';
import 'package:streak/features/todos/data/todo_tag.dart';

/// Appliers for the rest of the scope matrix that live directly in Hive.
///
/// They are deliberately independent of UI controllers: a remote operation
/// must not play a sound, open a page or reschedule a local notification. A
/// habit tombstone also removes its notes and focus sessions, mirroring the
/// local delete path.
/// Habit fields that belong to one device and must never travel.
const deviceLocalHabitFields = {
  'completions',
  'coverPath',
  'bookCoverPath',
  'soundUri',
  'soundName',
};

/// The habit metadata that is safe to synchronize. Completions travel as
/// habit-day records; media paths point at files that only exist locally.
Map<String, dynamic> syncHabitMetadata(Habit habit) {
  final map = habit.toMap();
  for (final field in deviceLocalHabitFields) {
    map.remove(field);
  }
  return map;
}

class HabitRecordApplier implements SyncApplier {
  const HabitRecordApplier();

  @override
  SyncEntity get entity => SyncEntity.habit;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async {
    final habit = LocalStore.habit(entityId);
    return habit == null ? null : syncHabitMetadata(habit);
  }

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      await LocalStore.removeHabit(entityId);
      await LocalStore.removeNotesFor(entityId);
      await LocalStore.removeFocusFor(entityId);
      return;
    }
    final incoming = Habit.fromMap(payload);
    final current = LocalStore.habit(entityId);
    final merged = current == null
        ? incoming
        : incoming.copyWith(
            completions: current.completions,
            coverPath: current.coverPath,
            bookCoverPath: current.bookCoverPath,
            soundUri: current.soundUri,
            soundName: current.soundName,
          );
    await LocalStore.writeHabit(merged);
  }
}

class CategoryApplier implements SyncApplier {
  const CategoryApplier();

  @override
  SyncEntity get entity => SyncEntity.category;

  Category? _find(String id) {
    for (final category in LocalStore.readCategories()) {
      if (category.id == id) return category;
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>?> read(String entityId) async =>
      _find(entityId)?.toMap();

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      await LocalStore.removeCategory(entityId);
    } else {
      await LocalStore.writeCategory(Category.fromMap(payload));
    }
  }
}

class HabitNoteApplier implements SyncApplier {
  const HabitNoteApplier();

  @override
  SyncEntity get entity => SyncEntity.note;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async {
    final note = LocalStore.note(entityId);
    return note == null ? null : (note.toMap()..remove('photos'));
  }

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      await LocalStore.removeNote(entityId);
      return;
    }
    final incoming = HabitNote.fromMap(payload);
    final current = LocalStore.note(entityId);
    await LocalStore.writeNote(
      current == null ? incoming : incoming.copyWith(photos: current.photos),
    );
  }
}

class TodoApplier implements SyncApplier {
  const TodoApplier();

  @override
  SyncEntity get entity => SyncEntity.todo;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async {
    final todo = LocalStore.todo(entityId);
    return todo == null
        ? null
        : (todo.toMap()
            ..remove('photos')
            ..remove('cover'));
  }

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      await LocalStore.removeTodo(entityId);
      return;
    }
    final incoming = Todo.fromMap(payload);
    final current = LocalStore.todo(entityId);
    await LocalStore.writeTodo(
      current == null
          ? incoming
          : incoming.copyWith(photos: current.photos, cover: current.cover),
    );
  }
}

class TodoTagApplier implements SyncApplier {
  const TodoTagApplier();

  @override
  SyncEntity get entity => SyncEntity.todoTag;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async =>
      LocalStore.todoTag(entityId)?.toMap();

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      await LocalStore.removeTodoTag(entityId);
    } else {
      await LocalStore.writeTodoTag(TodoTag.fromMap(payload));
    }
  }
}

class FocusSessionApplier implements SyncApplier {
  const FocusSessionApplier();

  @override
  SyncEntity get entity => SyncEntity.focusSession;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async =>
      LocalStore.focusSession(entityId)?.toMap();

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      await LocalStore.removeFocusSessions([entityId]);
    } else {
      await LocalStore.writeFocusSession(FocusSession.fromMap(payload));
    }
  }
}
