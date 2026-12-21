import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/import_issue.dart';
import 'package:streak/features/integrations/services/external_connector.dart';

/// Per-source opt-in, cache and last-error state. It contains no credentials.
class ConnectorState {
  const ConnectorState({
    this.enabled = false,
    this.lastRefreshAt,
    this.etags = const {},
    this.lastErrorCode,
    this.lastEventCount = 0,
  });

  final bool enabled;
  final DateTime? lastRefreshAt;
  final Map<String, String> etags;
  final String? lastErrorCode;
  final int lastEventCount;

  ConnectorState copyWith({
    bool? enabled,
    DateTime? lastRefreshAt,
    Map<String, String>? etags,
    String? lastErrorCode,
    bool clearError = false,
    int? lastEventCount,
  }) => ConnectorState(
    enabled: enabled ?? this.enabled,
    lastRefreshAt: lastRefreshAt ?? this.lastRefreshAt,
    etags: etags ?? this.etags,
    lastErrorCode: clearError ? null : (lastErrorCode ?? this.lastErrorCode),
    lastEventCount: lastEventCount ?? this.lastEventCount,
  );

  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    if (lastRefreshAt != null)
      'lastRefreshAt': lastRefreshAt!.toUtc().toIso8601String(),
    if (etags.isNotEmpty) 'etags': etags,
    if (lastErrorCode != null) 'lastErrorCode': lastErrorCode,
    'lastEventCount': lastEventCount,
  };

  factory ConnectorState.fromMap(Map<String, dynamic> map) => ConnectorState(
    enabled: map['enabled'] == true,
    lastRefreshAt: DateTime.tryParse(
      (map['lastRefreshAt'] ?? '') as String,
    )?.toUtc(),
    etags: map['etags'] is Map
        ? {
            for (final entry in (map['etags'] as Map).entries)
              '${entry.key}': '${entry.value}',
          }
        : const {},
    lastErrorCode: map['lastErrorCode'] is String
        ? map['lastErrorCode'] as String
        : null,
    lastEventCount: ((map['lastEventCount'] ?? 0) as num).toInt(),
  );
}

enum ConnectorRefreshStatus {
  refreshed,
  cached,
  skippedDisabled,
  skippedOffline,
  skippedThrottled,
  unavailable,
  failed,
}

class ConnectorRefreshResult {
  const ConnectorRefreshResult({
    required this.status,
    required this.state,
    this.events = const [],
    this.issues = const [],
  });

  final ConnectorRefreshStatus status;
  final ConnectorState state;
  final List<ExternalEvent> events;
  final List<ImportIssue> issues;

  bool get hasEvents => events.isNotEmpty;
}

/// Applies the opt-in, connectivity and throttle rules around a connector.
/// Background scheduling (WorkManager) is a separate, later concern.
class ConnectorRefreshService {
  ConnectorRefreshService({
    required Map<IntegrationSource, ExternalConnector> connectors,
    Map<IntegrationSource, ConnectorState> states = const {},
    this.minInterval = const Duration(minutes: 30),
  }) : _connectors = Map.of(connectors),
       _states = Map.of(states);

  final Map<IntegrationSource, ExternalConnector> _connectors;
  final Map<IntegrationSource, ConnectorState> _states;
  final Duration minInterval;

  ConnectorState stateFor(IntegrationSource source) =>
      _states[source] ?? const ConnectorState();

  Map<IntegrationSource, ConnectorState> get states =>
      Map.unmodifiable(_states);

  Future<ConnectorRefreshResult> refresh(
    IntegrationSource source, {
    required ConnectorRequest request,
    required Future<void> Function(List<ExternalEvent> events) onEvents,
    bool manual = false,
    bool online = true,
    DateTime? now,
  }) async {
    final connector = _connectors[source];
    if (connector == null || !connector.supportsAutomaticRefresh) {
      return ConnectorRefreshResult(
        status: ConnectorRefreshStatus.unavailable,
        state: stateFor(source),
        issues: const [ImportIssue(code: 'automatic_unavailable')],
      );
    }
    final state = stateFor(source);
    if (!manual && !state.enabled) {
      return ConnectorRefreshResult(
        status: ConnectorRefreshStatus.skippedDisabled,
        state: state,
      );
    }
    if (!online) {
      return ConnectorRefreshResult(
        status: ConnectorRefreshStatus.skippedOffline,
        state: state,
      );
    }
    final at = now ?? DateTime.now().toUtc();
    final last = state.lastRefreshAt;
    if (!manual && last != null && at.difference(last) < minInterval) {
      return ConnectorRefreshResult(
        status: ConnectorRefreshStatus.skippedThrottled,
        state: state,
      );
    }

    try {
      final response = await connector.refresh(
        request.copyWith(etags: state.etags),
      );
      final issue = response.result.issues.isEmpty
          ? null
          : response.result.issues.first.code;
      final next = state.copyWith(
        lastRefreshAt: at,
        etags: response.etags.isEmpty ? state.etags : response.etags,
        lastErrorCode: issue,
        clearError: issue == null,
        lastEventCount: response.result.events.length,
      );
      _states[source] = next;
      if (response.result.events.isNotEmpty) {
        await onEvents(response.result.events);
      }
      return ConnectorRefreshResult(
        status: response.fromCache
            ? ConnectorRefreshStatus.cached
            : ConnectorRefreshStatus.refreshed,
        state: next,
        events: response.result.events,
        issues: response.result.issues,
      );
    } catch (_) {
      final next = state.copyWith(lastErrorCode: 'refresh_failed');
      _states[source] = next;
      return ConnectorRefreshResult(
        status: ConnectorRefreshStatus.failed,
        state: next,
        issues: const [ImportIssue(code: 'refresh_failed')],
      );
    }
  }

  Future<ConnectorState> setEnabled(
    IntegrationSource source,
    bool enabled,
  ) async {
    final next = stateFor(source).copyWith(enabled: enabled);
    _states[source] = next;
    return next;
  }

  /// Turns the source off and forgets its cache and error, for example when
  /// the person revokes access. It does not touch credentials (they are not
  /// stored here at all).
  Future<ConnectorState> revoke(IntegrationSource source) async {
    final next = stateFor(
      source,
    ).copyWith(enabled: false, etags: const {}, clearError: true);
    _states[source] = next;
    return next;
  }
}
