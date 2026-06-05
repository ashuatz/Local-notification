import '../../models/models.dart';
import 'notification_service.dart';

/// No-op implementation for web / platforms without local notifications.
class NoopNotificationService implements NotificationService {
  @override
  Future<void> init() async {}

  @override
  Future<void> show(AppNotification n) async {}
}

NotificationService createImpl() => NoopNotificationService();
