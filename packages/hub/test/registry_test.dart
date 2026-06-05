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
