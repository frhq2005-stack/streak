import 'external_event.dart';

/// How an imported event is allowed to touch a habit.
enum IntegrationRule { completeDay, addAmount, historyOnly }

extension IntegrationRuleInfo on IntegrationRule {
  String get id => switch (this) {
    IntegrationRule.completeDay => 'completeDay',
    IntegrationRule.addAmount => 'addAmount',
    IntegrationRule.historyOnly => 'historyOnly',
  };
}

IntegrationRule? integrationRuleFromId(String id) {
  for (final rule in IntegrationRule.values) {
    if (rule.id == id) return rule;
  }
  return null;
}

/// The person's choice for one source: which habit it feeds and how.
class IntegrationLink {
  const IntegrationLink({
    required this.source,
    required this.habitId,
    this.rule = IntegrationRule.completeDay,
    this.metric = IntegrationMetric.sets,
  });

  final IntegrationSource source;
  final String habitId;
  final IntegrationRule rule;
  final IntegrationMetric metric;

  String get key => source.id;

  IntegrationLink copyWith({
    IntegrationSource? source,
    String? habitId,
    IntegrationRule? rule,
    IntegrationMetric? metric,
  }) => IntegrationLink(
    source: source ?? this.source,
    habitId: habitId ?? this.habitId,
    rule: rule ?? this.rule,
    metric: metric ?? this.metric,
  );

  Map<String, dynamic> toMap() => {
    'source': source.id,
    'habitId': habitId,
    'rule': rule.id,
    'metric': metric.id,
  };

  factory IntegrationLink.fromMap(Map<String, dynamic> map) => IntegrationLink(
    source:
        integrationSourceFromId((map['source'] ?? '') as String) ??
        IntegrationSource.gymMane,
    habitId: (map['habitId'] ?? '') as String,
    rule:
        integrationRuleFromId((map['rule'] ?? '') as String) ??
        IntegrationRule.completeDay,
    metric:
        integrationMetricFromId((map['metric'] ?? '') as String) ??
        IntegrationMetric.sets,
  );
}
