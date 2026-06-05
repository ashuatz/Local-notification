import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/models.dart';

/// Persistent WebSocket client to a Hub with exponential-backoff reconnect.
/// Emits decoded JSON frames on [events] and a connection-up/down signal on
/// [connected].
class WsClient {
  final HubEndpoint endpoint;
  WebSocketChannel? _ch;
  StreamSubscription? _sub;
  Timer? _ping;
  Timer? _reconnect;
  bool _closed = false;
  int _attempt = 0;

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final _connected = StreamController<bool>.broadcast();

  WsClient(this.endpoint);

  Stream<Map<String, dynamic>> get events => _events.stream;
  Stream<bool> get connected => _connected.stream;

  void start() {
    _closed = false;
    _open();
  }

  void _open() {
    _ping?.cancel(); // always clear any prior timer, even if connect throws below
    try {
      _ch = WebSocketChannel.connect(Uri.parse(endpoint.wsUrl));
    } catch (_) {
      _scheduleReconnect();
      return;
    }
    _sub = _ch!.stream.listen(
      (data) {
        _attempt = 0;
        try {
          final msg = jsonDecode(data as String);
          if (msg is Map<String, dynamic>) {
            if (msg['type'] == 'hello') _connected.add(true);
            _events.add(msg);
          }
        } catch (_) {/* ignore non-JSON */}
      },
      onDone: _onDisconnect,
      onError: (_) => _onDisconnect(),
      cancelOnError: true,
    );
    _ping = Timer.periodic(const Duration(seconds: 20), (_) => send({'type': 'ping'}));
  }

  void _onDisconnect() {
    _ping?.cancel();
    _connected.add(false);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_closed) return;
    final delay = min(30, pow(2, _attempt).toInt()).clamp(1, 30);
    _attempt++;
    _reconnect?.cancel();
    _reconnect = Timer(Duration(seconds: delay), _open);
  }

  void send(Map<String, dynamic> m) {
    try {
      _ch?.sink.add(jsonEncode(m));
    } catch (_) {/* will reconnect */}
  }

  void sendReply(String requestId, String text) =>
      send({'type': 'reply', 'requestId': requestId, 'text': text});

  Future<void> close() async {
    _closed = true;
    _ping?.cancel();
    _reconnect?.cancel();
    await _sub?.cancel();
    try {
      await _ch?.sink.close();
    } catch (_) {}
    await _events.close();
    await _connected.close();
  }
}
