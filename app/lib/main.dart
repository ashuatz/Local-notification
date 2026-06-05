import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'data/desktop/desktop_shell.dart';
import 'data/hub/hub_server_controller.dart';
import 'data/notifications/notification_service.dart';
import 'state/hub_host_providers.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Desktop: minimize-to-tray + tray menu so closing keeps hosting in background.
  await initDesktopShell();

  final ns = createNotificationService();
  await ns.init();

  // Host the embedded Hub on desktop (no-op on web/mobile).
  final hubController = createHubServerController();
  HubRuntime? runtime;
  try {
    runtime = await hubController.start();
  } catch (_) {
    runtime = null;
  }

  runApp(
    ProviderScope(
      overrides: [
        notificationServiceProvider.overrideWithValue(ns),
        hubServerControllerProvider.overrideWithValue(hubController),
        if (runtime != null) hubRuntimeProvider.overrideWith((_) => runtime),
      ],
      child: const App(),
    ),
  );
}
