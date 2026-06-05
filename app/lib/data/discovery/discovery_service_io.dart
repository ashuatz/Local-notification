import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/protocol.dart';
import '../../models/models.dart';
import 'discovery_service.dart';

/// LocalSend-style UDP multicast discovery (group 224.0.0.167:53318).
/// Listens for cln/1 Hub announcements, dedups by fingerprint, prunes stale.
///
/// NOTE: on Android a WifiManager.MulticastLock must be held to receive
/// multicast — wired via a platform channel in a later milestone. Windows/Linux
/// desktop need no lock.
class UdpDiscoveryService implements DiscoveryService {
  static const _group = '224.0.0.167';
  static const _port = 53318;
  static const _staleMs = 15000;

  RawDatagramSocket? _sock;
  StreamSubscription<RawSocketEvent>? _listenSub;
  Timer? _prune;
  final _hubs = <String, HubDevice>{};
  final _ctrl = StreamController<List<HubDevice>>.broadcast();

  @override
  Stream<List<HubDevice>> get hubs => _ctrl.stream;

  @override
  Future<void> start() async {
    if (_sock != null) return;
    try {
      _sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _port, reuseAddress: true);
    } catch (_) {
      return; // port busy or unavailable; discovery silently off
    }
    final s = _sock!;
    s.multicastLoopback = true; // so the host PC discovers its own Hub ("this PC")
    try {
      s.joinMulticast(InternetAddress(_group));
    } catch (_) {/* some interfaces disallow join; unicast/announce may still arrive */}
    _listenSub = s.listen(_onEvent);
    _prune = Timer.periodic(const Duration(seconds: 5), (_) => _pruneStale());
  }

  void _onEvent(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final dg = _sock?.receive();
    if (dg == null) return;
    try {
      final msg = jsonDecode(utf8.decode(dg.data));
      if (msg is! Map || msg['protocol'] != Cln.protocol) return;
      final dev = HubDevice.fromAnnouncement(
        Map<String, dynamic>.from(msg),
        fallbackHost: dg.address.address,
        now: DateTime.now().millisecondsSinceEpoch,
      );
      _hubs[dev.key] = dev;
      _emit();
    } catch (_) {/* not a cln/1 datagram */}
  }

  void _pruneStale() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = _hubs.length;
    _hubs.removeWhere((_, v) => now - v.lastSeen > _staleMs);
    if (_hubs.length != before) _emit();
  }

  void _emit() {
    if (_ctrl.isClosed) return;
    final list = _hubs.values.toList()..sort((a, b) => a.alias.compareTo(b.alias));
    _ctrl.add(list);
  }

  @override
  Future<void> stop() async {
    _prune?.cancel();
    await _listenSub?.cancel();
    _listenSub = null;
    _sock?.close();
    _sock = null;
    if (!_ctrl.isClosed) await _ctrl.close();
  }
}

DiscoveryService createImpl() => UdpDiscoveryService();
