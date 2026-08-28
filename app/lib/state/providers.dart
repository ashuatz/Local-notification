import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/notifications/notification_service.dart';
import '../data/ws_client.dart';
import '../models/models.dart';

enum ConnStatus { disconnected, connecting, connected, reconnecting }

class ConnState {
  final ConnStatus status;
  final HubEndpoint? endpoint;
  final String? alias;
  final Map<String, LlmSession> sessions;
  final List<AppNotification> notifications;
  final Set<String> answered;
  final String? error;

  const ConnState({
    this.status = ConnStatus.disconnected,
    this.endpoint,
    this.alias,
    this.sessions = const {},
    this.notifications = const [],
    this.answered = const {},
    this.error,
  });

  ConnState copyWith({
    ConnStatus? status,
    HubEndpoint? endpoint,
    String? alias,
    Map<String, LlmSession>? sessions,
    List<AppNotification>? notifications,
    Set<String>? answered,
    String? error,
  }) =>
      ConnState(
        status: status ?? this.status,
        endpoint: endpoint ?? this.endpoint,
        alias: alias ?? this.alias,
        sessions: sessions ?? this.sessions,
        notifications: notifications ?? this.notifications,
        answered: answered ?? this.answered,
        error: error ?? this.error,
      );

  /// All sessions in a STABLE order.
  ///
  /// Deliberately NOT sorted by `lastSeen`: every session heartbeats on its own
  /// 15s phase, which made the strip reshuffle constantly. `startedAt` never
  /// changes, and `sessionId` breaks ties for sessions started in the same ms.
  List<LlmSession> get sessionList {
    final l = sessions.values.toList();
    l.sort(_byStartOrder);
    return l;
  }

  /// Sessions with work in flight (or waiting on the user), stable-ordered.
  List<LlmSession> get runningSessions =>
      sessionList.where((s) => s.isRunning).toList();

  /// Sessions that already reported `complete`/`error`, stable-ordered.
  List<LlmSession> get idleSessions =>
      sessionList.where((s) => !s.isRunning).toList();

  static int _byStartOrder(LlmSession a, LlmSession b) {
    final byStart = a.startedAt.compareTo(b.startedAt);
    if (byStart != 0) return byStart;

    return a.sessionId.compareTo(b.sessionId);
  }
}

/// Upserts [n] into [list] keyed by `notificationId`.
///
/// The Hub re-broadcasts with the SAME `notificationId` when an mcp `notify`
/// upgrades an earlier hook `notify` within its dedup window (PROTOCOL.md §4)
/// — so a naive prepend would leave two list entries sharing one
/// `notificationId`, which then collide as duplicate `Dismissible` keys and
/// crash the widget tree. An existing entry is replaced in place (keeping its
/// position in the feed); a genuinely new id is prepended as the newest one.
List<AppNotification> upsertNotification(List<AppNotification> list, AppNotification n) {
  final i = list.indexWhere((e) => e.notificationId == n.notificationId);
  if (i == -1) return [n, ...list];

  final updated = [...list];
  updated[i] = n;
  return updated;
}

/// Overridden in main() with a platform NotificationService.
final notificationServiceProvider = Provider<NotificationService>(
  (_) => throw UnimplementedError('override notificationServiceProvider in main()'),
);

class ConnNotifier extends Notifier<ConnState> {
  WsClient? _client;
  StreamSubscription<Map<String, dynamic>>? _evSub;
  StreamSubscription<bool>? _connSub;

  @override
  ConnState build() {
    ref.onDispose(_teardown);
    return const ConnState();
  }

  Future<void> connect(HubEndpoint ep) async {
    await _teardown();
    state = ConnState(status: ConnStatus.connecting, endpoint: ep);
    final c = WsClient(ep);
    _client = c;
    _evSub = c.events.listen(_onEvent);
    _connSub = c.connected.listen((up) {
      state = state.copyWith(
        status: up ? ConnStatus.connected : ConnStatus.reconnecting,
      );
    });
    c.start();
  }

  void _onEvent(Map<String, dynamic> e) {
    final type = e['type'];
    if (type == 'hello') {
      state = state.copyWith(alias: e['alias']?.toString(), status: ConnStatus.connected);
    } else if (type == 'snapshot') {
      final list = (e['sessions'] as List? ?? [])
          .map((s) => LlmSession.fromJson(Map<String, dynamic>.from(s as Map)))
          .toList();
      state = state.copyWith(sessions: {for (final s in list) s.sessionId: s});
    } else if (type == 'session_added' || type == 'session_updated') {
      final s = LlmSession.fromJson(Map<String, dynamic>.from(e['session'] as Map));
      state = state.copyWith(sessions: {...state.sessions, s.sessionId: s});
    } else if (type == 'session_removed') {
      final id = e['sessionId']?.toString();
      final m = {...state.sessions}..remove(id);
      state = state.copyWith(sessions: m);
    } else if (type == 'notification') {
      final n = AppNotification.fromJson(Map<String, dynamic>.from(e['notification'] as Map));
      final existingIdx =
          state.notifications.indexWhere((e) => e.notificationId == n.notificationId);
      final priorSummary = existingIdx == -1 ? null : state.notifications[existingIdx].summary;

      state = state.copyWith(
        notifications: upsertNotification(state.notifications, n).take(200).toList(),
      );

      // Skip the OS toast for a same-id upgrade whose visible text didn't
      // change — avoids a double popup for a hook->mcp upgrade that repeats
      // the same summary; an enriched/changed summary still gets shown.
      if (existingIdx == -1 || priorSummary != n.summary) {
        ref.read(notificationServiceProvider).show(n);
      }
    } else if (type == 'reply_consumed') {
      final rid = e['requestId']?.toString();
      if (rid != null) state = state.copyWith(answered: {...state.answered, rid});
    }
  }

  void sendReply(String requestId, String text) {
    _client?.sendReply(requestId, text);
    state = state.copyWith(answered: {...state.answered, requestId});
  }

  /// Remove a (read) notification from the feed via swipe-to-dismiss.
  void dismiss(String notificationId) {
    state = state.copyWith(
      notifications:
          state.notifications.where((n) => n.notificationId != notificationId).toList(),
    );
  }

  /// Clear all notifications.
  void clearAll() => state = state.copyWith(notifications: const []);

  Future<void> disconnect() async {
    await _teardown();
    state = const ConnState();
  }

  Future<void> _teardown() async {
    await _evSub?.cancel();
    _evSub = null;
    await _connSub?.cancel();
    _connSub = null;
    await _client?.close();
    _client = null;
  }
}

final connProvider = NotifierProvider<ConnNotifier, ConnState>(ConnNotifier.new);
