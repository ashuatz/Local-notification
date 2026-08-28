import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import 'config.dart';
import 'models.dart';
import 'notifier.dart';
import 'registry.dart';
import 'reply_manager.dart';
import 'ws_hub.dart';

const _jsonHeaders = {'content-type': 'application/json'};

Response _json(Object body, {int status = 200}) =>
    Response(status, body: jsonEncode(body), headers: _jsonHeaders);

class _Pairing {
  final String pin;
  final String deviceName;
  final int expiresMs;
  _Pairing(this.pin, this.deviceName, this.expiresMs);
}

/// Builds the shelf [Handler] wiring all cln/1 HTTP + WebSocket routes.
class HubHttpServer {
  final HubConfig config;
  final SessionRegistry registry;
  final Notifier notifier;
  final ReplyManager replies;
  final WsHub wsHub;
  final Map<String, dynamic> Function() infoProvider;

  /// Called when a remote device requests pairing; the embedding UI shows the
  /// PIN to the user. For standalone runs it is printed to stdout.
  final void Function(String pin, String deviceName)? onPairingPin;

  final _pairings = <String, _Pairing>{};
  final _rng = Random.secure();

  HubHttpServer({
    required this.config,
    required this.registry,
    required this.notifier,
    required this.replies,
    required this.wsHub,
    required this.infoProvider,
    this.onPairingPin,
  });

  Handler build() {
    final r = Router();
    const b = HubConfig.basePath;

    r.get('$b/health', (Request req) {
      return _json({'ok': true, 'protocol': kProtocol, 'uptimeSec': _uptimeSec()});
    });
    r.get('$b/info', (Request req) => _json(infoProvider()));
    r.post('$b/register', (Request req) async {
      // LocalSend-style subnet-scan fallback: just reply with our own info.
      return _json(infoProvider());
    });

    r.get('$b/sessions', (Request req) {
      return _json({
        'protocol': kProtocol,
        'sessions': registry.sessions.map((s) => s.toJson()).toList(),
      });
    });

    r.post('$b/sessions/register', (Request req) async {
      final body = await _body(req);
      if (body == null) return _json({'ok': false, 'error': 'bad_request'}, status: 400);
      final id = body['sessionId']?.toString();
      if (id == null) return _json({'ok': false, 'error': 'missing_sessionId'}, status: 400);
      final now = DateTime.now().millisecondsSinceEpoch;
      registry.register(Session(
        sessionId: id,
        label: (body['label'] ?? id).toString(),
        agent: Agent.normalize(body['agent']),
        projectDir: (body['projectDir'] ?? '').toString(),
        pid: (body['pid'] is num) ? (body['pid'] as num).toInt() : 0,
        startedAt: (body['startedAt'] is num) ? (body['startedAt'] as num).toInt() : now,
        lastSeen: now,
      ));
      return _json({'ok': true, 'heartbeatSec': 15});
    });

    r.post('$b/sessions/heartbeat', (Request req) async {
      final body = await _body(req);
      if (body == null) return _json({'ok': false, 'error': 'bad_request'}, status: 400);

      final id = body['sessionId']?.toString();
      if (id == null) return _json({'ok': false, 'error': 'unknown_session'}, status: 404);

      // A heartbeat is a coarse liveness ping; it must not clear `waiting`
      // while the Hub still holds an open reply request for this session.
      final ok = registry.heartbeat(
        id,
        body['state']?.toString(),
        hasOpenReply: replies.hasOpenRequestFor(id),
      );
      if (!ok) return _json({'ok': false, 'error': 'unknown_session'}, status: 404);

      return _json({'ok': true});
    });

    r.post('$b/sessions/deregister', (Request req) async {
      final body = await _body(req);
      final id = body?['sessionId']?.toString();
      if (id != null) registry.deregister(id);
      return _json({'ok': true});
    });

    r.post('$b/sessions/activity', (Request req) async {
      final body = await _body(req);
      if (body == null) return _json({'ok': false, 'error': 'bad_request'}, status: 400);

      final res = notifier.activity(body);
      return _json(res.body, status: res.status);
    });

    r.post('$b/notify', (Request req) async {
      final body = await _body(req);
      if (body == null) return _json({'ok': false, 'error': 'bad_request'}, status: 400);

      // PROTOCOL §0: drop anything not tagged `protocol: "cln/1"`.
      if (!Notifier.hasValidProtocol(body)) {
        return _json({'ok': false, 'error': 'bad_request'}, status: 400);
      }

      return _json(notifier.ingest(body));
    });

    r.get('$b/reply/wait', (Request req) async {
      final q = req.requestedUri.queryParameters;
      final requestId = q['requestId'];
      if (requestId == null) return _json({'status': 'unknown'}, status: 404);
      var waitSec = int.tryParse(q['waitSec'] ?? '') ?? 25;
      if (waitSec < 1) waitSec = 1;
      if (waitSec > 30) waitSec = 30;
      final res = await replies.wait(requestId, waitSec);
      return _json(res.toJson(), status: res.status == 'unknown' ? 404 : 200);
    });

    r.post('$b/reply', (Request req) async {
      final body = await _body(req);
      final requestId = body?['requestId']?.toString();
      final text = body?['text']?.toString();
      if (requestId == null || text == null) {
        return _json({'ok': false, 'reason': 'bad_request'}, status: 400);
      }
      final res = replies.submit(requestId, text);
      if (res.ok) {
        if (res.sessionId != null) {
          registry.turnStart(res.sessionId!);
        }
        wsHub.broadcast({'type': 'reply_consumed', 'requestId': requestId});
        return _json({'ok': true});
      }
      final status = res.reason == 'consumed'
          ? 409
          : res.reason == 'expired'
              ? 410
              : 404;
      return _json({'ok': false, 'reason': res.reason}, status: status);
    });

    r.post('$b/pair/request', (Request req) async {
      final body = await _body(req);
      final deviceName = (body?['deviceName'] ?? 'device').toString();
      final pairingId = _uuid();
      final pin = (100000 + _rng.nextInt(900000)).toString();
      _pairings[pairingId] = _Pairing(
        pin,
        deviceName,
        DateTime.now().millisecondsSinceEpoch + 120000,
      );
      (onPairingPin ?? _printPin)(pin, deviceName);
      return _json({'ok': true, 'pairingId': pairingId});
    });

    r.post('$b/pair/confirm', (Request req) async {
      final body = await _body(req);
      final pairingId = body?['pairingId']?.toString();
      final pin = body?['pin']?.toString();
      final p = pairingId != null ? _pairings[pairingId] : null;
      if (p == null || DateTime.now().millisecondsSinceEpoch > p.expiresMs) {
        return _json({'ok': false, 'error': 'expired'}, status: 410);
      }
      if (p.pin != pin) return _json({'ok': false, 'error': 'bad_pin'}, status: 401);
      _pairings.remove(pairingId);
      return _json({'ok': true, 'token': config.token, 'hubFingerprint': config.fingerprint});
    });

    r.get(HubConfig.wsPath, wsHub.handler);

    final pipeline = const Pipeline().addMiddleware(_authMiddleware()).addHandler(r.call);
    return pipeline;
  }

  Middleware _authMiddleware() => (Handler inner) {
        return (Request req) async {
          final path = req.requestedUri.path;
          if (_isOpen(path)) return inner(req);

          final conn = req.context['shelf.io.connection_info'];
          if (conn is HttpConnectionInfo && conn.remoteAddress.isLoopback) {
            return inner(req);
          }

          // MVP default: open on the LAN (no token) unless explicitly hardened.
          if (!config.requireToken) return inner(req);

          final authHeader = req.headers['authorization'];
          final headerToken = (authHeader != null && authHeader.startsWith('Bearer '))
              ? authHeader.substring(7)
              : null;
          final token = headerToken ?? req.requestedUri.queryParameters['token'];
          if (token != null && token == config.token) return inner(req);

          return _json({'ok': false, 'error': 'unauthorized'}, status: 401);
        };
      };

  bool _isOpen(String path) =>
      path.endsWith('/health') ||
      path.endsWith('/info') ||
      path.endsWith('/register') ||
      path.contains('/pair/');

  Future<Map<String, dynamic>?> _body(Request req) async {
    try {
      final s = await req.readAsString();
      if (s.isEmpty) return <String, dynamic>{};
      final v = jsonDecode(s);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  final int _startMs = DateTime.now().millisecondsSinceEpoch;
  int _uptimeSec() => ((DateTime.now().millisecondsSinceEpoch - _startMs) / 1000).round();

  String _uuid() {
    // lightweight unique id without pulling uuid into this file's API
    final a = _rng.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    final c = _rng.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    return '$a$c';
  }

  void _printPin(String pin, String deviceName) {
    stdout.writeln('[cln-hub] Pairing PIN for "$deviceName": $pin (valid 2 min)');
  }
}
