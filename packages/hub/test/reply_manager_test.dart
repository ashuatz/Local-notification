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
}
