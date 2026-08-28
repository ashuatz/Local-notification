import 'package:cln_hub/hub.dart';
import 'package:test/test.dart';

void main() {
  test('submit then wait returns reply exactly once', () async {
    final m = ReplyManager();
    m.create('r1', 300, now: 0);
    expect(m.submit('r1', 'hi', now: 0).ok, isTrue);
    final w1 = await m.wait('r1', 1, now: 1000);
    expect(w1.status, 'reply');
    expect(w1.text, 'hi');
    final w2 = await m.wait('r1', 1, now: 2000);
    expect(w2.status, 'consumed');
  });

  test('wait on already-past deadline returns timeout', () async {
    final m = ReplyManager();
    m.create('r2', 1, now: 0); // deadline = 1000ms
    final w = await m.wait('r2', 1, now: 2000);
    expect(w.status, 'timeout');
  });

  test('wait unknown requestId', () async {
    final m = ReplyManager();
    expect((await m.wait('nope', 1)).status, 'unknown');
  });

  test('submit returns the originating sessionId', () {
    final m = ReplyManager();
    m.create('rs', 300, sessionId: 'sess-1', now: 0);
    final res = m.submit('rs', 'go', now: 0);
    expect(res.ok, isTrue);
    expect(res.sessionId, 'sess-1');
  });

  test('submit unknown / expired / double', () {
    final m = ReplyManager();
    expect(m.submit('nope', 'x').reason, 'unknown');
    m.create('r3', 1, now: 0);
    expect(m.submit('r3', 'x', now: 5000).reason, 'expired');
    m.create('r4', 300, now: 0);
    expect(m.submit('r4', 'first', now: 0).ok, isTrue);
    expect(m.submit('r4', 'second', now: 0).reason, 'consumed');
  });

  test('wait past the deadline reports the timeout with its sessionId', () async {
    final timedOut = <String>[];
    final m = ReplyManager(onTimeout: timedOut.add);
    m.create('r1', 1, sessionId: 'sess-1', now: 0); // deadline = 1000ms

    expect((await m.wait('r1', 1, now: 5000)).status, 'timeout');

    expect(timedOut, ['sess-1'], reason: 'the session must be un-waited');
  });

  test('sweepExpired times out requests nobody is polling, exactly once', () {
    final timedOut = <String>[];
    final m = ReplyManager(onTimeout: timedOut.add);
    m.create('r1', 1, sessionId: 'sess-1', now: 0);
    m.create('r2', 60, sessionId: 'sess-2', now: 0);

    m.sweepExpired(now: 5000);
    m.sweepExpired(now: 6000);

    expect(timedOut, ['sess-1'], reason: 'r2 is still open; r1 fires once');
    expect(m.isOpen('r1'), isFalse);
  });

  test('an expired request is reported once even if a wait races the sweeper', () async {
    final timedOut = <String>[];
    final m = ReplyManager(onTimeout: timedOut.add);
    m.create('r1', 1, sessionId: 'sess-1', now: 0);

    m.sweepExpired(now: 5000);
    final w = await m.wait('r1', 1, now: 6000);

    expect(w.status, 'timeout', reason: 'still reported as timed out');
    expect(timedOut, ['sess-1'], reason: 'but only announced once');
  });

  test('a replied request never fires onTimeout', () async {
    final timedOut = <String>[];
    final m = ReplyManager(onTimeout: timedOut.add);
    m.create('r1', 60, sessionId: 'sess-1', now: 0);

    expect(m.submit('r1', 'go', now: 0).ok, isTrue);
    expect((await m.wait('r1', 1, now: 1000)).status, 'reply');
    m.sweepExpired(now: 999999);

    expect(timedOut, isEmpty);
  });

  test('an unmatched (sessionId-less) request times out without a callback', () {
    final timedOut = <String>[];
    final m = ReplyManager(onTimeout: timedOut.add);
    m.create('r1', 1, now: 0);

    m.sweepExpired(now: 5000);

    expect(timedOut, isEmpty);
  });

  test('hasOpenRequestFor tracks the session blocked on an ask', () {
    final m = ReplyManager();
    expect(m.hasOpenRequestFor('sess-1'), isFalse);

    m.create('r1', 60, sessionId: 'sess-1');
    expect(m.hasOpenRequestFor('sess-1'), isTrue);
    expect(m.hasOpenRequestFor('sess-2'), isFalse);

    m.submit('r1', 'go');
    expect(m.hasOpenRequestFor('sess-1'), isFalse, reason: 'answered');
  });

  test('hasOpenRequestFor is false once the deadline passed', () {
    final m = ReplyManager();
    m.create('r1', 1, sessionId: 'sess-1', now: 0); // long expired

    expect(m.hasOpenRequestFor('sess-1'), isFalse);
  });

  test('an expired request answers 410-expired to a late reply, then is retired', () {
    final m = ReplyManager();
    m.create('r1', 1, sessionId: 'sess-1', now: 0); // deadline = 1000ms

    m.sweepExpired(now: 5000);
    expect(m.submit('r1', 'too late', now: 5000).reason, 'expired');

    m.sweepExpired(now: 1000 + ReplyManager.retention.inMilliseconds + 1);
    expect(m.submit('r1', 'much later').reason, 'unknown');
  });
}
