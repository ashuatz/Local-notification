import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/protocol.dart';
import '../data/desktop/desktop_shell.dart';
import '../data/hub/hub_server_controller.dart';
import '../data/persistence/connection_history.dart';
import '../data/persistence/ui_prefs.dart';
import '../models/models.dart';
import '../state/discovery_providers.dart';
import '../state/history_providers.dart';
import '../state/hub_host_providers.dart';
import '../state/providers.dart';
import '../state/ui_prefs_providers.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _host = TextEditingController(text: '127.0.0.1');
  final _port = TextEditingController(text: '${Cln.defaultPort}');
  final _token = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Restore the last-used endpoint so a restart doesn't reset to localhost.
    ref.read(connectionHistoryProvider.future).then((list) {
      if (!mounted || list.isEmpty) return;
      final e = list.first;
      _host.text = e.host;
      _port.text = '${e.port}';
      _token.text = e.token ?? '';
    });
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _token.dispose();
    super.dispose();
  }

  void _fill(HubEndpoint ep) {
    _host.text = ep.host;
    _port.text = '${ep.port}';
    _token.text = ep.token ?? '';
  }

  void _connectTo(HubEndpoint ep) {
    _fill(ep);
    ref.read(connProvider.notifier).connect(ep);
    ref.read(connectionHistoryProvider.notifier).record(
          HistoryEntry(host: ep.host, port: ep.port, token: ep.token),
        );
  }

  void _connect() {
    final ep = HubEndpoint(
      host: _host.text.trim().isEmpty ? '127.0.0.1' : _host.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? Cln.defaultPort,
      token: _token.text.trim().isEmpty ? null : _token.text.trim(),
    );
    _connectTo(ep);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(connProvider);
    final connected = s.status == ConnStatus.connected || s.status == ConnStatus.reconnecting;

    // Compact mode for floating / minimized windows (wide but short): collapse
    // title/ip/status into a thin top line and show only the latest message.
    if (MediaQuery.of(context).size.height < 320) {
      return _CompactView(state: s);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('LocalNotification'),
        actions: [
          Padding(padding: const EdgeInsets.only(right: 12), child: _StatusChip(s)),
        ],
      ),
      body: Column(
        children: [
          const _ThisPcPanel(),
          _ConnectBar(
            host: _host,
            port: _port,
            token: _token,
            status: s.status,
            history: ref.watch(connectionHistoryProvider).valueOrNull ?? const [],
            onConnect: _connect,
            onDisconnect: () => ref.read(connProvider.notifier).disconnect(),
            onHistoryPick: _fill,
          ),
          if (s.status == ConnStatus.disconnected) _DiscoveredHubs(onPick: _connectTo),
          const Divider(height: 1),

          // Messages are the primary content — they get all the leftover space.
          Expanded(child: _MessagesPane(state: s)),

          // Sessions live at the bottom, deliberately de-emphasised.
          if (connected) _SessionsPanel(state: s),
        ],
      ),
    );
  }
}

/// The main feed: a slim header (count + 모두 지우기) over the notification list.
class _MessagesPane extends ConsumerWidget {
  final ConnState state;
  const _MessagesPane({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final hasMessages = state.notifications.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 0),
          child: Row(
            children: [
              Text(
                '메시지 ${state.notifications.length}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed:
                    hasMessages ? () => ref.read(connProvider.notifier).clearAll() : null,
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('모두 지우기'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
            ],
          ),
        ),
        Expanded(
          child: !hasMessages
              ? const _Empty()
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  itemCount: state.notifications.length,
                  itemBuilder: (c, i) {
                    final n = state.notifications[i];
                    final answered =
                        n.requestId != null && state.answered.contains(n.requestId);
                    return _DismissibleNotification(n: n, answered: answered);
                  },
                ),
        ),
      ],
    );
  }
}

/// Floating/minimized layout: one thin status line + only the latest message.
class _CompactView extends ConsumerWidget {
  final ConnState state;
  const _CompactView({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = state.notifications.isEmpty ? null : state.notifications.first;
    return Scaffold(
      body: SafeArea(
        top: false, // floating window: no top status-bar inset → no empty strip
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _CompactStatusBar(
              state: state,
              onClearAll: () => ref.read(connProvider.notifier).clearAll(),
            ),
            Expanded(
              child: latest == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          state.status == ConnStatus.connected
                              ? '연결됨 · 메시지 대기 중'
                              : state.status == ConnStatus.disconnected
                                  ? '연결 안 됨 — 창을 키워 연결하세요'
                                  : '연결 중…',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                      children: [
                        _DismissibleNotification(
                          n: latest,
                          answered: latest.requestId != null &&
                              state.answered.contains(latest.requestId),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactStatusBar extends StatelessWidget {
  final ConnState state;
  final VoidCallback onClearAll;
  const _CompactStatusBar({required this.state, required this.onClearAll});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = switch (state.status) {
      ConnStatus.connected => Colors.green,
      ConnStatus.connecting || ConnStatus.reconnecting => Colors.orange,
      ConnStatus.disconnected => Colors.grey,
    };
    final ep = state.endpoint;
    final who = state.alias ?? 'LocalNotification';
    final addr = ep != null ? ' · ${ep.host}:${ep.port}' : '';
    return Material(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$who$addr',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
            ),
            if (state.notifications.isNotEmpty)
              IconButton(
                tooltip: '모두 지우기',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                iconSize: 18,
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: onClearAll,
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final ConnState s;
  const _StatusChip(this.s);

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (s.status) {
      ConnStatus.connected => ('Connected${s.alias != null ? ' · ${s.alias}' : ''}', Colors.green),
      ConnStatus.connecting => ('Connecting…', Colors.orange),
      ConnStatus.reconnecting => ('Reconnecting…', Colors.orange),
      ConnStatus.disconnected => ('Disconnected', Colors.grey),
    };
    return Chip(
      avatar: CircleAvatar(backgroundColor: color, radius: 6),
      label: Text(label),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _ConnectBar extends StatelessWidget {
  final TextEditingController host;
  final TextEditingController port;
  final TextEditingController token;
  final ConnStatus status;
  final List<HistoryEntry> history;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;
  final void Function(HubEndpoint) onHistoryPick;

  const _ConnectBar({
    required this.host,
    required this.port,
    required this.token,
    required this.status,
    required this.history,
    required this.onConnect,
    required this.onDisconnect,
    required this.onHistoryPick,
  });

  @override
  Widget build(BuildContext context) {
    final isDisconnected = status == ConnStatus.disconnected;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 3,
            child: TextField(
              controller: host,
              enabled: isDisconnected,
              decoration: const InputDecoration(labelText: 'PC host / IP', isDense: true),
            ),
          ),
          if (isDisconnected && history.isNotEmpty)
            PopupMenuButton<HistoryEntry>(
              tooltip: 'Recent connections',
              icon: const Icon(Icons.history),
              itemBuilder: (c) => history
                  .map((e) => PopupMenuItem<HistoryEntry>(value: e, child: Text(e.label)))
                  .toList(),
              onSelected: (e) =>
                  onHistoryPick(HubEndpoint(host: e.host, port: e.port, token: e.token)),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: port,
              enabled: isDisconnected,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Port', isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextField(
              controller: token,
              enabled: isDisconnected,
              decoration: const InputDecoration(labelText: 'Token (LAN)', isDense: true),
            ),
          ),
          const SizedBox(width: 12),
          isDisconnected
              ? FilledButton(onPressed: onConnect, child: const Text('Connect'))
              : OutlinedButton(onPressed: onDisconnect, child: const Text('Disconnect')),
        ],
      ),
    );
  }
}

class _ThisPcPanel extends ConsumerWidget {
  const _ThisPcPanel();

  Future<void> _rename(BuildContext context, WidgetRef ref, HubRuntime rt) async {
    final ctrl = TextEditingController(text: rt.alias);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Rename this device'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Device alias'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    final updated = await ref.read(hubServerControllerProvider).setAlias(name.trim());
    if (updated != null) ref.read(hubRuntimeProvider.notifier).state = updated;
  }

  Future<void> _runSetup(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('Setting up Claude / Codex integration…')));
    final res = await ref.read(setupServiceProvider).runInstaller();
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(res.ok ? 'Integration installed' : 'Setup result'),
        content: SingleChildScrollView(child: Text(res.message)),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rt = ref.watch(hubRuntimeProvider);
    if (rt == null) return const SizedBox.shrink();
    final pairing = ref.watch(pairingRequestProvider);
    final setupSupported = ref.read(setupServiceProvider).supported;
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.dns_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('This PC — ${rt.alias}  #${rt.tag}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                Text(':${rt.port}', style: TextStyle(color: cs.outline)),
                IconButton(
                  tooltip: 'Rename',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: () => _rename(context, ref, rt),
                ),
              ],
            ),
            if (setupSupported) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: () => _runSetup(context, ref),
                  icon: const Icon(Icons.extension_outlined, size: 18),
                  label: const Text('Set up Claude / Codex integration'),
                ),
              ),
            ],
            if (desktopShellSupported) const _AutostartTile(),
            if (pairing != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Pair "${pairing.deviceName}" — PIN: ${pairing.pin}',
                        style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: () => ref.read(pairingRequestProvider.notifier).state = null,
                      child: const Text('Dismiss'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AutostartTile extends StatefulWidget {
  const _AutostartTile();
  @override
  State<_AutostartTile> createState() => _AutostartTileState();
}

class _AutostartTileState extends State<_AutostartTile> {
  bool _enabled = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    isAutostartEnabled().then((v) {
      if (mounted) {
        setState(() {
          _enabled = v;
          _loaded = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: const Text('Start on Windows login'),
      value: _enabled,
      onChanged: !_loaded
          ? null
          : (v) async {
              await setAutostart(v);
              final now = await isAutostartEnabled();
              if (mounted) setState(() => _enabled = now);
            },
    );
  }
}

class _DiscoveredHubs extends ConsumerWidget {
  final void Function(HubEndpoint) onPick;
  const _DiscoveredHubs({required this.onPick});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hubs = ref.watch(discoveredHubsProvider).valueOrNull ?? const <HubDevice>[];
    if (hubs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Text(
          'No PCs discovered yet — enter the PC host/IP and port above to connect manually.',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Text('Discovered PCs', style: TextStyle(fontWeight: FontWeight.w600)),
        ),
        ...hubs.map(
          (h) => ListTile(
            dense: true,
            leading: const Icon(Icons.computer_outlined),
            title: Text(h.alias),
            subtitle: Text('${h.host}:${h.hubPort}'),
            trailing: h.sessionCount > 0
                ? Chip(
                    label: Text('${h.sessionCount}'),
                    visualDensity: VisualDensity.compact,
                  )
                : const Icon(Icons.chevron_right),
            onTap: () => onPick(h.endpoint),
          ),
        ),
      ],
    );
  }
}

/// Bottom-of-screen, de-emphasised list of the sessions on the connected Hub.
///
/// Ordering is stable (see [ConnState.sessionList]) so heartbeats never reshuffle
/// the strip, and both toggles persist through [uiPrefsProvider].
class _SessionsPanel extends ConsumerWidget {
  final ConnState state;
  const _SessionsPanel({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final prefs = ref.watch(uiPrefsProvider);

    final running = state.runningSessions;
    final idle = state.idleSessions;

    final visible = <LlmSession>[
      ...running,
      if (prefs.showIdleSessions) ...idle,
    ];

    // Short/floating windows can't afford the chip strip — collapse to the
    // header only without touching the persisted preference.
    final short = MediaQuery.of(context).size.height < 420;
    final showBody = prefs.sessionsPanelExpanded && !short;

    return Material(
      color: cs.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1),
          Opacity(
            opacity: 0.78,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 32,
                  child: _SessionsHeader(
                    runningCount: running.length,
                    idleCount: idle.length,
                    prefs: prefs,
                  ),
                ),
                if (showBody)
                  SizedBox(
                    height: 48,
                    child: _SessionsBody(sessions: visible, idleCount: idle.length),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The always-visible one-line header of the sessions panel.
class _SessionsHeader extends ConsumerWidget {
  final int runningCount;
  final int idleCount;
  final UiPrefs prefs;

  const _SessionsHeader({
    required this.runningCount,
    required this.idleCount,
    required this.prefs,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    final summary = StringBuffer('세션 · 실행 중 $runningCount');
    if (idleCount > 0) summary.write(' · 유휴 $idleCount');

    final showIdleToggle = idleCount > 0 || prefs.showIdleSessions;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
      child: Row(
        children: [
          Icon(Icons.dashboard_customize_outlined, size: 15, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              summary.toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(color: muted),
            ),
          ),
          if (showIdleToggle)
            TextButton(
              onPressed: () => ref.read(uiPrefsProvider.notifier).toggleShowIdleSessions(),
              style: TextButton.styleFrom(
                foregroundColor: muted,
                visualDensity: VisualDensity.compact,
                textStyle: theme.textTheme.labelSmall,
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(prefs.showIdleSessions ? '유휴 숨김' : '유휴 표시'),
            ),
          IconButton(
            tooltip: prefs.sessionsPanelExpanded ? '세션 숨기기' : '세션 보기',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 24),
            iconSize: 18,
            color: muted,
            icon: Icon(
              prefs.sessionsPanelExpanded ? Icons.expand_more : Icons.expand_less,
            ),
            onPressed: () => ref.read(uiPrefsProvider.notifier).toggleSessionsPanel(),
          ),
        ],
      ),
    );
  }
}

/// Expanded content of the sessions panel: a horizontal strip of session chips.
class _SessionsBody extends StatelessWidget {
  final List<LlmSession> sessions;
  final int idleCount;
  const _SessionsBody({required this.sessions, required this.idleCount});

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      final theme = Theme.of(context);

      final message = idleCount > 0
          ? '실행 중인 세션 없음 · 유휴 $idleCount개는 「유휴 표시」로 볼 수 있음'
          : '실행 중인 세션 없음';

      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 12, 10),
        child: Text(
          message,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
        ),
      );
    }

    return _SessionStrip(sessions: sessions);
  }
}

class _SessionStrip extends StatelessWidget {
  final List<LlmSession> sessions;
  const _SessionStrip({required this.sessions});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
        itemCount: sessions.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (c, i) => _SessionChip(session: sessions[i]),
      ),
    );
  }
}

/// One session chip. Idle sessions are outlined-only so running work stands out.
class _SessionChip extends StatelessWidget {
  final LlmSession session;
  const _SessionChip({required this.session});

  static String suffixFor(SessionActivity a) {
    switch (a) {
      case SessionActivity.waiting:
        return ' · 답장 대기';
      case SessionActivity.attention:
        return ' · 입력 필요';
      case SessionActivity.idle:
        return ' · 유휴';
      case SessionActivity.working:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final activity = session.activity;
    final isIdle = activity == SessionActivity.idle;

    final label = '${session.label}${suffixFor(activity)}';

    return Chip(
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      avatar: AgentBadge(agent: session.agent),
      backgroundColor: isIdle ? Colors.transparent : cs.surfaceContainerHigh,
      side: BorderSide(color: isIdle ? cs.outlineVariant : Colors.transparent),
      label: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: isIdle ? cs.outline : cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

class AgentBadge extends StatelessWidget {
  final String agent;
  const AgentBadge({super.key, required this.agent});

  @override
  Widget build(BuildContext context) {
    final color = switch (agent) {
      'claude' => const Color(0xFFD97757),
      'codex' => const Color(0xFF10A37F),
      _ => Colors.blueGrey,
    };
    final letter = agent.isNotEmpty ? agent[0].toUpperCase() : '?';
    return CircleAvatar(
      radius: 11,
      backgroundColor: color,
      child: Text(letter, style: const TextStyle(fontSize: 12, color: Colors.white)),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) => const Center(
        child: Text('No notifications yet.\nConnect to a PC and wait for a session to report.',
            textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
      );
}

/// Swipe-left-or-right to dismiss a (read) notification.
class _DismissibleNotification extends ConsumerWidget {
  final AppNotification n;
  final bool answered;
  const _DismissibleNotification({required this.n, required this.answered});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget bg(Alignment a) => Container(
          alignment: a,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: Colors.red.shade300,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.delete_outline, color: Colors.white),
        );
    return Dismissible(
      key: ValueKey(n.notificationId),
      direction: DismissDirection.horizontal,
      background: bg(Alignment.centerLeft),
      secondaryBackground: bg(Alignment.centerRight),
      onDismissed: (_) => ref.read(connProvider.notifier).dismiss(n.notificationId),
      child: NotificationTile(n: n, answered: answered),
    );
  }
}

class NotificationTile extends ConsumerWidget {
  final AppNotification n;
  final bool answered;
  const NotificationTile({super.key, required this.n, required this.answered});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showReply = n.replyable && n.requestId != null && !answered;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AgentBadge(agent: n.agent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(n.displayTitle,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                _TypePill(type: n.type),
              ],
            ),
            if (n.title != null && n.title!.isNotEmpty && n.project.isNotEmpty && n.title != n.project)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(n.title!, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 6),
            Text(n.summary),
            const SizedBox(height: 4),
            Text(_time(n.ts), style: const TextStyle(fontSize: 11, color: Colors.grey)),
            if (showReply) ...[
              const SizedBox(height: 8),
              _ReplyBox(requestId: n.requestId!),
            ],
            if (n.replyable && answered)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('✓ replied', style: TextStyle(color: Colors.green)),
              ),
          ],
        ),
      ),
    );
  }

  static String _time(int ts) {
    if (ts == 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }
}

class _TypePill extends StatelessWidget {
  final String type;
  const _TypePill({required this.type});

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (type) {
      NotifType.complete => (Colors.green, Icons.check_circle_outline),
      NotifType.needsInput => (Colors.orange, Icons.help_outline),
      NotifType.error => (Colors.red, Icons.error_outline),
      _ => (Colors.blueGrey, Icons.notifications_none),
    };
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 4),
      Text(type, style: TextStyle(color: color, fontSize: 12)),
    ]);
  }
}

class _ReplyBox extends ConsumerStatefulWidget {
  final String requestId;
  const _ReplyBox({required this.requestId});

  @override
  ConsumerState<_ReplyBox> createState() => _ReplyBoxState();
}

class _ReplyBoxState extends ConsumerState<_ReplyBox> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _send() {
    final text = _c.text.trim();
    if (text.isEmpty) return;
    ref.read(connProvider.notifier).sendReply(widget.requestId, text);
    _c.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(
        child: TextField(
          controller: _c,
          decoration: const InputDecoration(
            hintText: 'Reply to continue the session…',
            isDense: true,
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _send(),
        ),
      ),
      const SizedBox(width: 8),
      FilledButton(onPressed: _send, child: const Text('Send')),
    ]);
  }
}
