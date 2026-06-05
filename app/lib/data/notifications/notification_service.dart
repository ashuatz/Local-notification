import '../../models/models.dart';
import 'notification_service_stub.dart'
    if (dart.library.io) 'notification_service_io.dart' as impl;

/// Cross-platform local notification surface. Web/unsupported targets get a
/// no-op via the conditional import.
abstract class NotificationService {
  Future<void> init();
  Future<void> show(AppNotification n);
}

NotificationService createNotificationService() => impl.createImpl();
