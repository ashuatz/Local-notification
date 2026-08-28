import 'config.dart';
import 'models.dart';
import 'registry.dart';
import 'reply_manager.dart';

class _DedupEntry {
  String notificationId;
  int ts;
  String source;
  _DedupEntry(this.notificationId, this.ts, this.source);
}

/// Outcome of a `/sessions/activity` ingest: the HTTP [status] the caller
/// should answer with, plus the JSON [body].
class ActivityResult {
  final int status;
  final Map<String, dynamic> body;

  ActivityResult(this.status, this.body);
}

/// Handles `/notify` ingest: session correlation, hook↔mcp dedup/upgrade,
/// reply-request creation, and broadcasting (PROTOCOL §4).
class Notifier {
  final HubConfig config;
  final SessionRegistry registry;
  final ReplyManager replies;
  final void Function(Map<String, dynamic> event) broadcast;
  final String Function() newId;

  final _dedup = <String, _DedupEntry>{};

  Notifier({
    required this.config,
    required this.registry,
    required this.replies,
    required this.broadcast,
    required this.newId,
  });

  int get _nowMs => DateTime.now().millisecondsSinceEpoch;

  /// PROTOCOL §0: receivers MUST drop any body whose `protocol` field is
  /// absent or not `cln/1`. Shared by `/notify` and `/sessions/activity`.
  static bool hasValidProtocol(Map<String, dynamic> body) => body['protocol'] == kProtocol;

  /// The one correlation rule (PROTOCOL §4), shared by `/notify` ingest and
  /// `/sessions/activity`:
  ///   1. exact [sessionId] if present and known;
  ///   2. else newest **active** session matching [projectDir] AND [agent];
  ///   3. else unmatched (`null`).
  ///
  /// [excludeWaiting] drops step-2 candidates that are blocked on an `ask`
  /// (activity path only — see [activity]).
  String? correlate({
    Object? sessionId,
    required String projectDir,
    required String agent,
    bool excludeWaiting = false,
  }) {
    if (sessionId is String && registry.byId(sessionId) != null) {
      return sessionId;
    }

    final newest = registry.newestActiveByProject(
      projectDir,
      agent,
      excludeWaiting: excludeWaiting,
    );
    if (newest == null) return null;

    return newest.sessionId;
  }

  /// Handles `POST /sessions/activity` (PROTOCOL §4): a turn-start signal that
  /// flips the correlated session back to "working" (state `active`,
  /// `lastNotificationType` cleared).
  ///
  /// An unmatched signal is NOT an error — it is answered with
  /// `matchedSessionId: null` and otherwise ignored.
  ///
  /// Sessions in `waiting` are excluded from project+agent correlation: a hook
  /// signal carries no sessionId, and un-waiting a session that is blocked in
  /// `ask` would hide the pending question. An explicit sessionId still wins.
  ActivityResult activity(Map<String, dynamic> body, {int? now}) {
    if (!hasValidProtocol(body)) {
      return ActivityResult(400, {'ok': false, 'error': 'bad_request'});
    }

    final projectDir = body['projectDir'];
    if (projectDir is! String || projectDir.isEmpty) {
      return ActivityResult(400, {'ok': false, 'error': 'bad_request'});
    }

    final rawAgent = body['agent'];
    if (rawAgent is! String) {
      return ActivityResult(400, {'ok': false, 'error': 'bad_request'});
    }

    final event = body['event']?.toString();
    if (!ActivityEvent.all.contains(event)) {
      return ActivityResult(400, {'ok': false, 'error': 'bad_event'});
    }

    final agent = Agent.normalize(rawAgent);

    final matched = correlate(
      sessionId: body['sessionId'],
      projectDir: projectDir,
      agent: agent,
      excludeWaiting: true,
    );
    if (matched == null) {
      return ActivityResult(200, {'ok': true, 'matchedSessionId': null});
    }

    registry.turnStart(matched, now: now);

    return ActivityResult(200, {'ok': true, 'matchedSessionId': matched});
  }

  Map<String, dynamic> ingest(Map<String, dynamic> body, {int? now}) {
    final t = now ?? _nowMs;
    _pruneDedup(t);
    final projectDir = (body['projectDir'] ?? '').toString();
    final agent = Agent.normalize(body['agent']);
    final type = NotificationType.normalize(body['type']);
    final source = body['source']?.toString() == 'mcp' ? 'mcp' : 'hook';
    final replyable = body['replyable'] == true;
    final summary = (body['summary'] ?? '').toString();
    final title = body['title']?.toString();
    final explicit = body['sessionId'];

    // 1) Correlation: exact id → newest active by project+agent → unmatched.
    final matched = correlate(sessionId: explicit, projectDir: projectDir, agent: agent);

    final matchKey = matched ?? projectDir;
    final dedupKey = '$matchKey|$type';
    final existing = _dedup[dedupKey];
    final inWindow = existing != null && (t - existing.ts) < config.dedupWindow.inMilliseconds;

    // 2) Dedup/upgrade (only for non-replyable hook/mcp pairs).
    if (inWindow && !replyable) {
      if (source == 'hook' && existing.source == 'mcp') {
        // mcp already delivered the rich version; suppress the late hook.
        return {
          'ok': true,
          'notificationId': existing.notificationId,
          'requestId': null,
          'matchedSessionId': matched,
          'suppressed': true,
        };
      }
      if (source == 'mcp' && existing.source == 'hook') {
        // Upgrade in place: reuse id, broadcast the richer mcp content.
        final nid = existing.notificationId;
        existing
          ..source = 'mcp'
          ..ts = t;
        if (matched != null) registry.touch(matched, lastNotificationType: type);
        broadcast({
          'type': 'notification',
          'notification':
              _notif(nid, matched, agent, projectDir, type, title, summary, false, null, source, t),
        });
        return {'ok': true, 'notificationId': nid, 'requestId': null, 'matchedSessionId': matched};
      }
      // same source within window → fall through and emit a fresh one.
    }

    // 3) New notification (+ optional reply request).
    final nid = newId();
    String? requestId;
    if (replyable) {
      requestId = newId();
      var timeoutSec = 300;
      final meta = body['meta'];
      if (meta is Map && meta['timeoutSec'] is num) {
        timeoutSec = (meta['timeoutSec'] as num).toInt();
      }
      replies.create(requestId, timeoutSec, sessionId: matched, now: t);
      if (matched != null) {
        registry.touch(matched, state: SessionState.waiting, lastNotificationType: type);
      }
    } else if (matched != null) {
      registry.touch(matched, lastNotificationType: type);
    }

    _dedup[dedupKey] = _DedupEntry(nid, t, source);

    broadcast({
      'type': 'notification',
      'notification':
          _notif(nid, matched, agent, projectDir, type, title, summary, replyable, requestId, source, t),
    });

    return {
      'ok': true,
      'notificationId': nid,
      'requestId': requestId,
      'matchedSessionId': matched,
    };
  }

  // Keep _dedup bounded: entries are only meaningful within the dedup window.
  void _pruneDedup(int t) {
    final w = config.dedupWindow.inMilliseconds;
    _dedup.removeWhere((_, e) => t - e.ts > w);
  }

  Map<String, dynamic> _notif(
    String nid,
    String? matched,
    String agent,
    String projectDir,
    String type,
    String? title,
    String summary,
    bool replyable,
    String? requestId,
    String source,
    int ts,
  ) =>
      {
        'notificationId': nid,
        'sessionId': matched,
        'matchedSessionId': matched,
        'agent': agent,
        'projectDir': projectDir,
        'type': type,
        'title': title,
        'summary': summary,
        'replyable': replyable,
        'requestId': requestId,
        'source': source,
        'ts': ts,
      };
}
