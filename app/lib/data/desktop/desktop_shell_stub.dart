// Web / non-desktop: no shell.
bool get supported => false;
Future<void> initDesktopShell() async {}
Future<bool> isAutostartEnabled() async => false;
Future<void> setAutostart(bool enabled) async {}
