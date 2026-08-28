/// Client-side immutable wire models (parse-only of the Hub contract).
library;

import '../core/protocol.dart';

class HubEndpoint {
  final String host;
  final int port;
  final String? token;
  const HubEndpoint({required this.host, required this.port, this.token});

  String get wsUrl {
    final q = token != null && token!.isNotEmpty ? '?token=$token' : '';
    return 'ws://$host:$port/api/cln/v1/ws$q';
  }

  @override
  String toString() => '$host:$port';
}

/// Derived, UI-facing activity of a session (see CLAUDE.md / PROTOCOL.md).
///
/// The Hub owns [LlmSession.state] and [LlmSession.lastNotificationType]; the
/// client only maps them onto something the session strip can render.
enum SessionActivity { working, waiting, attention, idle }

class LlmSession {
  final String sessionId;
  final String label;
  final String agent;
  final String projectDir;
  final String state;
  final int startedAt;
  final int lastSeen;
  final String? lastNotificationType;

  const LlmSession({
    required this.sessionId,
    required this.label,
    required this.agent,
    required this.projectDir,
    required this.state,
    required this.startedAt,
    required this.lastSeen,
    this.lastNotificationType,
  });

  factory LlmSession.fromJson(Map<String, dynamic> j) => LlmSession(
        sessionId: (j['sessionId'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        agent: (j['agent'] ?? 'other').toString(),
        projectDir: (j['projectDir'] ?? '').toString(),
        state: (j['state'] ?? 'active').toString(),
        startedAt: (j['startedAt'] is num) ? (j['startedAt'] as num).toInt() : 0,
        lastSeen: (j['lastSeen'] is num) ? (j['lastSeen'] as num).toInt() : 0,
        lastNotificationType: j['lastNotificationType']?.toString(),
      );

  /// What the session is doing right now, derived from the Hub-owned fields.
  ///
  /// The Hub clears [lastNotificationType] when a new turn starts and when a
  /// reply is consumed, so a session that reported `complete` and then got a
  /// new prompt flips back to [SessionActivity.working] on its own.
  SessionActivity get activity {
    if (state == SessState.ended) return SessionActivity.idle;

    if (state == SessState.waiting) return SessionActivity.waiting;

    if (lastNotificationType == NotifType.needsInput) {
      return SessionActivity.attention;
    }

    if (lastNotificationType == NotifType.complete ||
        lastNotificationType == NotifType.error) {
      return SessionActivity.idle;
    }

    return SessionActivity.working;
  }

  /// True while the session still has work in flight (or wants the user).
  bool get isRunning => activity != SessionActivity.idle;
}

class AppNotification {
  final String notificationId;
  final String? sessionId;
  final String agent;
  final String projectDir;
  final String type;
  final String? title;
  final String summary;
  final bool replyable;
  final String? requestId;
  final String source;
  final int ts;

  const AppNotification({
    required this.notificationId,
    required this.sessionId,
    required this.agent,
    required this.projectDir,
    required this.type,
    required this.title,
    required this.summary,
    required this.replyable,
    required this.requestId,
    required this.source,
    required this.ts,
  });

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        notificationId: (j['notificationId'] ?? '').toString(),
        sessionId: j['sessionId']?.toString(),
        agent: (j['agent'] ?? 'other').toString(),
        projectDir: (j['projectDir'] ?? '').toString(),
        type: (j['type'] ?? 'custom').toString(),
        title: j['title']?.toString(),
        summary: (j['summary'] ?? '').toString(),
        replyable: j['replyable'] == true,
        requestId: j['requestId']?.toString(),
        source: (j['source'] ?? 'hook').toString(),
        ts: (j['ts'] is num) ? (j['ts'] as num).toInt() : 0,
      );

  /// Project folder name (last path segment of projectDir) — which project the
  /// notification came from. Handles both Windows (\) and POSIX (/) separators.
  String get project {
    if (projectDir.isEmpty) return '';
    final parts = projectDir.split(RegExp(r'[\\/]')).where((e) => e.isNotEmpty).toList();
    return parts.isEmpty ? '' : parts.last;
  }

  /// Header line: prefer the project name so the user always sees the source.
  String get displayTitle {
    if (project.isNotEmpty) return project;
    if (title != null && title!.isNotEmpty) return title!;
    return '${agentLabel()} • $type';
  }

  String agentLabel() {
    switch (agent) {
      case 'claude':
        return 'Claude';
      case 'codex':
        return 'Codex';
      default:
        return agent;
    }
  }
}

/// A Hub discovered on the LAN via UDP multicast announcement.
class HubDevice {
  final String fingerprint;
  final String alias;
  final String host;
  final int hubPort;
  final int sessionCount;
  final int lastSeen;

  const HubDevice({
    required this.fingerprint,
    required this.alias,
    required this.host,
    required this.hubPort,
    required this.sessionCount,
    required this.lastSeen,
  });

  factory HubDevice.fromAnnouncement(
    Map<String, dynamic> j, {
    String? fallbackHost,
    required int now,
  }) =>
      HubDevice(
        fingerprint: (j['fingerprint'] ?? '').toString(),
        alias: (j['alias'] ?? '?').toString(),
        host: (j['host'] ?? fallbackHost ?? '').toString(),
        hubPort: (j['hubPort'] is num) ? (j['hubPort'] as num).toInt() : Cln.defaultPort,
        sessionCount: (j['sessionCount'] is num) ? (j['sessionCount'] as num).toInt() : 0,
        lastSeen: now,
      );

  String get key => fingerprint.isNotEmpty ? fingerprint : '$host:$hubPort';
  HubEndpoint get endpoint => HubEndpoint(host: host, port: hubPort);
}
