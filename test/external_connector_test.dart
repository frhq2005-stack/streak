import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/services/chesscom_connector.dart';
import 'package:streak/features/integrations/services/external_connector.dart';
import 'package:streak/features/integrations/services/gymmane_connector.dart';

const _gymCsv =
    'date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,'
    'distance_km,duration_s,set_type,rpe,rir,note\n'
    '2026-03-01,Squat,quads,1,5,100,500,120,,,normal,,\n';

const _chessJson = '''
{"games": [
  {"url": "https://www.chess.com/game/live/123", "uuid": "u1",
   "end_time": 1767225600, "time_class": "blitz",
   "white": {"username": "me"}, "black": {"username": "you"}},
  {"url": "https://www.chess.com/game/live/124", "uuid": "u2",
   "end_time": 1767225700,
   "white": {"username": "me"}, "black": {"username": "x"}},
  {"url": "https://www.chess.com/game/live/125"}
]}
''';

class _FakeFetcher implements ChessComFetcher {
  _FakeFetcher(this.responses);

  final List<ChessComHttpResponse> responses;
  final List<String?> etags = [];
  int calls = 0;

  @override
  Future<ChessComHttpResponse> get(Uri url, {String? etag}) async {
    etags.add(etag);
    final response = responses[calls.clamp(0, responses.length - 1)];
    calls++;
    return response;
  }
}

void _contract(
  ExternalConnector connector,
  List<int> good,
  List<int> bad,
) {
  group('${connector.displayName} contract', () {
    test('a repeated import has the same stable ids', () {
      final first = connector.parse(good).events.map((e) => e.idempotencyKey);
      final second = connector.parse(good).events.map((e) => e.idempotencyKey);
      expect(second, first);
    });

    test('garbage is reported, not thrown', () {
      final result = connector.parse(bad);
      expect(result.events, isEmpty);
      expect(result.issues, isNotEmpty);
    });

    test('events carry their source and no credentials', () {
      for (final event in connector.parse(good).events) {
        expect(event.source, connector.source);
        expect(event.idempotencyKey, startsWith('${connector.source.id}:'));
        expect(event.toMap().toString(), isNot(contains('token')));
      }
    });
  });
}

void main() {
  _contract(
    const GymManeConnector(),
    utf8.encode(_gymCsv),
    utf8.encode('name,age\nAda,36\n'),
  );
  _contract(
    ChessComConnector(),
    utf8.encode(_chessJson),
    utf8.encode('not json'),
  );

  test('GymMane has no automatic refresh and says so', () async {
    const connector = GymManeConnector();
    expect(connector.supportsAutomaticRefresh, isFalse);
    expect(
      () => connector.refresh(const ConnectorRequest()),
      throwsA(isA<UnsupportedError>()),
    );
  });

  test('Chess.com parses the official archive shape', () {
    final result = ChessComConnector().parse(utf8.encode(_chessJson));

    expect(result.events, hasLength(2));
    expect(result.events.map((e) => e.externalId), ['123', '124']);
    expect(result.issues.single.code, 'bad_game');
    expect(
      result.events.first.metric(IntegrationMetric.games),
      1,
    );
  });

  test('Chess.com caches by ETag and serves 304 from the cache', () async {
    final fetcher = _FakeFetcher([
      ChessComHttpResponse(
        statusCode: 200,
        body: utf8.encode(_chessJson),
        etag: '"v1"',
      ),
      const ChessComHttpResponse(statusCode: 304, body: []),
    ]);
    final connector = ChessComConnector(fetcher: fetcher);

    final first = await connector.refresh(
      const ConnectorRequest(
        username: 'me',
        params: {'year': '2026', 'month': '1'},
      ),
    );
    final second = await connector.refresh(
      const ConnectorRequest(
        username: 'me',
        params: {'year': '2026', 'month': '1'},
      ),
    );

    expect(first.result.events, hasLength(2));
    expect(second.fromCache, isTrue);
    expect(second.result.events, hasLength(2));
    expect(fetcher.etags, [null, '"v1"']);
  });

  test('Chess.com reports rate limits and HTTP errors', () async {
    final limited = ChessComConnector(
      fetcher: _FakeFetcher([
        const ChessComHttpResponse(statusCode: 429, body: []),
      ]),
    );
    final limitedResult = await limited.refresh(
      const ConnectorRequest(username: 'me'),
    );
    expect(limitedResult.result.issues.single.code, 'rate_limited');

    final broken = ChessComConnector(
      fetcher: _FakeFetcher([
        const ChessComHttpResponse(statusCode: 500, body: []),
      ]),
    );
    final brokenResult = await broken.refresh(
      const ConnectorRequest(username: 'me'),
    );
    expect(brokenResult.result.issues.single.code, 'http_error');
    expect(brokenResult.result.issues.single.value, '500');
  });

  test('Chess.com needs a username before it builds a URL', () async {
    final connector = ChessComConnector(
      fetcher: _FakeFetcher([
        const ChessComHttpResponse(statusCode: 200, body: []),
      ]),
    );

    final result = await connector.refresh(const ConnectorRequest());

    expect(result.result.issues.single.code, 'missing_username');
  });
}
