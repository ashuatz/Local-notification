import 'hub_server_controller.dart';

/// Web / non-io: never hosts a Hub.
class NoopHubServerController implements HubServerController {
  @override
  Future<HubRuntime?> start() async => null;
  @override
  Future<void> stop() async {}
  @override
  Future<HubRuntime?> setAlias(String alias) async => null;
  @override
  Stream<PairingRequest> get pairingRequests => const Stream.empty();
}

HubServerController createImpl() => NoopHubServerController();
