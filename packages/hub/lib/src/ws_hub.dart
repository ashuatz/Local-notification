import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'config.dart';
import 'models.dart';
import 'registry.dart';

/// Manages connected client WebSockets and fans out events.
class WsHub {
  final HubConfig config;
  final SessionRegistry registry;
  final void Function(String requestId, String text) onReply;

  /// Advertised host (set by Hub after binding).
  String host = 'localhost';

  final _clients = <WebSocketChannel>{};
  StreamSubscription<RegistryChange>? _regSub;

  WsHub({required this.config, required this.registry, required this.onReply});

  Handler get handler =>
      webSocketHandler((WebSocketChannel webSocket, String? _) => _onConnect(webSocket));

  void start() {
    _regSub = registry.changes.listen((c) {
      switch (c.kind) {
        case RegistryChangeKind.added:
          broadcast({'type': 'session_added', 'session': c.session!.toJson()});
        case RegistryChangeKind.updated:
          broadcast({'type': 'session_updated', 'session': c.session!.toJson()});
        case RegistryChangeKind.removed:
          broadcast({'type': 'session_removed', 'sessionId': c.sessionId});
      }
    });
  }

  void _onConnect(WebSocketChannel ws) {
    _clients.add(ws);
    _send(ws, {
      'type': 'hello',
      'protocol': kProtocol,
      'host': host,
      'alias': config.alias,
      'hubVersion': '1.0.0',
    });
    _send(ws, {
      'type': 'snapshot',
      'sessions': registry.sessions.map((s) => s.toJson()).toList(),
    });
    ws.stream.listen(
      (data) => _onMessage(ws, data),
      onDone: () => _clients.remove(ws),
      onError: (_) => _clients.remove(ws),
      cancelOnError: true,
    );
  }

  void _onMessage(WebSocketChannel ws, Object? data) {
    Map<String, dynamic>? msg;
    try {
      msg = jsonDecode(data as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'ping':
        _send(ws, {'type': 'pong'});
      case 'reply':
        final rid = msg['requestId'];
        final text = msg['text'];
        if (rid is String && text is String) onReply(rid, text);
    }
  }

  void broadcast(Map<String, dynamic> event) {
    final msg = jsonEncode(event);
    for (final ws in _clients.toList()) {
      try {
        ws.sink.add(msg);
      } catch (_) {
        _drop(ws);
      }
    }
  }

  void _send(WebSocketChannel ws, Map<String, dynamic> map) {
    try {
      ws.sink.add(jsonEncode(map));
    } catch (_) {
      _drop(ws);
    }
  }

  void _drop(WebSocketChannel ws) {
    _clients.remove(ws);
    try {
      ws.sink.close();
    } catch (_) {}
  }

  int get clientCount => _clients.length;

  Future<void> dispose() async {
    await _regSub?.cancel();
    for (final ws in _clients.toList()) {
      try {
        await ws.sink.close();
      } catch (_) {}
    }
    _clients.clear();
  }
}
