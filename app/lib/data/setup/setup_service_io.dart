import 'dart:io';

import 'setup_service.dart';

/// Runs `installer/install.ps1` bundled next to the app executable (Windows).
class IoSetupService implements SetupService {
  @override
  bool get supported => Platform.isWindows;

  @override
  Future<SetupResult> runInstaller() async {
    if (!Platform.isWindows) {
      return const SetupResult(false, 'Integration setup runs on the Windows desktop app only.');
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final script = '$exeDir${sep}installer${sep}install.ps1';
    if (!File(script).existsSync()) {
      return SetupResult(
        false,
        'Installer not found next to the app:\n$script\n\n'
        'Run this from the packaged build (the zip that includes installer\\ and mcp-server\\).',
      );
    }
    try {
      final r = await Process.run(
        'pwsh',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-Scope', 'global'],
        runInShell: true,
      );
      final out = (r.stdout.toString() + r.stderr.toString()).trim();
      return SetupResult(r.exitCode == 0, out.isEmpty ? 'Done.' : out);
    } catch (e) {
      return SetupResult(false, 'Failed to run installer (is PowerShell 7 "pwsh" installed?):\n$e');
    }
  }
}

SetupService createImpl() => IoSetupService();
