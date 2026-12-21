import 'dart:convert';

import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/import_issue.dart';
import 'package:streak/features/integrations/services/external_connector.dart';

class ChessComHttpResponse {
  const ChessComHttpResponse({
    required this.statusCode,
    required this.body,
    this.etag,
  });

  final int statusCode;
  final List<int> body;
  final String? etag;
}

/// Injected so tests use fixtures and the app can add a cached, rate-limited
/// HTTP client without putting network code in the parser.
abstract interface class ChessComFetcher {
  Future<ChessComHttpResponse> get(Uri url, {String? etag});
}

/// Official Published-Data API only:
/// https://api.chess.com/pub/player/{username}/games/{yyyy}/{mm}
class ChessComConnector implements ExternalConnector {
  ChessComConnector({ChessComFetcher? fetcher}) : _fetcher = fetcher;

  final ChessComFetcher? _fetcher;
  final Map<String, _CachedArchive> _cache = {};

  @override
  IntegrationSource get source => IntegrationSource.chessCom;

  @override
  String get displayName => 'Chess.com';

  @override
  bool get supportsAutomaticRefresh => _fetcher != null;

  @override
  ExternalConnectorResult parse(List<int> bytes) {
    final text = utf8.decode(bytes, allowMalformed: true);
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return const ExternalConnectorResult(
        issues: [ImportIssue(code: 'not_json')],
      );
    }
    final games = switch (decoded) {
      {'games': final List list} => list,
      final List list => list,
      {'url': _} => [decoded],
      _ => null,
    };
    if (games == null) {
      return const ExternalConnectorResult(
        issues: [ImportIssue(code: 'not_chesscom_json')],
      );
    }

    final events = <ExternalEvent>[];
    final issues = <ImportIssue>[];
    final seen = <String>{};
    for (var index = 0; index < games.length; index++) {
      final raw = games[index];
      if (raw is! Map) {
        issues.add(ImportIssue(code: 'bad_game', row: index + 1));
        continue;
      }
      final game = Map<String, dynamic>.from(raw);
      final event = _eventOf(game);
      if (event == null) {
        issues.add(ImportIssue(code: 'bad_game', row: index + 1));
        continue;
      }
      if (seen.add(event.externalId)) events.add(event);
    }
    return ExternalConnectorResult(events: events, issues: issues);
  }

  ExternalEvent? _eventOf(Map<String, dynamic> game) {
    final end = (game['end_time'] as num?)?.toInt();
    if (end == null || end <= 0) return null;
    final white = game['white'] is Map
        ? '${(game['white'] as Map)['username'] ?? ''}'
        : '';
    final black = game['black'] is Map
        ? '${(game['black'] as Map)['username'] ?? ''}'
        : '';
    final url = (game['url'] ?? '') as String;
    final uuid = (game['uuid'] ?? '') as String;
    final externalId = url.isNotEmpty
        ? url.split('/').last
        : uuid.isNotEmpty
        ? uuid
        : 'end:$end:$white:$black';
    final at = DateTime.fromMillisecondsSinceEpoch(end * 1000, isUtc: true);
    return ExternalEvent(
      source: IntegrationSource.chessCom,
      externalId: externalId,
      occurredAt: at,
      utcOffsetMinutes: at.toLocal().timeZoneOffset.inMinutes,
      kind: 'game',
      metrics: {IntegrationMetric.games.id: 1},
    );
  }

  @override
  Future<ConnectorResponse> refresh(ConnectorRequest request) async {
    final fetcher = _fetcher;
    if (fetcher == null) {
      throw UnsupportedError('No Chess.com fetcher is configured');
    }
    final username = request.username.trim();
    if (username.isEmpty) {
      return const ConnectorResponse(
        result: ExternalConnectorResult(
          issues: [ImportIssue(code: 'missing_username')],
        ),
      );
    }
    final now = DateTime.now().toUtc();
    final year = int.tryParse(request.params['year'] ?? '') ?? now.year;
    final month = int.tryParse(request.params['month'] ?? '') ?? now.month;
    if (year < 2007 || month < 1 || month > 12) {
      return const ConnectorResponse(
        result: ExternalConnectorResult(
          issues: [ImportIssue(code: 'bad_month')],
        ),
      );
    }
    final url = Uri.parse(
      'https://api.chess.com/pub/player/${Uri.encodeComponent(username)}/'
      'games/$year/${month.toString().padLeft(2, '0')}',
    );
    final cacheKey = url.toString();
    final cached = _cache[cacheKey];
    final response = await fetcher.get(url, etag: cached?.etag);

    if (response.statusCode == 304 && cached != null) {
      return ConnectorResponse(
        result: cached.result,
        etags: {cacheKey: cached.etag},
        statusCode: 304,
        fromCache: true,
      );
    }
    if (response.statusCode == 429) {
      return const ConnectorResponse(
        result: ExternalConnectorResult(
          issues: [ImportIssue(code: 'rate_limited')],
        ),
        statusCode: 429,
      );
    }
    if (response.statusCode != 200) {
      return ConnectorResponse(
        result: ExternalConnectorResult(
          issues: [
            ImportIssue(code: 'http_error', value: '${response.statusCode}'),
          ],
        ),
        statusCode: response.statusCode,
      );
    }
    final etag = response.etag;
    if (etag != null && cached != null && etag == cached.etag) {
      return ConnectorResponse(
        result: cached.result,
        etags: {cacheKey: etag},
        statusCode: 200,
        fromCache: true,
      );
    }
    final parsed = parse(response.body);
    if (etag != null) {
      _cache[cacheKey] = _CachedArchive(etag: etag, result: parsed);
    }
    return ConnectorResponse(
      result: parsed,
      etags: {if (etag != null) cacheKey: etag},
      statusCode: 200,
    );
  }
}

class _CachedArchive {
  const _CachedArchive({required this.etag, required this.result});

  final String etag;
  final ExternalConnectorResult result;
}
