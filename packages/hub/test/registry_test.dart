import 'package:cln_hub/hub.dart';
import 'package:test/test.dart';

Session _s(String id, {String agent = 'claude', String dir = '/p', int started = 1, int? seen}) =>
    Session(
      sessionId: id,
      label: id,
      agent: agent,
      projectDir: dir,
      pid: 1,
      startedAt: started,
      lastSeen: seen,
    );

void main() {
  test('register adds then updates', () {
    final r = SessionRegistry();
    expect(r.register(_s('a')), isTrue);
    expect(r.register(_s('a')..label = 'a2'), isFalse);
    expect(r.byId('a'), isNotNull);
  });

  test('heartbeat unknown returns false', () {
    final r = SessionRegistry();
    expect(r.heartbeat('x', 'active'), isFalse);
  });

  test('turnStart marks working: active + lastNotificationType cleared', () {
    final r = SessionRegistry();
    r.register(_s('a', started: 1, seen: 1));
    r.touch('a', state: 'waiting', lastNotificationType: 'needs_input');

    expect(r.turnStart('a', now: 5000), isTrue);

    final s = r.byId('a')!;
    expect(s.state, 'active');
    expect(s.lastNotificationType, isNull);
    expect(s.lastSeen, 5000);
  });

  test('turnStart on unknown session returns false', () {
    final r = SessionRegistry();
    expect(r.turnStart('nope'), isFalse);
  });

  test('turnStart emits an updated change', () async {
    final r = SessionRegistry();
    r.register(_s('a'));

    final kinds = <RegistryChangeKind>[];
    final sub = r.changes.listen((c) => kinds.add(c.kind));
    r.turnStart('a');
    r.turnStart('unknown');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(kinds, [RegistryChangeKind.updated]);
  });

  test('heartbeat "active" does not downgrade a session with an open ask', () {
    final r = SessionRegistry();
    r.register(_s('a', started: 1, seen: 1));
    r.touch('a', state: SessionState.waiting, lastNotificationType: 'needs_input');

    expect(r.heartbeat('a', SessionState.active, now: 9000, hasOpenReply: true), isTrue);

    final s = r.byId('a')!;
    expect(s.state, SessionState.waiting, reason: 'the ask is still open');
    expect(s.lastSeen, 9000, reason: 'liveness is still refreshed');
  });

  test('heartbeat "active" clears waiting once no reply request is open', () {
    final r = SessionRegistry();
    r.register(_s('a', started: 1, seen: 1));
    r.touch('a', state: SessionState.waiting);

    r.heartbeat('a', SessionState.active, now: 9000);

    expect(r.byId('a')!.state, SessionState.active);
  });

  test('heartbeat with an open ask still applies non-active states', () {
    final r = SessionRegistry();
    r.register(_s('a', started: 1, seen: 1));
    r.touch('a', state: SessionState.waiting);

    r.heartbeat('a', SessionState.ended, now: 9000, hasOpenReply: true);

    expect(r.byId('a')!.state, SessionState.ended);
  });

  test('newestActiveByProject can exclude sessions blocked on an ask', () {
    final r = SessionRegistry();
    r.register(_s('a', started: 10));
    r.register(_s('b', started: 20));
    r.touch('b', state: SessionState.waiting);

    expect(r.newestActiveByProject('/p', 'claude')?.sessionId, 'b');
    expect(r.newestActiveByProject('/p', 'claude', excludeWaiting: true)?.sessionId, 'a');
  });

  test('newestActiveByProject returns null when only waiting sessions match', () {
    final r = SessionRegistry();
    r.register(_s('a', started: 10));
    r.touch('a', state: SessionState.waiting);

    expect(r.newestActiveByProject('/p', 'claude', excludeWaiting: true), isNull);
  });

  test('sweep evicts stale sessions', () {

    final r = SessionRegistry(ttl: const Duration(milliseconds: 100));
    r.register(_s('a', started: 0, seen: 0));
    r.sweep(now: 1000);
    expect(r.byId('a'), isNull);
  });

  test('newestActiveByProject picks newest matching agent', () {
    final r = SessionRegistry();
    r.register(_s('a', started: 10));
    r.register(_s('b', started: 20));
    r.register(_s('c', agent: 'codex', started: 30));
    expect(r.newestActiveByProject('/p', 'claude')?.sessionId, 'b');
    expect(r.newestActiveByProject('/p', 'codex')?.sessionId, 'c');
    expect(r.newestActiveByProject('/other', 'claude'), isNull);
  });

  test('change stream emits added/updated/removed', () async {
    final r = SessionRegistry();
    final kinds = <RegistryChangeKind>[];
    final sub = r.changes.listen((c) => kinds.add(c.kind));
    r.register(_s('a'));
    r.heartbeat('a', 'active');
    r.deregister('a');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(kinds, [
      RegistryChangeKind.added,
      RegistryChangeKind.updated,
      RegistryChangeKind.removed,
    ]);
  });
}
