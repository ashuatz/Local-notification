// Wire model objects + enum constants. Mirrors docs/PROTOCOL.md (cln/1).

const String kProtocol = 'cln/1';

class SessionState {
  static const active = 'active';
  static const waiting = 'waiting';
  static const ended = 'ended';
}

class NotificationType {
  static const complete = 'complete';
  static const needsInput = 'needs_input';
  static const error = 'error';
  static const custom = 'custom';
  static const all = {complete, needsInput, error, custom};
  static String normalize(Object? v) {
    final s = v?.toString();
    return all.contains(s) ? s! : custom;
  }
}

class ActivityEvent {
  static const turnStart = 'turn_start';
  static const all = {turnStart};
}

class Agent {
  static const claude = 'claude';
  static const codex = 'codex';
  static const other = 'other';
  static const all = {claude, codex, other};
  static String normalize(Object? v) {
    final s = v?.toString();
    return all.contains(s) ? s! : other;
  }
}

class Session {
  final String sessionId;
  String label;
  String agent;
  String projectDir;
  int pid;
  String state;
  final int startedAt;
  int lastSeen;
  String? lastNotificationType;

  Session({
    required this.sessionId,
    required this.label,
    required this.agent,
    required this.projectDir,
    required this.pid,
    required this.startedAt,
    this.state = SessionState.active,
    int? lastSeen,
    this.lastNotificationType,
  }) : lastSeen = lastSeen ?? startedAt;

  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
        'label': label,
        'agent': agent,
        'projectDir': projectDir,
        'pid': pid,
        'state': state,
        'startedAt': startedAt,
        'lastSeen': lastSeen,
        'lastNotificationType': lastNotificationType,
      };
}
