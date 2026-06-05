import 'package:uuid/uuid.dart';

/// Static configuration for a Hub instance.
class HubConfig {
  /// First port to try; if busy, scan up to [maxPort].
  final int preferredPort;
  final int maxPort;

  /// UDP multicast discovery port + group.
  final int discoveryPort;
  final String multicastGroup;

  /// Human-friendly device name advertised on the LAN (mutable so it can be
  /// renamed live; announcements read it on each cycle).
  String alias;

  /// Bearer token for remote (non-loopback) clients.
  final String token;

  /// When false (MVP default), remote clients may connect WITHOUT a token —
  /// convenient on a trusted LAN. Set true to enforce the token / pairing.
  final bool requireToken;

  /// Stable identity that survives IP changes.
  final String fingerprint;

  /// Evict a session if now - lastSeen exceeds this.
  final Duration sessionTtl;

  /// Dedup window for collapsing hook+mcp notifications.
  final Duration dedupWindow;

  HubConfig({
    this.preferredPort = 53319,
    this.maxPort = 53329,
    this.discoveryPort = 53318,
    this.multicastGroup = '224.0.0.167',
    String? alias,
    String? token,
    String? fingerprint,
    this.requireToken = false,
    this.sessionTtl = const Duration(seconds: 45),
    this.dedupWindow = const Duration(seconds: 10),
  })  : alias = alias ?? 'cln-host',
        token = token ?? const Uuid().v4().replaceAll('-', ''),
        fingerprint = fingerprint ?? const Uuid().v4();

  static const String basePath = '/api/cln/v1';
  static const String wsPath = '/api/cln/v1/ws';
}
