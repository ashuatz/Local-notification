// Live integration test of the real WsClient + ConnNotifier against a running
// Hub on 127.0.0.1:53319. Skips gracefully if no hub is reachable, so a normal
// `flutter test` run stays green without one.
//
//   Run a hub first:  dart run packages/hub/bin/hub_server.dart  (CLN_DISCOVERY=0)
import 'dart:convert';
import 'dart:io';

import 'package:cln_app/data/notifications/notification_service.dart';
import 'package:cln_app/models/models.dart';
import 'package:cln_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _host = '127.0.0.1';
const _port = 53319;
const _base = 'http://127.0.0.1:53319/api/cln/v1';

class _FakeNs implements NotificationService {
  final shown = <AppNotification>[];
  @override
  Future<void> init() async {}
  @override
  Future<void> show(AppNotification n) async => shown.add(n);
}

Future<Map<String, dynamic>> _req(String method, String path, [Map? body]) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse('$_base$path'));
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final resp = await req.close();
    final text = await resp.transform(utf8.decoder).join();
    return text.isEmpty ? {} : jsonDecode(text) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

Future<bool> _hubUp() async {
  try {
    final r = await _req('GET', '/health');
    return r['ok'] == true;
  } catch (_) {
    return false;
  }
}

Future<void> _until(bool Function() cond, String label, {int ms = 6000}) async {
  final start = DateTime.now();
  while (!cond()) {
    if (DateTime.now().difference(start).inMilliseconds > ms) {
      throw StateError('timeout waiting for $label');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

int get _now => DateTime.now().millisecondsSinceEpoch;

void main() {
  test('live client: connect → notification → ask/reply round-trip', () async {
    if (!await _hubUp()) {
      markTestSkipped('no Hub on :$_port');
      return;
    }

    final fake = _FakeNs();
    final c = ProviderContainer(
      overrides: [notificationServiceProvider.overrideWithValue(fake)],
    );
    addTearDown(c.dispose);

    final notifier = c.read(connProvider.notifier);
    await notifier.connect(const HubEndpoint(host: _host, port: _port));
    await _until(() => c.read(connProvider).status == ConnStatus.connected, 'connected');

    final sid = 'live-$_now';
    await _req('POST', '/sessions/register', {
      'protocol': 'cln/1',
      'sessionId': sid,
      'label': 'live',
      'agent': 'claude',
      'projectDir': '/live',
      'pid': 1,
      'startedAt': _now,
    });
    await _until(() => c.read(connProvider).sessions.containsKey(sid), 'session_added');

    // fire-and-forget notification
    await _req('POST', '/notify', {
      'protocol': 'cln/1',
      'sessionId': sid,
      'projectDir': '/live',
      'agent': 'claude',
      'type': 'complete',
      'summary': 'live done',
      'source': 'hook',
      'ts': _now,
    });
    await _until(
      () => c.read(connProvider).notifications.any((n) => n.summary == 'live done'),
      'notification received',
    );
    expect(fake.shown.any((n) => n.summary == 'live done'), isTrue,
        reason: 'NotificationService.show should be called');

    // ask → reply round-trip driven by the client's WS reply frame
    final ask = await _req('POST', '/notify', {
      'protocol': 'cln/1',
      'sessionId': sid,
      'projectDir': '/live',
      'agent': 'claude',
      'type': 'needs_input',
      'summary': 'go?',
      'replyable': true,
      'source': 'mcp',
      'ts': _now,
      'meta': {'timeoutSec': 30},
    });
    final requestId = ask['requestId'] as String;
    await _until(
      () => c.read(connProvider).notifications.any((n) => n.requestId == requestId),
      'replyable notification',
    );

    final waitFut = _req('GET', '/reply/wait?requestId=$requestId&waitSec=10');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    notifier.sendReply(requestId, 'do it'); // client sends reply over WS
    final waitRes = await waitFut;
    expect(waitRes['status'], 'reply');
    expect(waitRes['text'], 'do it');
    await _until(
      () => c.read(connProvider).answered.contains(requestId),
      'reply_consumed broadcast',
    );

    await _req('POST', '/sessions/deregister', {'protocol': 'cln/1', 'sessionId': sid});
  }, timeout: const Timeout(Duration(seconds: 40)));
}
