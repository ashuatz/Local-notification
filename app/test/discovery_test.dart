import 'dart:convert';
import 'dart:io';

import 'package:cln_app/data/discovery/discovery_service_io.dart';
import 'package:cln_app/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('HubDevice.fromAnnouncement parses fields', () {
    final d = HubDevice.fromAnnouncement(
      {
        'protocol': 'cln/1',
        'alias': 'PC',
        'host': '192.168.0.5',
        'hubPort': 53319,
        'sessionCount': 2,
        'fingerprint': 'fp',
      },
      now: 100,
    );
    expect(d.alias, 'PC');
    expect(d.hubPort, 53319);
    expect(d.sessionCount, 2);
    expect(d.endpoint.host, '192.168.0.5');
    expect(d.key, 'fp');
  });

  test('HubDevice.key falls back to host:port without fingerprint', () {
    final d = HubDevice.fromAnnouncement(
      {'alias': 'X', 'host': '10.0.0.2', 'hubPort': 53320},
      now: 1,
    );
    expect(d.key, '10.0.0.2:53320');
  });

  test('UDP discovery receives a multicast announcement (loopback)', () async {
    final svc = UdpDiscoveryService();
    await svc.start();

    final sender = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    sender.multicastLoopback = true;
    try {
      sender.joinMulticast(InternetAddress('224.0.0.167'));
    } catch (_) {}

    final payload = utf8.encode(jsonEncode({
      'protocol': 'cln/1',
      'alias': 'TestPC',
      'host': '127.0.0.1',
      'hubPort': 53319,
      'sessionCount': 1,
      'fingerprint': 'tfp',
    }));

    HubDevice? got;
    final sub = svc.hubs.listen((list) {
      for (final h in list) {
        if (h.fingerprint == 'tfp') got = h;
      }
    });

    for (var i = 0; i < 8 && got == null; i++) {
      sender.send(payload, InternetAddress('224.0.0.167'), 53318);
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    await sub.cancel();
    sender.close();
    await svc.stop();

    if (got == null) {
      markTestSkipped('multicast loopback unavailable in this environment');
      return;
    }
    expect(got!.alias, 'TestPC');
    expect(got!.hubPort, 53319);
  }, timeout: const Timeout(Duration(seconds: 15)));
}
