import 'dart:async';

import 'models.dart';

enum RegistryChangeKind { added, updated, removed }

class RegistryChange {
  final RegistryChangeKind kind;
  final Session? session; // null only for removed-with-id
  final String sessionId;
  RegistryChange(this.kind, this.sessionId, this.session);
}

/// In-memory session registry with a TTL sweeper and a broadcast change stream.
class SessionRegistry {
  final Duration ttl;
  final _sessions = <String, Session>{};
  final _controller = StreamController<RegistryChange>.broadcast();
  Timer? _sweeper;

  SessionRegistry({this.ttl = const Duration(seconds: 45)});

  Stream<RegistryChange> get changes => _controller.stream;
  List<Session> get sessions => _sessions.values.toList(growable: false);
  Session? byId(String id) => _sessions[id];

  void startSweeper({Duration interval = const Duration(seconds: 10)}) {
    _sweeper ??= Timer.periodic(interval, (_) => sweep());
  }

  /// Returns true if newly added, false if it updated an existing session.
  bool register(Session s) {
    final existing = _sessions[s.sessionId];
    _sessions[s.sessionId] = s;
    if (existing == null) {
      _emit(RegistryChange(RegistryChangeKind.added, s.sessionId, s));
      return true;
    }
    _emit(RegistryChange(RegistryChangeKind.updated, s.sessionId, s));
    return false;
  }

  /// Refresh lastSeen + state. Returns false if the session is unknown.
  ///
  /// [hasOpenReply] tells the registry that this session still has an OPEN
  /// reply request (an `ask` is outstanding). The MCP heartbeat is a coarse
  /// 15s liveness ping, so a stale `state:"active"` from it must never
  /// downgrade a session the Hub knows is blocked on a human reply — that
  /// would flip the client's derived activity from *waiting* to *working*
  /// mid-`ask`. lastSeen is refreshed either way.
  bool heartbeat(String sessionId, String? state, {int? now, bool hasOpenReply = false}) {
    final s = _sessions[sessionId];
    if (s == null) return false;

    s.lastSeen = now ?? DateTime.now().millisecondsSinceEpoch;

    final downgradesOpenAsk =
        hasOpenReply && s.state == SessionState.waiting && state == SessionState.active;
    if (state != null && !downgradesOpenAsk) s.state = state;

    _emit(RegistryChange(RegistryChangeKind.updated, sessionId, s));
    return true;
  }

  void touch(String sessionId, {String? state, String? lastNotificationType}) {
    final s = _sessions[sessionId];
    if (s == null) return;
    if (state != null) s.state = state;
    if (lastNotificationType != null) s.lastNotificationType = lastNotificationType;
    s.lastSeen = DateTime.now().millisecondsSinceEpoch;
    _emit(RegistryChange(RegistryChangeKind.updated, sessionId, s));
  }

  /// A new LLM turn started for [sessionId] (PROTOCOL §4 `/sessions/activity`).
  ///
  /// Marks the session as working again: `state -> active`, the sticky
  /// `lastNotificationType` is cleared, `lastSeen` refreshed. Returns false if
  /// the session is unknown.
  bool turnStart(String sessionId, {int? now}) {
    final s = _sessions[sessionId];
    if (s == null) return false;

    s.state = SessionState.active;
    s.lastNotificationType = null;
    s.lastSeen = now ?? DateTime.now().millisecondsSinceEpoch;

    _emit(RegistryChange(RegistryChangeKind.updated, sessionId, s));
    return true;
  }

  bool deregister(String sessionId) {
    final removed = _sessions.remove(sessionId);
    if (removed == null) return false;
    _emit(RegistryChange(RegistryChangeKind.removed, sessionId, null));
    return true;
  }

  /// Correlation rule (PROTOCOL §4): newest active session matching project+agent.
  ///
  /// [excludeWaiting] additionally skips sessions blocked on an `ask`. The
  /// activity (turn-start) path sets it: a hook signal carries no sessionId,
  /// and re-activating a session that is waiting for a human reply would wipe
  /// the open ask's `waiting` state.
  Session? newestActiveByProject(
    String projectDir,
    String agent, {
    bool excludeWaiting = false,
  }) {
    Session? best;
    for (final s in _sessions.values) {
      if (s.projectDir != projectDir || s.agent != agent) continue;
      if (s.state == SessionState.ended) continue;
      if (excludeWaiting && s.state == SessionState.waiting) continue;
      if (best == null || s.startedAt > best.startedAt) best = s;
    }
    return best;
  }

  void sweep({int? now}) {
    final t = now ?? DateTime.now().millisecondsSinceEpoch;
    final dead = <String>[];
    for (final s in _sessions.values) {
      if (t - s.lastSeen > ttl.inMilliseconds) dead.add(s.sessionId);
    }
    for (final id in dead) {
      _sessions.remove(id);
      _emit(RegistryChange(RegistryChangeKind.removed, id, null));
    }
  }

  void _emit(RegistryChange c) {
    if (!_controller.isClosed) _controller.add(c);
  }

  Future<void> dispose() async {
    _sweeper?.cancel();
    await _controller.close();
  }
}
