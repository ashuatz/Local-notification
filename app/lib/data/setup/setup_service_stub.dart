import 'setup_service.dart';

class NoopSetupService implements SetupService {
  @override
  bool get supported => false;
  @override
  Future<SetupResult> runInstaller() async =>
      const SetupResult(false, 'Integration setup is available on the desktop app only.');
}

SetupService createImpl() => NoopSetupService();
