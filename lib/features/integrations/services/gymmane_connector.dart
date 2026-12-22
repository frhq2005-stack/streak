import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/services/external_connector.dart';
import 'package:streak/features/integrations/services/gymmane_import.dart';

/// GymMane is offline-first and publishes no sync API. Its CSV export (or a
/// ZIP containing it) is the official, user-authorized interface.
class GymManeConnector implements ExternalConnector {
  const GymManeConnector();

  @override
  IntegrationSource get source => IntegrationSource.gymMane;

  @override
  String get displayName => 'GymMane';

  @override
  bool get supportsAutomaticRefresh => false;

  @override
  ExternalConnectorResult parse(List<int> bytes) {
    final result = GymManeImport.parse(bytes);
    return ExternalConnectorResult(
      events: result.events,
      issues: result.issues,
    );
  }

  @override
  Future<ConnectorResponse> refresh(ConnectorRequest request) async {
    throw UnsupportedError(
      'GymMane has no official sync API. Import its CSV export instead.',
    );
  }
}
