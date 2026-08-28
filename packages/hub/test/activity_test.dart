import 'package:cln_hub/hub.dart';
import 'package:test/test.dart';

/// `POST /sessions/activity` (PROTOCOL §4) — turn-start correlation + effects.
void main() {
  late SessionRegistry reg;
  late Notifier n;

  setUp(() {
    reg = SessionRegistry();
    n = Notifier(
      config: HubConfig(),
      registry: reg,
      replies: ReplyManager(),
      broadcast: (_) {},
      newId: () => 'id',
    );
  });

  Session s(String id, {String agent = 'claude', String dir = '/p', int started = 1}) => Session(
        sessionId: id,
        label: id,
        agent: agent,
        projectDir: dir,
        pid: 1,
        startedAt: started,
      );

  Map<String, dynamic> turnStart({
    Object? sessionId,
    String projectDir = '/p',
    String agent = 'claude',
  }) =>
      {
        'protocol': kProtocol,
        'sessionId': sessionId,
        'projectDir': projectDir,
        'agent': agent,
        'event': ActivityEvent.turnStart,
      };

  test('correlates by explicit sessionId', () {
    reg.register(s('s1'));
    reg.register(s('s2', started: 9));

    final res = n.activity(turnStart(sessionId: 's1'));

    expect(res.status, 200);
    expect(res.body['ok'], isTrue);
    expect(res.body['matchedSessionId'], 's1');
  });

  test('falls back to newest active session by project+agent', () {
    reg.register(s('s1', started: 1));
    reg.register(s('s2', started: 2));
    reg.register(s('other', agent: 'codex', started: 3));

    final res = n.activity(turnStart(sessionId: null));

    expect(res.body['matchedSessionId'], 's2');
  });

  test('unknown explicit id falls through to project+agent match', () {
    reg.register(s('s1'));

    final res = n.activity(turnStart(sessionId: 'ghost'));

    expect(res.body['matchedSessionId'], 's1');
  });

  test('unmatched is 200 with null matchedSessionId (never an error)', () {
    reg.register(s('s1'));

    final res = n.activity(turnStart(projectDir: '/elsewhere'));

    expect(res.status, 200);
    expect(res.body['ok'], isTrue);
    expect(res.body['matchedSessionId'], isNull);
  });

  test('turn_start clears lastNotificationType and re-activates the session', () {
    reg.register(s('s1'));
    reg.touch('s1', state: SessionState.waiting, lastNotificationType: NotificationType.complete);

    n.activity(turnStart(sessionId: 's1'), now: 4242);

    final updated = reg.byId('s1')!;
    expect(updated.state, SessionState.active);
    expect(updated.lastNotificationType, isNull);
    expect(updated.lastSeen, 4242);
  });

  test('turn_start emits a registry updated change', () async {
    reg.register(s('s1'));

    final kinds = <RegistryChangeKind>[];
    final sub = reg.changes.listen((c) => kinds.add(c.kind));
    n.activity(turnStart(sessionId: 's1'));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(kinds, [RegistryChangeKind.updated]);
  });

  test('missing event -> 400 bad_event', () {
    reg.register(s('s1'));

    final res = n.activity({'protocol': kProtocol, 'projectDir': '/p', 'agent': 'claude'});

    expect(res.status, 400);
    expect(res.body['ok'], isFalse);
    expect(res.body['error'], 'bad_event');
  });

  test('unknown event -> 400 bad_event and leaves the session untouched', () {
    reg.register(s('s1'));
    reg.touch('s1', lastNotificationType: NotificationType.complete);

    final res = n.activity({
      'protocol': kProtocol,
      'projectDir': '/p',
      'agent': 'claude',
      'event': 'turn_end',
    });

    expect(res.status, 400);
    expect(res.body['error'], 'bad_event');
    expect(reg.byId('s1')!.lastNotificationType, NotificationType.complete);
  });

  test('a session blocked on an ask is skipped by project+agent correlation', () {
    reg.register(s('s1', started: 1));
    reg.touch('s1', state: SessionState.waiting, lastNotificationType: NotificationType.needsInput);

    final res = n.activity(turnStart(sessionId: null));

    expect(res.status, 200);
    expect(res.body['matchedSessionId'], isNull, reason: 'never un-wait an open ask');
    expect(reg.byId('s1')!.state, SessionState.waiting);
    expect(reg.byId('s1')!.lastNotificationType, NotificationType.needsInput);
  });

  test('correlation falls back to the newest non-waiting session', () {
    reg.register(s('s1', started: 1));
    reg.register(s('s2', started: 2));
    reg.touch('s2', state: SessionState.waiting);

    final res = n.activity(turnStart(sessionId: null));

    expect(res.body['matchedSessionId'], 's1');
    expect(reg.byId('s2')!.state, SessionState.waiting);
  });

  test('an explicit sessionId still re-activates a waiting session', () {
    reg.register(s('s1'));
    reg.touch('s1', state: SessionState.waiting, lastNotificationType: NotificationType.needsInput);

    final res = n.activity(turnStart(sessionId: 's1'));

    expect(res.body['matchedSessionId'], 's1');
    expect(reg.byId('s1')!.state, SessionState.active);
    expect(reg.byId('s1')!.lastNotificationType, isNull);
  });

  test('missing protocol -> 400 bad_request (PROTOCOL §0)', () {
    reg.register(s('s1'));

    final body = turnStart(sessionId: 's1')..remove('protocol');
    final res = n.activity(body);

    expect(res.status, 400);
    expect(res.body['error'], 'bad_request');
    expect(reg.byId('s1')!.state, SessionState.active);
  });

  test('foreign protocol -> 400 bad_request', () {
    final res = n.activity(turnStart()..['protocol'] = 'localsend/2');

    expect(res.status, 400);
    expect(res.body['error'], 'bad_request');
  });

  test('missing / empty / non-string projectDir -> 400 bad_request', () {
    reg.register(s('s1'));

    expect(n.activity(turnStart()..remove('projectDir')).body['error'], 'bad_request');
    expect(n.activity(turnStart(projectDir: '')).body['error'], 'bad_request');
    expect(n.activity(turnStart()..['projectDir'] = 42).body['error'], 'bad_request');
  });

  test('missing / non-string agent -> 400 bad_request', () {
    reg.register(s('s1'));

    expect(n.activity(turnStart()..remove('agent')).body['error'], 'bad_request');
    expect(n.activity(turnStart()..['agent'] = 7).body['error'], 'bad_request');
  });

  test('an unknown agent string is normalized to "other" (not rejected)', () {
    reg.register(s('s1', agent: Agent.other));

    final res = n.activity(turnStart(agent: 'gemini'));

    expect(res.status, 200);
    expect(res.body['matchedSessionId'], 's1');
  });
}
