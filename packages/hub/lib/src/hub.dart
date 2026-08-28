import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:uuid/uuid.dart';

import 'config.dart';
import 'discovery.dart';
import 'http_server.dart';
import 'models.dart';
import 'notifier.dart';
import 'registry.dart';
import 'reply_manager.dart';
import 'ws_hub.dart';

/// The embeddable LAN notification Hub. Used standalone (`dart run`) or inside
/// the Flutter desktop app.
class Hub {
  final HubConfig config;
  final _uuid = const Uuid();

  /// Optional callback so the embedding UI can show a pairing PIN.
  void Function(String pin, String deviceName)? onPairingPin;

  late final SessionRegistry registry;
  late final ReplyManager replies;
  late final WsHub wsHub;
  late final Notifier notifier;
  late final HubHttpServer httpServer;

  Discovery? _discovery;
  HttpServer? _server;
  String boundHost = 'localhost';

  Hub({HubConfig? config}) : config = config ?? HubConfig();

  int get port => _server?.port ?? -1;

  Future<void> start({bool enableDiscovery = true}) async {
    registry = SessionRegistry(ttl: config.sessionTtl)..startSweeper();
    // A timed-out `ask` means the agent resumed on its own: un-wait the session
    // so clients stop showing "waiting for reply" forever (PROTOCOL §4).
    replies = ReplyManager(onTimeout: registry.turnStart)..startSweeper();
    wsHub = WsHub(config: config, registry: registry, onReply: _onReply);
    wsHub.start();
    notifier = Notifier(
      config: config,
      registry: registry,
      replies: replies,
      broadcast: wsHub.broadcast,
      newId: () => _uuid.v4(),
    );
    httpServer = HubHttpServer(
      config: config,
      registry: registry,
      notifier: notifier,
      replies: replies,
      wsHub: wsHub,
      infoProvider: info,
      onPairingPin: onPairingPin,
    );

    _server = await _bind(httpServer.build());
    boundHost = await _firstLanIpv4() ?? 'localhost';
    wsHub.host = boundHost;

    if (enableDiscovery) {
      _discovery = Discovery(config: config, infoProvider: info);
      registry.changes.listen((_) => _discovery?.announceNow());
      await _discovery!.start();
    }
  }

  void _onReply(String requestId, String text) {
    final res = replies.submit(requestId, text);
    if (res.ok) {
      if (res.sessionId != null) {
        registry.turnStart(res.sessionId!);
      }
      wsHub.broadcast({'type': 'reply_consumed', 'requestId': requestId});
    }
  }

  Future<HttpServer> _bind(Handler handler) async {
    for (var p = config.preferredPort; p <= config.maxPort; p++) {
      try {
        return await shelf_io.serve(handler, InternetAddress.anyIPv4, p);
      } on SocketException {
        continue;
      }
    }
    throw StateError(
      'No free port in ${config.preferredPort}-${config.maxPort}',
    );
  }

  Map<String, dynamic> info() => {
        'protocol': kProtocol,
        'alias': config.alias,
        'deviceType': 'desktop',
        'host': boundHost,
        'hubPort': port,
        'wsPath': HubConfig.wsPath,
        'fingerprint': config.fingerprint,
        'sessionCount': registry.sessions.length,
        'sessionsDigest': _digest(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      };

  String _digest() {
    final ids = registry.sessions.map((s) => '${s.sessionId}:${s.state}').toList()..sort();
    return ids.join('|').hashCode.toRadixString(16);
  }

  Future<String?> _firstLanIpv4() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final i in ifaces) {
        for (final a in i.addresses) {
          if (!a.isLoopback) return a.address;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> stop() async {
    await _discovery?.stop();
    await _server?.close(force: true);
    await wsHub.dispose();
    await registry.dispose();
    replies.dispose();
  }
}
