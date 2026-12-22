import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/import_issue.dart';
import 'package:streak/features/integrations/services/connector_refresh.dart';
import 'package:streak/features/integrations/services/external_connector.dart';

class _FakeConnector implements ExternalConnector {
  _FakeConnector(this.responses);

  final List<ConnectorResponse> responses;
  int calls = 0;
  ConnectorRequest? lastRequest;

  @override
  IntegrationSource get source => IntegrationSource.chessCom;

  @override
  String get displayName => 'Fake';

  @override
  bool get supportsAutomaticRefresh => true;

  @override
  ExternalConnectorResult parse(List<int> bytes) =>
      const ExternalConnectorResult();

  @override
  Future<ConnectorResponse> refresh(ConnectorRequest request) async {
    lastRequest = request;
    final response = responses[calls.clamp(0, responses.length - 1)];
    calls++;
    return response;
  }
}

ExternalEvent _event(String id) => ExternalEvent(
  source: IntegrationSource.chessCom,
  externalId: id,
  occurredAt: DateTime.utc(2026, 1, 1),
);

void main() {
  test('refresh is skipped when disabled or offline', () async {
    final connector = _FakeConnector([
      const ConnectorResponse(result: ExternalConnectorResult()),
    ]);
    final service = ConnectorRefreshService(
      connectors: {IntegrationSource.chessCom: connector},
    );

    final disabled = await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (_) async {},
    );
    expect(disabled.status, ConnectorRefreshStatus.skippedDisabled);

    await service.setEnabled(IntegrationSource.chessCom, true);
    final offline = await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (_) async {},
      online: false,
    );
    expect(offline.status, ConnectorRefreshStatus.skippedOffline);
    expect(connector.calls, 0);
  });

  test('an enabled refresh delivers events once and then throttles', () async {
    final connector = _FakeConnector([
      ConnectorResponse(
        result: ExternalConnectorResult(events: [_event('g1')]),
        etags: const {'url': 'v1'},
      ),
      ConnectorResponse(
        result: ExternalConnectorResult(events: [_event('g1')]),
        fromCache: true,
      ),
    ]);
    final service = ConnectorRefreshService(
      connectors: {IntegrationSource.chessCom: connector},
      minInterval: const Duration(minutes: 30),
    );
    await service.setEnabled(IntegrationSource.chessCom, true);
    final now = DateTime.utc(2026, 1, 1, 12);
    var delivered = 0;

    final first = await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (events) async => delivered += events.length,
      now: now,
    );
    final throttled = await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (_) async {},
      now: now.add(const Duration(minutes: 5)),
    );

    expect(first.status, ConnectorRefreshStatus.refreshed);
    expect(first.hasEvents, isTrue);
    expect(delivered, 1);
    expect(throttled.status, ConnectorRefreshStatus.skippedThrottled);
    expect(connector.calls, 1);
    expect(service.stateFor(IntegrationSource.chessCom).etags, {'url': 'v1'});

    await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (_) async {},
      manual: true,
      now: now.add(const Duration(minutes: 10)),
    );
    expect(connector.lastRequest!.etags, {'url': 'v1'});
  });

  test('manual refresh bypasses the throttle and can use the cache', () async {
    final connector = _FakeConnector([
      const ConnectorResponse(result: ExternalConnectorResult()),
      const ConnectorResponse(
        result: ExternalConnectorResult(),
        fromCache: true,
      ),
    ]);
    final service = ConnectorRefreshService(
      connectors: {IntegrationSource.chessCom: connector},
    );
    final now = DateTime.utc(2026, 1, 1, 12);
    await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (_) async {},
      manual: true,
      now: now,
    );

    final second = await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (_) async {},
      manual: true,
      now: now,
    );

    expect(second.status, ConnectorRefreshStatus.cached);
    expect(connector.calls, 2);
  });

  test('a reported issue is kept as the last error', () async {
    final connector = _FakeConnector([
      const ConnectorResponse(
        result: ExternalConnectorResult(
          issues: [ImportIssue(code: 'rate_limited')],
        ),
        statusCode: 429,
      ),
    ]);
    final service = ConnectorRefreshService(
      connectors: {IntegrationSource.chessCom: connector},
    );

    final result = await service.refresh(
      IntegrationSource.chessCom,
      request: const ConnectorRequest(username: 'me'),
      onEvents: (_) async {},
      manual: true,
    );

    expect(result.status, ConnectorRefreshStatus.refreshed);
    expect(result.state.lastErrorCode, 'rate_limited');
  });

  test('revoke disables the source and clears cached etags', () async {
    final service = ConnectorRefreshService(
      connectors: {
        IntegrationSource.chessCom: _FakeConnector([
          const ConnectorResponse(result: ExternalConnectorResult()),
        ]),
      },
      states: {
        IntegrationSource.chessCom: const ConnectorState(
          enabled: true,
          etags: {'url': 'v1'},
          lastErrorCode: 'http_error',
        ),
      },
    );

    final state = await service.revoke(IntegrationSource.chessCom);

    expect(state.enabled, isFalse);
    expect(state.etags, isEmpty);
    expect(state.lastErrorCode, isNull);
    expect(state.toMap().keys, isNot(contains('token')));
  });
}
