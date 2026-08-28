import 'package:cln_hub/hub.dart';
import 'package:test/test.dart';

void main() {
  late SessionRegistry reg;
  late ReplyManager rep;
  late List<Map<String, dynamic>> events;
  late Notifier n;
  late int idc;

  setUp(() {
    reg = SessionRegistry();
    rep = ReplyManager();
    events = [];
    idc = 0;
    n = Notifier(
      config: HubConfig(),
      registry: reg,
      replies: rep,
      broadcast: events.add,
      newId: () => 'id${idc++}',
    );
  });

  Session s(String id, {String agent = 'claude', int started = 1}) => Session(
        sessionId: id,
        label: id,
        agent: agent,
        projectDir: '/p',
        pid: 1,
        startedAt: started,
      );

  test('correlate by explicit sessionId', () {
    reg.register(s('s1'));
    final res = n.ingest({
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'x',
      'source': 'mcp',
      'sessionId': 's1',
    });
    expect(res['matchedSessionId'], 's1');
    expect(events.single['type'], 'notification');
  });

  test('correlate by project+agent (newest active)', () {
    reg.register(s('s1', started: 1));
    reg.register(s('s2', started: 2));
    final res = n.ingest({
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'x',
      'source': 'hook',
    });
    expect(res['matchedSessionId'], 's2');
  });

  test('mcp upgrades hook within window (shared id, both broadcast)', () {
    n.ingest({
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'hook',
      'source': 'hook',
    }, now: 1000);
    final r2 = n.ingest({
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'rich',
      'source': 'mcp',
    }, now: 2000);
    expect(events.length, 2);
    expect(
      events[0]['notification']['notificationId'],
      events[1]['notification']['notificationId'],
    );
    expect(events[1]['notification']['summary'], 'rich');
    expect(r2['notificationId'], events[0]['notification']['notificationId']);
  });

  test('late hook suppressed after mcp within window', () {
    n.ingest({
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'rich',
      'source': 'mcp',
    }, now: 1000);
    final r2 = n.ingest({
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'late hook',
      'source': 'hook',
    }, now: 2000);
    expect(events.length, 1);
    expect(r2['suppressed'], true);
  });

  test('replyable creates requestId and sets session waiting', () {
    reg.register(s('s1'));
    final res = n.ingest({
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'needs_input',
      'summary': '?',
      'source': 'mcp',
      'replyable': true,
      'sessionId': 's1',
      'meta': {'timeoutSec': 120},
    });
    expect(res['requestId'], isNotNull);
    expect(reg.byId('s1')!.state, 'waiting');
    expect(rep.isOpen(res['requestId'] as String), isTrue);
  });

  test('notify correlation still matches a session blocked on an ask', () {
    // Only the activity path excludes `waiting`; /notify must be unchanged so a
    // hook Stop notification still lands on the session that is asking.
    reg.register(s('s1', started: 1));
    reg.touch('s1', state: SessionState.waiting);

    final res = n.ingest({
      'protocol': kProtocol,
      'projectDir': '/p',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'x',
      'source': 'hook',
    });

    expect(res['matchedSessionId'], 's1');
  });

  test('hasValidProtocol enforces PROTOCOL §0 tagging', () {
    expect(Notifier.hasValidProtocol({'protocol': kProtocol}), isTrue);
    expect(Notifier.hasValidProtocol({}), isFalse);
    expect(Notifier.hasValidProtocol({'protocol': 'cln/2'}), isFalse);
    expect(Notifier.hasValidProtocol({'protocol': 1}), isFalse);
  });
}
