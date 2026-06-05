import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:local_notifier/local_notifier.dart' as ln;

import '../../models/models.dart';
import 'notification_service.dart';

/// Local notifications for dart:io platforms:
///  - Windows: native toast via local_notifier
///  - Android: flutter_local_notifications
class FlnNotificationService implements NotificationService {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _androidReady = false;
  bool _windowsReady = false;

  @override
  Future<void> init() async {
    if (Platform.isWindows) {
      try {
        await ln.localNotifier.setup(
          appName: 'LocalNotification',
          shortcutPolicy: ln.ShortcutPolicy.requireCreate,
        );
        _windowsReady = true;
      } catch (_) {
        _windowsReady = false;
      }
      return;
    }

    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    try {
      await _plugin.initialize(const InitializationSettings(android: android));
      if (Platform.isAndroid) {
        await _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
      _androidReady = true;
    } catch (_) {
      _androidReady = false;
    }
  }

  @override
  Future<void> show(AppNotification n) async {
    final title = n.displayTitle;
    final body = n.summary;
    try {
      if (Platform.isWindows) {
        if (!_windowsReady) return;
        final toast = ln.LocalNotification(title: title, body: body);
        await toast.show();
        return;
      }
      if (!_androidReady) return;
      final id = n.notificationId.hashCode & 0x7fffffff;
      final android = AndroidNotificationDetails(
        'cln_default',
        'Task notifications',
        channelDescription: 'LLM session completions and prompts',
        importance: Importance.high,
        priority: Priority.high,
      );
      await _plugin.show(id, title, body, NotificationDetails(android: android));
    } catch (_) {/* never let a notification failure crash the app */}
  }
}

NotificationService createImpl() => FlnNotificationService();
