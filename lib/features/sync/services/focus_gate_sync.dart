import 'package:streak/features/sync/data/sync_models.dart';
import 'package:streak/features/sync/services/sync_engine.dart';

enum FocusGateMode { block, allow }

extension FocusGateModeInfo on FocusGateMode {
  String get id => name;
}

FocusGateMode focusGateModeFromId(String id) => FocusGateMode.values.firstWhere(
  (mode) => mode.id == id,
  orElse: () => FocusGateMode.block,
);

class FocusGateRule {
  const FocusGateRule({
    required this.packageName,
    required this.mode,
    required this.updatedAt,
    this.label = '',
  });

  final String packageName;
  final FocusGateMode mode;
  final DateTime updatedAt;
  final String label;

  Map<String, dynamic> toMap() => {
    'package': packageName,
    'mode': mode.id,
    'label': label,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  factory FocusGateRule.fromMap(Map<String, dynamic> map) => FocusGateRule(
    packageName: (map['package'] ?? '') as String,
    mode: focusGateModeFromId((map['mode'] ?? '') as String),
    label: (map['label'] ?? '') as String,
    updatedAt:
        DateTime.tryParse((map['updatedAt'] ?? '') as String)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );

  FocusGateRule copyWith({FocusGateMode? mode, String? label}) => FocusGateRule(
    packageName: packageName,
    mode: mode ?? this.mode,
    label: label ?? this.label,
    updatedAt: updatedAt,
  );
}

/// The focus gate's rule set. Each package is its own sync record, so adding
/// one app and removing another merge independently. A removal is a tombstone,
/// not a union member that can never be taken out.
class FocusGateRuleSet {
  FocusGateRuleSet([Map<String, FocusGateRule>? rules]) : _rules = {...?rules};

  final Map<String, FocusGateRule> _rules;

  FocusGateRule? operator [](String packageName) => _rules[packageName];

  List<FocusGateRule> get rules => List.unmodifiable(_rules.values);

  List<String> get blocked => [
    for (final rule in _rules.values)
      if (rule.mode == FocusGateMode.block) rule.packageName,
  ]..sort();

  List<String> get allowed => [
    for (final rule in _rules.values)
      if (rule.mode == FocusGateMode.allow) rule.packageName,
  ]..sort();

  void put(FocusGateRule rule) {
    _rules[rule.packageName] = rule;
  }

  void remove(String packageName) {
    _rules.remove(packageName);
  }

  Map<String, FocusGateRule> snapshot() => Map.of(_rules);
}

class FocusGateApplier implements SyncApplier {
  FocusGateApplier(this.rules);

  final FocusGateRuleSet rules;

  @override
  SyncEntity get entity => SyncEntity.focusGateItem;

  @override
  Future<Map<String, dynamic>?> read(String entityId) async =>
      rules[entityId]?.toMap();

  @override
  Future<void> apply(String entityId, Map<String, dynamic>? payload) async {
    if (payload == null) {
      rules.remove(entityId);
    } else {
      rules.put(FocusGateRule.fromMap(payload));
    }
  }
}

/// Small facade so the UI never builds operations by hand.
class FocusGateSync {
  const FocusGateSync(this.engine);

  final SyncEngine engine;

  Future<SyncOperation?> setBlocked(
    String packageName, {
    String label = '',
  }) async {
    final rule = FocusGateRule(
      packageName: packageName,
      mode: FocusGateMode.block,
      label: label,
      updatedAt: DateTime.now().toUtc(),
    );
    await _applyLocal(rule.packageName, rule.toMap());
    return engine.capture(
      SyncEntity.focusGateItem,
      packageName,
      payload: rule.toMap(),
    );
  }

  Future<SyncOperation?> setAllowed(
    String packageName, {
    String label = '',
  }) async {
    final rule = FocusGateRule(
      packageName: packageName,
      mode: FocusGateMode.allow,
      label: label,
      updatedAt: DateTime.now().toUtc(),
    );
    await _applyLocal(rule.packageName, rule.toMap());
    return engine.capture(
      SyncEntity.focusGateItem,
      packageName,
      payload: rule.toMap(),
    );
  }

  Future<SyncOperation?> remove(String packageName) async {
    await _applyLocal(packageName, null);
    return engine.capture(
      SyncEntity.focusGateItem,
      packageName,
      delete: true,
    );
  }

  Future<void> _applyLocal(
    String packageName,
    Map<String, dynamic>? payload,
  ) async {
    final applier = engine.applierFor(SyncEntity.focusGateItem);
    if (applier == null) return;
    await applier.apply(packageName, payload);
  }
}
