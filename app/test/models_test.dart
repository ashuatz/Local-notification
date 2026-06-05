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

  test('HubEndpoint.wsUrl with and without token', () {
    expect(const HubEndpoint(host: '1.2.3.4', port: 53319).wsUrl,
        'ws://1.2.3.4:53319/api/cln/v1/ws');
    expect(const HubEndpoint(host: '1.2.3.4', port: 53319, token: 'abc').wsUrl,
        'ws://1.2.3.4:53319/api/cln/v1/ws?token=abc');
  });
}
