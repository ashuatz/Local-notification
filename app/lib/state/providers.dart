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

  List<LlmSession> get sessionList {
    final l = sessions.values.toList();
    l.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    return l;
  }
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
      state = state.copyWith(notifications: [n, ...state.notifications].take(200).toList());
      ref.read(notificationServiceProvider).show(n);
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
