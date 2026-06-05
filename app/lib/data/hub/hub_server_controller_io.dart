import 'dart:async';
import 'dart:io';

import 'package:cln_hub/hub.dart' as cln;

import 'hub_server_controller.dart';

/// Desktop (Windows/macOS/Linux) hosts the embedded Hub in-process. Mobile
/// (Android/iOS) does not host — it acts as a remote client only.
class IoHubServerController implements HubServerController {
  cln.Hub? _hub;
  final _pairing = StreamController<PairingRequest>.broadcast();

  bool get _canHost => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  Stream<PairingRequest> get pairingRequests => _pairing.stream;

  @override
  Future<HubRuntime?> start() async {
    if (!_canHost || _hub != null) return _runtime();
    final id = cln.loadOrCreateIdentity();
    final hub = cln.Hub(
      config: cln.HubConfig(
        alias: id.alias,
        token: id.token,
        fingerprint: id.fingerprint,
      ),
    );
    hub.onPairingPin = (pin, device) {
      if (!_pairing.isClosed) _pairing.add(PairingRequest(pin, device));
    };
    await hub.start(enableDiscovery: true);
    _hub = hub;
    return _runtime();
  }

  HubRuntime? _runtime() {
    final h = _hub;
    if (h == null) return null;
    return HubRuntime(
      host: '127.0.0.1',
      port: h.port,
      token: h.config.token,
      fingerprint: h.config.fingerprint,
      alias: h.config.alias,
    );
  }

  @override
  Future<HubRuntime?> setAlias(String alias) async {
    final h = _hub;
    if (h == null) return null;
    final id = cln.saveAlias(alias);
    h.config.alias = id.alias; // announcements + WS hello read this live
    return _runtime();
  }

  @override
  Future<void> stop() async {
    await _hub?.stop();
    _hub = null;
    if (!_pairing.isClosed) await _pairing.close();
  }
}

HubServerController createImpl() => IoHubServerController();
