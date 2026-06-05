import 'dart:io';

import 'package:cln_hub/hub.dart';

/// Standalone Hub runner (dev/test, and a valid production server too).
///   CLN_HUB_PORT (default 53319)  CLN_ALIAS  CLN_HUB_TOKEN  CLN_DISCOVERY=0 to disable
Future<void> main(List<String> args) async {
  final env = Platform.environment;
  final preferred = int.tryParse(env['CLN_HUB_PORT'] ?? '') ?? 53319;
  final enableDiscovery = (env['CLN_DISCOVERY'] ?? '1') != '0';

  final id = loadOrCreateIdentity();
  final hub = Hub(
    config: HubConfig(
      alias: env['CLN_ALIAS'] ?? id.alias,
      token: env['CLN_HUB_TOKEN'] ?? id.token,
      fingerprint: id.fingerprint,
      preferredPort: preferred,
      maxPort: preferred + 10,
      requireToken: env['CLN_REQUIRE_TOKEN'] == '1',
    ),
  );
  await hub.start(enableDiscovery: enableDiscovery);

  stdout.writeln('[cln-hub] listening http://${hub.boundHost}:${hub.port}');
  stdout.writeln('[cln-hub] token=${hub.config.token}');
  stdout.writeln('[cln-hub] fingerprint=${hub.config.fingerprint}');
  stdout.writeln('[cln-hub] ws=${HubConfig.wsPath}  discovery=${enableDiscovery ? "on" : "off"}');
  stdout.writeln('[cln-hub] Ctrl+C to stop');

  await ProcessSignal.sigint.watch().first;
  stdout.writeln('\n[cln-hub] stopping...');
  await hub.stop();
  exit(0);
}
