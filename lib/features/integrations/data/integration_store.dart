import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/integration_ledger.dart';
import 'package:streak/features/integrations/data/integration_link.dart';

/// The integration ledger, kept in its own box so the habit engine keeps its
/// own storage untouched.
class IntegrationStore {
  const IntegrationStore._();

  static const boxName = 'integrations';
  static const _eventPrefix = 'event:';
  static const _linkPrefix = 'link:';
  static const _dayPrefix = 'day:';

  static Box? _box;

  static Box get _open {
    final box = _box;
    if (box == null || !box.isOpen) {
      throw StateError('IntegrationStore.init() has not run');
    }
    return box;
  }

  static bool get isOpen => _box?.isOpen ?? false;

  static Future<void> init() async {
    if (_box?.isOpen ?? false) return;
    _box = await Hive.openBox(boxName);
  }

  static T? _read<T>(String key, T Function(Map<String, dynamic>) parse) {
    final raw = _open.get(key);
    if (raw is! Map) return null;
    try {
      return parse(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  static bool hasEvent(String key) => _open.containsKey('$_eventPrefix$key');

  static StoredEvent? storedEvent(String key) =>
      _read('$_eventPrefix$key', StoredEvent.fromMap);

  static List<StoredEvent> storedEvents() {
    final events = <StoredEvent>[];
    for (final key in _open.keys) {
      if (key is! String || !key.startsWith(_eventPrefix)) continue;
      final event = _read(key, StoredEvent.fromMap);
      if (event != null) events.add(event);
    }
    events.sort((a, b) {
      final byTime = a.event.occurredAt.compareTo(b.event.occurredAt);
      return byTime != 0 ? byTime : a.key.compareTo(b.key);
    });
    return events;
  }

  static Future<void> saveEvent(StoredEvent event) =>
      _open.put('$_eventPrefix${event.key}', event.toMap());

  static Future<void> removeEvent(String key) =>
      _open.delete('$_eventPrefix$key');

  static IntegrationLink? link(IntegrationSource source) =>
      _read('$_linkPrefix${source.id}', IntegrationLink.fromMap);

  static Map<IntegrationSource, IntegrationLink> links() {
    final result = <IntegrationSource, IntegrationLink>{};
    for (final source in IntegrationSource.values) {
      final link = IntegrationStore.link(source);
      if (link != null && link.habitId.isNotEmpty) result[source] = link;
    }
    return result;
  }

  static Future<void> saveLink(IntegrationLink link) =>
      _open.put('$_linkPrefix${link.key}', link.toMap());

  static Future<void> removeLink(IntegrationSource source) =>
      _open.delete('$_linkPrefix${source.id}');

  static AppliedDay? appliedDay(
    IntegrationSource source,
    String habitId,
    String dayKey,
  ) => _read(
    '$_dayPrefix${source.id}:$habitId:$dayKey',
    AppliedDay.fromMap,
  );

  static Future<void> saveAppliedDay(AppliedDay day) =>
      _open.put('$_dayPrefix${day.key}', day.toMap());

  /// The ledger entries that belong in a Streak backup.
  static List<Map<String, dynamic>> exportEntries() => [
    for (final key in _open.keys)
      if (key is String &&
          (key.startsWith(_eventPrefix) ||
              key.startsWith(_linkPrefix) ||
              key.startsWith(_dayPrefix)))
        {'key': key, 'value': _open.get(key)},
  ];

  static Future<int> importEntries(
    Iterable<Map<String, dynamic>> entries, {
    bool replace = false,
  }) async {
    if (replace) await _open.clear();
    var added = 0;
    for (final entry in entries) {
      final key = entry['key'];
      final value = entry['value'];
      if (key is! String || value is! Map) continue;
      if (!replace && _open.containsKey(key)) continue;
      await _open.put(key, Map<String, dynamic>.from(value));
      added++;
    }
    return added;
  }

  static Future<void> clearProgress() async {
    final keys = [
      for (final key in _open.keys)
        if (key is String &&
            (key.startsWith(_eventPrefix) || key.startsWith(_dayPrefix)))
          key,
    ];
    await _open.deleteAll(keys);
  }

  static Future<void> clear() => _open.clear();
}
