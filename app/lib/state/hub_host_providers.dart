import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/hub/hub_server_controller.dart';
import '../data/setup/setup_service.dart';

/// The embedded-Hub controller (real on desktop, no-op elsewhere).
/// Overridden in main() with the already-started instance.
final hubServerControllerProvider = Provider<HubServerController>(
  (ref) => createHubServerController(),
);

/// Runtime of the embedded Hub once started (null if not hosting).
final hubRuntimeProvider = StateProvider<HubRuntime?>((_) => null);

/// Latest pairing request from a remote device (for the UI to show the PIN).
final pairingRequestProvider = StateProvider<PairingRequest?>((_) => null);

/// Runs the bundled Claude/Codex installer from the app (desktop only).
final setupServiceProvider = Provider<SetupService>((_) => createSetupService());
