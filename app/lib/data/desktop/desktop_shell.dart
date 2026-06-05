import 'desktop_shell_stub.dart'
    if (dart.library.io) 'desktop_shell_io.dart' as impl;

/// Desktop-only shell: minimize-to-tray, tray menu, and launch-at-startup.
/// No-op on web/mobile.
bool get desktopShellSupported => impl.supported;
Future<void> initDesktopShell() => impl.initDesktopShell();
Future<bool> isAutostartEnabled() => impl.isAutostartEnabled();
Future<void> setAutostart(bool enabled) => impl.setAutostart(enabled);
