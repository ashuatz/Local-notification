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
  final String? sessionId; // the session that asked (so callers can re-activate it)
  ReplySubmitResult(this.ok, [this.reason, this.sessionId]);
}

class _ReplyRequest {
  final String requestId;
  final String? sessionId;
  final int deadlineMs;
  final Completer<void> signal = Completer<void>();
  String? answer;
  bool consumed = false;
  _ReplyRequest(this.requestId, this.sessionId, this.deadlineMs);
}

/// Tracks outstanding `ask` requests and bridges the MCP long-poll with the
/// client reply. One reply per requestId (PROTOCOL §4 reply-once).
class ReplyManager {
  final _requests = <String, _ReplyRequest>{};

  int get _now => DateTime.now().millisecondsSinceEpoch;

  void create(String requestId, int timeoutSec, {String? sessionId, int? now}) {
    final base = now ?? _now;
    _requests[requestId] = _ReplyRequest(requestId, sessionId, base + timeoutSec * 1000);
  }

  bool isOpen(String requestId) {
    final r = _requests[requestId];
    return r != null && !r.consumed && _now < r.deadlineMs;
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
    if (current >= r.deadlineMs) {
      _finish(requestId);
      return ReplyWaitResult('timeout');
    }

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
    if ((now ?? _now) >= r.deadlineMs) {
      _finish(requestId); // completes signal → frees any whenComplete listeners
      return ReplyWaitResult('timeout');
    }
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

  void _finish(String requestId) {
    final r = _requests.remove(requestId);
    if (r != null && !r.signal.isCompleted) r.signal.complete();
  }

  void dispose() {
    for (final r in _requests.values) {
      if (!r.signal.isCompleted) r.signal.complete();
    }
    _requests.clear();
  }
}
