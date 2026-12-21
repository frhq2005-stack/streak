import 'dart:async';

import 'package:flutter/services.dart';
import 'package:streak/core/extensions/date_extensions.dart';
import 'package:streak/features/habits/state/habits_controller.dart';

class FocusGateStatus {
  const FocusGateStatus({
    this.supported = false,
    this.usageAccess = false,
    this.overlay = false,
    this.running = false,
    this.blocked = 0,
    this.allowed = 0,
    this.distractions = 0,
    this.habitName = '',
    this.habitId = '',
    this.endAt,
    this.hasPin = false,
  });

  final bool supported;
  final bool usageAccess;
  final bool overlay;
  final bool running;
  final int blocked;
  final int allowed;
  final int distractions;
  final String habitName;
  final String habitId;
  final DateTime? endAt;
  final bool hasPin;

  bool get ready => usageAccess && overlay;

  DateTime? get end {
    final value = endAt;
    if (value == null || value.millisecondsSinceEpoch <= 0) return null;
    return value;
  }

  factory FocusGateStatus.fromMap(Map<String, Object?> map) {
    final end = (map['endAt'] as num?)?.toInt() ?? 0;
    return FocusGateStatus(
      supported: map['supported'] == true,
      usageAccess: map['usageAccess'] == true,
      overlay: map['overlay'] == true,
      running: map['running'] == true,
      blocked: (map['blocked'] as num?)?.toInt() ?? 0,
      allowed: (map['allowed'] as num?)?.toInt() ?? 0,
      distractions: (map['distractions'] as num?)?.toInt() ?? 0,
      habitName: (map['habitName'] ?? '') as String,
      habitId: (map['habitId'] ?? '') as String,
      endAt: end > 0 ? DateTime.fromMillisecondsSinceEpoch(end) : null,
      hasPin: map['hasPin'] == true,
    );
  }
}

class InstalledApp {
  const InstalledApp({required this.packageName, required this.label});

  final String packageName;
  final String label;
}

/// Dart side of the native focus gate. Every method degrades to a safe value
/// on a platform where the gate does not exist.
class FocusGate {
  const FocusGate._();

  static const _channel = MethodChannel('streak/focus_gate');

  static Future<FocusGateStatus> status() async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('status');
      return map == null
          ? const FocusGateStatus()
          : FocusGateStatus.fromMap(map);
    } on MissingPluginException {
      return const FocusGateStatus();
    } on PlatformException {
      return const FocusGateStatus();
    }
  }

  static Future<bool> openUsageAccess() => _invoke('openUsageAccess');

  static Future<bool> openOverlay() => _invoke('openOverlay');

  static Future<List<InstalledApp>> installedApps() async {
    try {
      final raw = await _channel.invokeListMethod<Object?>('installedApps');
      return [
        for (final item in raw ?? const [])
          if (item is Map)
            InstalledApp(
              packageName: (item['package'] ?? '') as String,
              label: (item['label'] ?? '') as String,
            ),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  static Future<List<String>> blocked() => _strings('blocked');

  static Future<List<String>> allowed() => _strings('allowed');

  static Future<bool> setBlocked(List<String> packages) =>
      _invoke('setBlocked', {'packages': packages});

  static Future<bool> setAllowed(List<String> packages) =>
      _invoke('setAllowed', {'packages': packages});

  static Future<bool> setPin(String pin) => _invoke('setPin', {'pin': pin});

  static Future<bool> clearPin() => _invoke('clearPin');

  static Future<bool> start({
    required String habitName,
    String habitId = '',
    required List<String> blocked,
    required List<String> allowed,
    DateTime? endAt,
  }) => _invoke('start', {
    'habitName': habitName,
    'habitId': habitId,
    'blocked': blocked,
    'allowed': allowed,
    'endAt': endAt?.millisecondsSinceEpoch ?? 0,
  });

  static Future<bool> stop() => _invoke('stop');

  static Future<bool> emergencyUnlock(String pin) =>
      _invoke('emergencyUnlock', {'pin': pin});

  static Future<List<String>> _strings(String method) async {
    try {
      final raw = await _channel.invokeListMethod<Object?>(method);
      return [
        for (final item in raw ?? const [])
          if (item is String) item,
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  static Future<bool> _invoke(
    String method, [
    Map<String, Object?> arguments = const {},
  ]) async {
    try {
      final result = await _channel.invokeMethod<bool>(method, arguments);
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// Stops a running gate when its linked habit becomes completed. It is best
/// effort: the native service keeps blocking if the Flutter engine is gone,
/// and the notification/PIN can always end it.
class FocusGateHabitWatcher {
  FocusGateHabitWatcher({required this.habits});

  final HabitsController habits;
  bool _started = false;
  bool _checking = false;

  void start() {
    if (_started) return;
    _started = true;
    habits.addListener(_onChanged);
  }

  void dispose() {
    if (!_started) return;
    _started = false;
    habits.removeListener(_onChanged);
  }

  void _onChanged() {
    unawaited(check());
  }

  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      final status = await FocusGate.status();
      if (!status.running || status.habitId.isEmpty) return;
      final habit = habits.byId(status.habitId);
      if (habit != null && habit.isCompletedOn(AppClock.today())) {
        await FocusGate.stop();
      }
    } finally {
      _checking = false;
    }
  }
}
