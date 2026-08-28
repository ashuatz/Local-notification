import 'package:cln_app/models/models.dart';
import 'package:cln_app/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';

LlmSession _s(
  String id, {
  required int startedAt,
  required int lastSeen,
  String state = 'active',
  String? lastNotificationType,
}) =>
    LlmSession(
      sessionId: id,
      label: id,
      agent: 'claude',
      projectDir: '/p/$id',
      state: state,
      startedAt: startedAt,
      lastSeen: lastSeen,
      lastNotificationType: lastNotificationType,
    );

ConnState _stateWith(List<LlmSession> sessions) => ConnState(
      status: ConnStatus.connected,
      sessions: {for (final s in sessions) s.sessionId: s},
    );

void main() {
  test('sessionList sorts by startedAt ascending', () {
    final s = _stateWith([
      _s('c', startedAt: 300, lastSeen: 1),
      _s('a', startedAt: 100, lastSeen: 999),
      _s('b', startedAt: 200, lastSeen: 500),
    ]);

    expect(s.sessionList.map((e) => e.sessionId).toList(), ['a', 'b', 'c']);
  });

  test('sessionList ignores lastSeen churn from heartbeats', () {
    final before = _stateWith([
      _s('a', startedAt: 100, lastSeen: 10),
      _s('b', startedAt: 200, lastSeen: 20),
      _s('c', startedAt: 300, lastSeen: 30),
    ]);

    // Same sessions, but every heartbeat landed in a different order.
    final after = _stateWith([
      _s('a', startedAt: 100, lastSeen: 9000),
      _s('b', startedAt: 200, lastSeen: 15),
      _s('c', startedAt: 300, lastSeen: 4000),
    ]);

    expect(
      after.sessionList.map((e) => e.sessionId).toList(),
      before.sessionList.map((e) => e.sessionId).toList(),
    );
  });

  test('sessionList tie-breaks equal startedAt by sessionId', () {
    final s = _stateWith([
      _s('zulu', startedAt: 100, lastSeen: 5000),
      _s('alpha', startedAt: 100, lastSeen: 1),
      _s('mike', startedAt: 100, lastSeen: 900),
    ]);

    expect(s.sessionList.map((e) => e.sessionId).toList(), ['alpha', 'mike', 'zulu']);
  });

  test('runningSessions / idleSessions partition the list, stable-ordered', () {
    final s = _stateWith([
      _s('d', startedAt: 400, lastSeen: 1, lastNotificationType: 'error'),
      _s('a', startedAt: 100, lastSeen: 900),
      _s('c', startedAt: 300, lastSeen: 50, lastNotificationType: 'complete'),
      _s('b', startedAt: 200, lastSeen: 400, state: 'waiting'),
      _s('e', startedAt: 500, lastSeen: 77, lastNotificationType: 'needs_input'),
    ]);

    expect(s.runningSessions.map((e) => e.sessionId).toList(), ['a', 'b', 'e']);
    expect(s.idleSessions.map((e) => e.sessionId).toList(), ['c', 'd']);

    final rejoined = [...s.runningSessions, ...s.idleSessions].map((e) => e.sessionId).toSet();
    expect(rejoined, s.sessionList.map((e) => e.sessionId).toSet());
    expect(s.runningSessions.length + s.idleSessions.length, s.sessionList.length);
  });

  test('empty state has empty partitions', () {
    const s = ConnState();
    expect(s.sessionList, isEmpty);
    expect(s.runningSessions, isEmpty);
    expect(s.idleSessions, isEmpty);
  });

  test('upsertNotification prepends a genuinely new notificationId', () {
    final result = upsertNotification([_n('n1', 'first')], _n('n2', 'second'));

    expect(result.map((e) => e.notificationId).toList(), ['n2', 'n1']);
  });

  test('upsertNotification replaces a same-id upgrade in place', () {
    final list = [_n('n1', 'a'), _n('n2', 'hook: done'), _n('n3', 'c')];

    final result = upsertNotification(list, _n('n2', 'mcp: done, richer summary'));

    expect(result.map((e) => e.notificationId).toList(), ['n1', 'n2', 'n3']);
    expect(result[1].summary, 'mcp: done, richer summary');
  });
}

AppNotification _n(String id, String summary) => AppNotification(
      notificationId: id,
      sessionId: 's',
      agent: 'claude',
      projectDir: '/p',
      type: 'complete',
      title: null,
      summary: summary,
      replyable: false,
      requestId: null,
      source: 'hook',
      ts: 0,
    );
