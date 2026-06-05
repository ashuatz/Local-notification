import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'config.dart';
import 'models.dart';

/// LocalSend-style UDP multicast presence. The Hub announces its [HubInfo]
/// periodically + on demand, and (for completeness) listens, dropping any
/// datagram whose protocol != cln/1.
class Discovery {
  final HubConfig config;
  final Map<String, dynamic> Function() infoProvider;
  RawDatagramSocket? _socket;
  Timer? _timer;
  Timer? _debounce;

  Discovery({required this.config, required this.infoProvider});

  Future<void> start() async {
    _socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      config.discoveryPort,
      reuseAddress: true,
    );
    final s = _socket!;
    s.broadcastEnabled = true;
    s.multicastLoopback = true;
    try {
      s.joinMulticast(InternetAddress(config.multicastGroup));
    } catch (_) {
      // multicast may be unavailable on some interfaces; announce still works.
    }
    s.listen(_onEvent);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _announce());
    _announce();
  }

  void _onEvent(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final dg = _socket?.receive();
    if (dg == null) return;
    try {
      final msg = jsonDecode(utf8.decode(dg.data));
      if (msg is! Map || msg['protocol'] != kProtocol) return;
      // Host hub ignores peer announcements; clients consume them.
    } catch (_) {
      // not a cln/1 datagram → drop
    }
  }

  /// Announce immediately, debounced to ~1s when triggered by frequent changes.
  void announceNow() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 1), _announce);
  }

  void _announce() {
    final s = _socket;
    if (s == null) return;
    try {
      final data = utf8.encode(jsonEncode(infoProvider()));
      s.send(data, InternetAddress(config.multicastGroup), config.discoveryPort);
    } catch (_) {}
  }

  Future<void> stop() async {
    _timer?.cancel();
    _debounce?.cancel();
    _socket?.close();
    _socket = null;
  }
}
