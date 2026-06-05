import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'models/models.dart';
import 'screens/home_screen.dart';
import 'state/hub_host_providers.dart';
import 'state/providers.dart';

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  void _bootstrap() {
    // If we host an embedded Hub, auto-connect to it (loopback) so the desktop
    // app shows its own sessions immediately.
    final rt = ref.read(hubRuntimeProvider);
    if (rt != null) {
      ref.read(connProvider.notifier).connect(
            HubEndpoint(host: rt.host, port: rt.port, token: rt.token),
          );
    }
    // Surface pairing PINs requested by remote devices.
    ref.read(hubServerControllerProvider).pairingRequests.listen((req) {
      ref.read(pairingRequestProvider.notifier).state = req;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LocalNotification',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: const HomeScreen(),
    );
  }
}
