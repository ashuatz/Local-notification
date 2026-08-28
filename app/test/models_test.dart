import 'package:cln_app/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LlmSession.fromJson', () {
    final s = LlmSession.fromJson({
      'sessionId': 'a',
      'label': 'proj',
      'agent': 'claude',
      'projectDir': '/p',
      'state': 'active',
      'startedAt': 1,
      'lastSeen': 2,
    });
    expect(s.sessionId, 'a');
    expect(s.label, 'proj');
    expect(s.agent, 'claude');
    expect(s.lastSeen, 2);
  });

  test('AppNotification.fromJson replyable + agentLabel', () {
    final n = AppNotification.fromJson({
      'notificationId': 'n1',
      'sessionId': 's1',
      'type': 'needs_input',
      'summary': 'ship it?',
      'replyable': true,
      'requestId': 'r1',
      'agent': 'codex',
      'projectDir': '/p',
      'source': 'mcp',
      'ts': 5,
    });
    expect(n.replyable, isTrue);
    expect(n.requestId, 'r1');
    expect(n.agentLabel(), 'Codex');
    expect(n.displayTitle.isNotEmpty, isTrue);
  });

  test('LlmSession.activity — waiting beats lastNotificationType', () {
    final s = _session(state: 'waiting', lastNotificationType: 'complete');
    expect(s.activity, SessionActivity.waiting);
    expect(s.isRunning, isTrue);
  });

  test('LlmSession.activity — needs_input maps to attention', () {
    final s = _session(state: 'active', lastNotificationType: 'needs_input');
    expect(s.activity, SessionActivity.attention);
    expect(s.isRunning, isTrue);
  });

  test('LlmSession.activity — complete and error map to idle', () {
    final done = _session(state: 'active', lastNotificationType: 'complete');
    expect(done.activity, SessionActivity.idle);
    expect(done.isRunning, isFalse);

    final failed = _session(state: 'active', lastNotificationType: 'error');
    expect(failed.activity, SessionActivity.idle);
    expect(failed.isRunning, isFalse);
  });

  test('LlmSession.activity — null or custom means still working', () {
    final fresh = _session(state: 'active');
    expect(fresh.activity, SessionActivity.working);
    expect(fresh.isRunning, isTrue);

    final custom = _session(state: 'active', lastNotificationType: 'custom');
    expect(custom.activity, SessionActivity.working);
    expect(custom.isRunning, isTrue);
  });

  test('LlmSession.activity — an ended session with no report is idle', () {
    final s = _session(state: 'ended');
    expect(s.activity, SessionActivity.idle);
    expect(s.isRunning, isFalse);
  });

  test('HubEndpoint.wsUrl with and without token', () {
    expect(const HubEndpoint(host: '1.2.3.4', port: 53319).wsUrl,
        'ws://1.2.3.4:53319/api/cln/v1/ws');
    expect(const HubEndpoint(host: '1.2.3.4', port: 53319, token: 'abc').wsUrl,
        'ws://1.2.3.4:53319/api/cln/v1/ws?token=abc');
  });
}

LlmSession _session({required String state, String? lastNotificationType}) => LlmSession(
      sessionId: 's',
      label: 'proj',
      agent: 'claude',
      projectDir: '/p',
      state: state,
      startedAt: 1,
      lastSeen: 2,
      lastNotificationType: lastNotificationType,
    );
