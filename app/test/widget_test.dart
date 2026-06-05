import 'package:cln_app/app.dart';
import 'package:cln_app/data/notifications/notification_service.dart';
import 'package:cln_app/models/models.dart';
import 'package:cln_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeNs implements NotificationService {
  @override
  Future<void> init() async {}
  @override
  Future<void> show(AppNotification n) async {}
}

void main() {
  testWidgets('home shows connect UI', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [notificationServiceProvider.overrideWithValue(_FakeNs())],
        child: const App(),
      ),
    );
    expect(find.text('LocalNotification'), findsWidgets);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('PC host / IP'), findsOneWidget);
  });
}
