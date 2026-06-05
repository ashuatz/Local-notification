import '../../models/models.dart';
import 'discovery_service_stub.dart'
    if (dart.library.io) 'discovery_service_io.dart' as impl;

/// Discovers Hubs on the LAN. Emits the full current list on each change.
/// Web/unsupported targets get a no-op via the conditional import.
abstract class DiscoveryService {
  Stream<List<HubDevice>> get hubs;
  Future<void> start();
  Future<void> stop();
}

DiscoveryService createDiscoveryService() => impl.createImpl();
