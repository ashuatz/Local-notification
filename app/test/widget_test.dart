import 'package:cln_app/app.dart';
import 'package:cln_app/data/notifications/notification_service.dart';
import 'package:cln_app/models/models.dart';
import 'package:cln_app/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNs implements NotificationService {
  @override
  Future<void> init() async {}
  @override
  Future<void> show(AppNotification n) async {}
}

/// Drives the UI from a fixed [ConnState] without touching a socket.
class _FakeConn extends ConnNotifier {
  _FakeConn(this.initial);

  final ConnState initial;

  @override
  ConnState build() => initial;
}

LlmSession _session(
  String id, {
  required int startedAt,
  String state = 'active',
  String? lastNotificationType,
}) =>
    LlmSession(
      sessionId: id,
      label: id,
      agent: 'claude',
      projectDir: '/p/$id',
      state: state,
      startedAt: startedAt,
      // Deliberately unordered: the strip must not care about lastSeen.
      lastSeen: 9999 - startedAt,
      lastNotificationType: lastNotificationType,
    );

AppNotification _notification(String id) => AppNotification(
      notificationId: id,
      sessionId: 'run-alpha',
      agent: 'claude',
      projectDir: '/some/where',
      type: 'complete',
      title: null,
      summary: 'summary of $id',
      replyable: false,
      requestId: null,
      source: 'hook',
      ts: 0,
    );

final _connected = ConnState(
  status: ConnStatus.connected,
  endpoint: const HubEndpoint(host: '127.0.0.1', port: 53319),
  alias: 'TestPC',
  sessions: {
    for (final s in [
      _session('run-alpha', startedAt: 100),
      _session('run-bravo', startedAt: 200, state: 'waiting'),
      _session('done-charlie', startedAt: 300, lastNotificationType: 'complete'),
    ])
      s.sessionId: s,
  },
  notifications: [_notification('n1'), _notification('n2')],
);

Future<ProviderContainer> _pumpConnected(WidgetTester tester) async {
  final container = ProviderContainer(
    overrides: [
      notificationServiceProvider.overrideWithValue(_FakeNs()),
      connProvider.overrideWith(() => _FakeConn(_connected)),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const App()),
  );
  await tester.pumpAndSettle();

  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  testWidgets('connected home puts messages first and sessions at the bottom',
      (tester) async {
    await _pumpConnected(tester);

    expect(find.text('모두 지우기'), findsOneWidget);
    expect(find.text('메시지 2'), findsOneWidget);
    expect(find.textContaining('실행 중 2'), findsOneWidget);
    expect(find.textContaining('유휴 1'), findsOneWidget);

    // Running sessions are visible; idle ones are hidden by default.
    expect(find.textContaining('run-alpha'), findsOneWidget);
    expect(find.textContaining('run-bravo'), findsOneWidget);
    expect(find.textContaining('done-charlie'), findsNothing);

    // The messages pane sits above the sessions panel.
    final messagesY = tester.getTopLeft(find.text('메시지 2')).dy;
    final sessionsY = tester.getTopLeft(find.textContaining('실행 중 2')).dy;
    expect(messagesY, lessThan(sessionsY));
  });

  testWidgets('waiting session is labelled 답장 대기', (tester) async {
    await _pumpConnected(tester);

    expect(find.text('run-bravo · 답장 대기'), findsOneWidget);
    expect(find.text('run-alpha'), findsOneWidget);
  });

  testWidgets('유휴 표시 reveals idle sessions', (tester) async {
    await _pumpConnected(tester);

    await tester.tap(find.text('유휴 표시'));
    await tester.pumpAndSettle();

    expect(find.text('done-charlie · 유휴'), findsOneWidget);
    expect(find.text('유휴 숨김'), findsOneWidget);
  });

  testWidgets('collapsing the sessions panel hides the chips', (tester) async {
    await _pumpConnected(tester);

    await tester.tap(find.byTooltip('세션 숨기기'));
    await tester.pumpAndSettle();

    expect(find.textContaining('run-alpha'), findsNothing);
    expect(find.textContaining('run-bravo'), findsNothing);

    // Header row survives — it is the only thing left.
    expect(find.textContaining('실행 중 2'), findsOneWidget);
    expect(find.byTooltip('세션 보기'), findsOneWidget);
  });

  testWidgets('compact view offers a clear-all button', (tester) async {
    tester.view.physicalSize = const Size(520, 220);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        notificationServiceProvider.overrideWithValue(_FakeNs()),
        connProvider.overrideWith(() => _FakeConn(_connected)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const App()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('모두 지우기'));
    await tester.pumpAndSettle();

    expect(container.read(connProvider).notifications, isEmpty);
    expect(find.byTooltip('모두 지우기'), findsNothing);
  });

  testWidgets('short window forces the sessions panel to collapse without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(800, 380);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await _pumpConnected(tester);

    // Header survives; the chip strip is force-collapsed by the short viewport.
    expect(find.textContaining('실행 중 2'), findsOneWidget);
    expect(find.textContaining('run-alpha'), findsNothing);
    expect(find.textContaining('run-bravo'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('모두 지우기 empties the message feed', (tester) async {
    final container = await _pumpConnected(tester);

    expect(find.textContaining('summary of n1'), findsOneWidget);

    await tester.tap(find.text('모두 지우기'));
    await tester.pumpAndSettle();

    expect(container.read(connProvider).notifications, isEmpty);
    expect(find.text('메시지 0'), findsOneWidget);
    expect(find.textContaining('No notifications yet'), findsOneWidget);
  });
}
