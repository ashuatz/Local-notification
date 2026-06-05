import 'dart:io';

import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

bool get supported => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

final _shell = _DesktopShell();

Future<void> initDesktopShell() async {
  if (!supported) return;
  await _shell.init();
}

Future<bool> isAutostartEnabled() async {
  if (!supported) return false;
  try {
    return await launchAtStartup.isEnabled();
  } catch (_) {
    return false;
  }
}

Future<void> setAutostart(bool enabled) async {
  if (!supported) return;
  try {
    if (enabled) {
      await launchAtStartup.enable();
    } else {
      await launchAtStartup.disable();
    }
  } catch (_) {/* ignore */}
}

/// Closing the window hides to the tray (keeps hosting the Hub + receiving).
/// Tray menu: Open / Quit.
class _DesktopShell with WindowListener, TrayListener {
  Future<void> init() async {
    await windowManager.ensureInitialized();
    launchAtStartup.setup(
      appName: 'LocalNotification',
      appPath: Platform.resolvedExecutable,
    );
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);

    trayManager.addListener(this);
    try {
      await trayManager.setIcon('assets/app_icon.ico');
    } catch (_) {/* icon optional */}
    try {
      await trayManager.setToolTip('LocalNotification');
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(key: 'show', label: 'Open'),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: 'Quit'),
      ]));
    } catch (_) {/* tray menu optional */}
  }

  @override
  void onWindowClose() async {
    // Hide instead of exit, so the embedded Hub keeps running in the background.
    if (await windowManager.isPreventClose()) {
      await windowManager.hide();
    }
  }

  @override
  void onTrayIconMouseDown() {
    windowManager.show();
    windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case 'show':
        await windowManager.show();
        await windowManager.focus();
      case 'quit':
        await windowManager.setPreventClose(false);
        await windowManager.destroy();
    }
  }
}
