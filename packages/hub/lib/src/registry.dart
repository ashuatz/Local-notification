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
  bool heartbeat(String sessionId, String? state, {int? now}) {
    final s = _sessions[sessionId];
    if (s == null) return false;
    s.lastSeen = now ?? DateTime.now().millisecondsSinceEpoch;
    if (state != null) s.state = state;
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

  bool deregister(String sessionId) {
    final removed = _sessions.remove(sessionId);
    if (removed == null) return false;
    _emit(RegistryChange(RegistryChangeKind.removed, sessionId, null));
    return true;
  }

  /// Correlation rule (PROTOCOL §4): newest active session matching project+agent.
  Session? newestActiveByProject(String projectDir, String agent) {
    Session? best;
    for (final s in _sessions.values) {
      if (s.projectDir != projectDir || s.agent != agent) continue;
      if (s.state == SessionState.ended) continue;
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
