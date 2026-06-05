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
    String? matched;
    if (explicit is String && registry.byId(explicit) != null) {
      matched = explicit;
    } else {
      matched = registry.newestActiveByProject(projectDir, agent)?.sessionId;
    }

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
