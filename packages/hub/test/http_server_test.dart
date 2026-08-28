import 'dart:convert';

import 'package:cln_hub/hub.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Route-level tests: the shelf handler is exercised directly (no socket), so
/// they cover the wiring between HTTP bodies, the registry and ReplyManager.
void main() {
  late SessionRegistry reg;
  late ReplyManager replies;
  late Notifier notifier;
  late Handler handler;

  setUp(() {
    reg = SessionRegistry();
    replies = ReplyManager(onTimeout: reg.turnStart);
    final wsHub = WsHub(config: HubConfig(), registry: reg, onReply: (_, __) {});
    notifier = Notifier(
      config: HubConfig(),
      registry: reg,
      replies: replies,
      broadcast: wsHub.broadcast,
      newId: () => 'id-${DateTime.now().microsecondsSinceEpoch}',
    );
    handler = HubHttpServer(
      config: HubConfig(),
      registry: reg,
      notifier: notifier,
      replies: replies,
      wsHub: wsHub,
      infoProvider: () => {'protocol': kProtocol},
    ).build();
  });

  tearDown(() async {
    replies.dispose();
    await reg.dispose();
  });

  Uri url(String path) => Uri.parse('http://localhost${HubConfig.basePath}$path');

  Future<(int, Map<String, dynamic>)> post(String path, Map<String, dynamic> body) async {
    final res = await handler(Request('POST', url(path), body: jsonEncode(body)));
    final text = await res.readAsString();
    return (res.statusCode, jsonDecode(text) as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> registerSession(String id) async {
    final (_, body) = await post('/sessions/register', {
      'protocol': kProtocol,
      'sessionId': id,
      'label': id,
      'agent': 'claude',
      'projectDir': '/p',
      'pid': 1,
      'startedAt': DateTime.now().millisecondsSinceEpoch,
    });
    return body;
  }

  Future<String> ask(String sessionId) async {
    final (_, body) = await post('/notify', {
      'protocol': kProtocol,
      'sessionId': sessionId,
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'needs_input',
      'summary': 'ship it?',
      'replyable': true,
      'source': 'mcp',
      'ts': DateTime.now().millisecondsSinceEpoch,
      'meta': {'timeoutSec': 300},
    });
    return body['requestId'] as String;
  }

  test('heartbeat "active" does not cancel an open ask', () async {
    await registerSession('s1');
    await ask('s1');

    final (status, body) = await post('/sessions/heartbeat', {
      'protocol': kProtocol,
      'sessionId': 's1',
      'state': 'active',
    });

    expect(status, 200);
    expect(body['ok'], isTrue);
    expect(reg.byId('s1')!.state, SessionState.waiting);
  });

  test('heartbeat "active" resumes the session once the ask was answered', () async {
    await registerSession('s1');
    final requestId = await ask('s1');
    await post('/reply', {'protocol': kProtocol, 'requestId': requestId, 'text': 'go'});

    await post('/sessions/heartbeat', {
      'protocol': kProtocol,
      'sessionId': 's1',
      'state': 'active',
    });

    expect(reg.byId('s1')!.state, SessionState.active);
    expect(reg.byId('s1')!.lastNotificationType, isNull);
  });

  test('heartbeat for an unknown session is 404', () async {
    final (status, body) = await post('/sessions/heartbeat', {
      'protocol': kProtocol,
      'sessionId': 'ghost',
      'state': 'active',
    });

    expect(status, 404);
    expect(body['error'], 'unknown_session');
  });

  test('notify without protocol is rejected (PROTOCOL §0)', () async {
    await registerSession('s1');

    final (status, body) = await post('/notify', {
      'sessionId': 's1',
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'x',
      'source': 'hook',
    });

    expect(status, 400);
    expect(body['ok'], isFalse);
    expect(body['error'], 'bad_request');
    expect(reg.byId('s1')!.lastNotificationType, isNull, reason: 'dropped, not ingested');
  });

  test('notify with protocol is accepted', () async {
    await registerSession('s1');

    final (status, body) = await post('/notify', {
      'protocol': kProtocol,
      'sessionId': 's1',
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'x',
      'source': 'hook',
      'ts': DateTime.now().millisecondsSinceEpoch,
    });

    expect(status, 200);
    expect(body['matchedSessionId'], 's1');
  });

  test('activity without protocol is rejected', () async {
    await registerSession('s1');

    final (status, body) = await post('/sessions/activity', {
      'projectDir': '/p',
      'agent': 'claude',
      'event': 'turn_start',
    });

    expect(status, 400);
    expect(body['error'], 'bad_request');
  });

  test('activity does not disturb a session waiting on a reply', () async {
    await registerSession('s1');
    await ask('s1');

    final (status, body) = await post('/sessions/activity', {
      'protocol': kProtocol,
      'projectDir': '/p',
      'agent': 'claude',
      'event': 'turn_start',
    });

    expect(status, 200);
    expect(body['matchedSessionId'], isNull);
    expect(reg.byId('s1')!.state, SessionState.waiting);
  });
}
