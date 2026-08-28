import 'dart:async';

class ReplyWaitResult {
  final String status; // reply | pending | timeout | consumed | unknown
  final String? text;
  ReplyWaitResult(this.status, [this.text]);
  Map<String, dynamic> toJson() => {'status': status, if (text != null) 'text': text};
}

class ReplySubmitResult {
  final bool ok;
  final String? reason; // consumed | expired | unknown
  final String? sessionId; // the session that asked (callers call registry.turnStart on it)
  ReplySubmitResult(this.ok, [this.reason, this.sessionId]);
}

class _ReplyRequest {
  final String requestId;
  final String? sessionId;
  final int deadlineMs;
  final Completer<void> signal = Completer<void>();
  String? answer;
  bool consumed = false;
  bool timedOut = false;
  _ReplyRequest(this.requestId, this.sessionId, this.deadlineMs);
}

/// Tracks outstanding `ask` requests and bridges the MCP long-poll with the
/// client reply. One reply per requestId (PROTOCOL §4 reply-once).
class ReplyManager {
  /// Fired once per request whose deadline passes without a reply, with the
  /// session that asked. The Hub wires this to `registry.turnStart` so a timed
  /// out `ask` leaves `waiting` (the agent resumes work after `ask` returns).
  final void Function(String sessionId)? onTimeout;

  /// How long an answered/expired request is kept after its deadline, so a late
  /// replier still gets a precise 409/410 instead of a bare 404.
  static const Duration retention = Duration(minutes: 10);

  final _requests = <String, _ReplyRequest>{};
  Timer? _sweeper;

  ReplyManager({this.onTimeout});

  int get _now => DateTime.now().millisecondsSinceEpoch;

  /// Expire deadline-passed requests even when nobody is long-polling them
  /// (e.g. the MCP process died, or `ask` stopped polling first).
  void startSweeper({Duration interval = const Duration(seconds: 5)}) {
    _sweeper ??= Timer.periodic(interval, (_) => sweepExpired());
  }

  void create(String requestId, int timeoutSec, {String? sessionId, int? now}) {
    final base = now ?? _now;
    _requests[requestId] = _ReplyRequest(requestId, sessionId, base + timeoutSec * 1000);
  }

  bool isOpen(String requestId) {
    final r = _requests[requestId];
    return r != null && !r.consumed && _now < r.deadlineMs;
  }

  /// True while [sessionId] has at least one un-answered, un-expired `ask`.
  bool hasOpenRequestFor(String sessionId) {
    final t = _now;
    for (final r in _requests.values) {
      if (r.sessionId != sessionId) continue;
      if (r.consumed || r.answer != null) continue;
      if (t >= r.deadlineMs) continue;
      return true;
    }
    return false;
  }

  /// Long-poll. Waits up to min(waitSec, remaining) for a reply.
  Future<ReplyWaitResult> wait(String requestId, int waitSec, {int? now}) async {
    final r = _requests[requestId];
    if (r == null) return ReplyWaitResult('unknown');
    if (r.consumed) return ReplyWaitResult('consumed');
    if (r.answer != null) {
      r.consumed = true;
      return ReplyWaitResult('reply', r.answer);
    }
    final current = now ?? _now;
    if (current >= r.deadlineMs) return _timeout(r);

    final remainingMs = r.deadlineMs - current;
    final waitMs = waitSec * 1000 < remainingMs ? waitSec * 1000 : remainingMs;
    // Race the (shared, single-shot) signal against a cancellable timer.
    final gate = Completer<void>();
    final timer = Timer(Duration(milliseconds: waitMs), () {
      if (!gate.isCompleted) gate.complete();
    });
    r.signal.future.whenComplete(() {
      if (!gate.isCompleted) gate.complete();
    });
    await gate.future;
    timer.cancel();

    if (r.answer != null && !r.consumed) {
      r.consumed = true;
      return ReplyWaitResult('reply', r.answer);
    }
    if ((now ?? _now) >= r.deadlineMs) return _timeout(r);
    return ReplyWaitResult('pending');
  }

  /// Client submits the (single) reply. Wakes a waiting [wait]. Returns the
  /// associated sessionId so the caller can transition it back to active.
  ReplySubmitResult submit(String requestId, String text, {int? now}) {
    final r = _requests[requestId];
    if (r == null) return ReplySubmitResult(false, 'unknown');
    if (r.consumed || r.answer != null) return ReplySubmitResult(false, 'consumed');
    if ((now ?? _now) >= r.deadlineMs) return ReplySubmitResult(false, 'expired');
    r.answer = text;
    if (!r.signal.isCompleted) r.signal.complete();
    return ReplySubmitResult(true, null, r.sessionId);
  }

  /// Expires every request past its deadline (firing [onTimeout] once each),
  /// then forgets requests that are older than [retention].
  void sweepExpired({int? now}) {
    final t = now ?? _now;

    for (final r in _requests.values.toList(growable: false)) {
      if (t < r.deadlineMs) continue;
      _expire(r);
    }

    _requests.removeWhere((_, r) => t - r.deadlineMs > retention.inMilliseconds);
  }

  ReplyWaitResult _timeout(_ReplyRequest r) {
    _expire(r);
    return ReplyWaitResult('timeout');
  }

  /// Marks a deadline-passed request as timed out — exactly once — and reports
  /// the asking session so the Hub can take it out of `waiting`. The entry is
  /// kept until [sweepExpired] retires it, so a late `POST /reply` still gets
  /// `410 expired` rather than `404 unknown`.
  void _expire(_ReplyRequest r) {
    if (r.timedOut || r.answer != null) return;

    r.timedOut = true;
    if (!r.signal.isCompleted) r.signal.complete();

    final sessionId = r.sessionId;
    if (sessionId == null) return;

    onTimeout?.call(sessionId);
  }

  void dispose() {
    _sweeper?.cancel();
    _sweeper = null;
    for (final r in _requests.values) {
      if (!r.signal.isCompleted) r.signal.complete();
    }
    _requests.clear();
  }
}
