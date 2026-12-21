import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/import_issue.dart';

/// Everything a connector may ask for. Credentials are passed in memory and
/// are never written to an operation, a log or another device.
class ConnectorRequest {
  const ConnectorRequest({
    this.username = '',
    this.credentials = const {},
    this.since,
    this.params = const {},
    this.etags = const {},
  });

  final String username;
  final Map<String, String> credentials;
  final DateTime? since;
  final Map<String, String> params;
  final Map<String, String> etags;

  ConnectorRequest copyWith({
    String? username,
    Map<String, String>? credentials,
    DateTime? since,
    Map<String, String>? params,
    Map<String, String>? etags,
  }) => ConnectorRequest(
    username: username ?? this.username,
    credentials: credentials ?? this.credentials,
    since: since ?? this.since,
    params: params ?? this.params,
    etags: etags ?? this.etags,
  );
}

class ExternalConnectorResult {
  const ExternalConnectorResult({
    this.events = const [],
    this.issues = const [],
  });

  final List<ExternalEvent> events;
  final List<ImportIssue> issues;

  bool get hasEvents => events.isNotEmpty;
}

class ConnectorResponse {
  const ConnectorResponse({
    required this.result,
    this.etags = const {},
    this.statusCode,
    this.fromCache = false,
  });

  final ExternalConnectorResult result;
  final Map<String, String> etags;
  final int? statusCode;
  final bool fromCache;
}

/// The extension point for habit apps with an official API or an
/// user-authorized export. Implementations must not scrape private endpoints,
/// bypass permissions or touch credentials they were not given.
abstract interface class ExternalConnector {
  IntegrationSource get source;
  String get displayName;
  bool get supportsAutomaticRefresh;

  /// Parses a file the person picked. Must report bad input as issues, never
  /// throw for one malformed row.
  ExternalConnectorResult parse(List<int> bytes);

  /// Fetches fresh data when the source has an official API. Throws
  /// [UnsupportedError] when [supportsAutomaticRefresh] is false.
  Future<ConnectorResponse> refresh(ConnectorRequest request);
}
