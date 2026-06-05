import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/discovery/discovery_service.dart';
import '../models/models.dart';

final discoveryServiceProvider = Provider<DiscoveryService>((ref) {
  final s = createDiscoveryService();
  s.start();
  ref.onDispose(s.stop);
  return s;
});

final discoveredHubsProvider = StreamProvider<List<HubDevice>>((ref) {
  return ref.watch(discoveryServiceProvider).hubs;
});
