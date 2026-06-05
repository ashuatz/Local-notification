import 'hub_server_controller_stub.dart'
    if (dart.library.io) 'hub_server_controller_io.dart' as impl;

/// Runtime info for an embedded Hub the desktop app is hosting.
class HubRuntime {
  final String host;
  final int port;
  final String token;
  final String fingerprint;
  final String alias;
  const HubRuntime({
    required this.host,
    required this.port,
    required this.token,
    required this.fingerprint,
    required this.alias,
  });

  /// Short disambiguating tag (LocalSend-style "#1a2b").
  String get tag => fingerprint.replaceAll('-', '').padRight(4, '0').substring(0, 4);

  HubRuntime withAlias(String a) => HubRuntime(
        host: host, port: port, token: token, fingerprint: fingerprint, alias: a,
      );
}

/// Hosts the embedded Hub on desktop. On web / mobile this is a no-op
/// (start() returns null) and the app acts purely as a remote client.
abstract class HubServerController {
  /// Starts the Hub if this platform can host one; returns its runtime, else null.
  Future<HubRuntime?> start();
  Future<void> stop();

  /// Rename the hosted device; persists and re-announces. Returns the new runtime.
  Future<HubRuntime?> setAlias(String alias);

  /// Pairing PINs requested by remote devices (for the UI to display).
  Stream<PairingRequest> get pairingRequests;
}

class PairingRequest {
  final String pin;
  final String deviceName;
  const PairingRequest(this.pin, this.deviceName);
}

HubServerController createHubServerController() => impl.createImpl();
