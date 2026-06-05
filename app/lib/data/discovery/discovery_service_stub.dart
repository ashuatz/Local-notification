import '../../models/models.dart';
import 'discovery_service.dart';

/// No-op for web / platforms without raw UDP multicast.
class NoopDiscoveryService implements DiscoveryService {
  @override
  Stream<List<HubDevice>> get hubs => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

DiscoveryService createImpl() => NoopDiscoveryService();
