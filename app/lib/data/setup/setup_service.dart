import 'setup_service_stub.dart'
    if (dart.library.io) 'setup_service_io.dart' as impl;

class SetupResult {
  final bool ok;
  final String message;
  const SetupResult(this.ok, this.message);
}

/// Runs the bundled installer (Claude/Codex MCP + hooks + skill) from the app.
/// Desktop only; no-op elsewhere.
abstract class SetupService {
  bool get supported;
  Future<SetupResult> runInstaller();
}

SetupService createSetupService() => impl.createImpl();
