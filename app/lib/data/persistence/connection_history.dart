import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class HistoryEntry {
  final String host;
  final int port;
  final String? token;
  const HistoryEntry({required this.host, required this.port, this.token});

  String get key => '$host:$port';
  String get label => '$host:$port';

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        if (token != null && token!.isNotEmpty) 'token': token,
      };

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        host: (j['host'] ?? '').toString(),
        port: (j['port'] is num) ? (j['port'] as num).toInt() : 53319,
        token: j['token']?.toString(),
      );
}

/// Persists recently-connected endpoints (most-recent first) so a restart
/// remembers the last IP instead of resetting to localhost.
class ConnectionHistory {
  static const _key = 'cln_conn_history';
  static const _max = 8;

  Future<List<HistoryEntry>> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((e) => e.host.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> add(HistoryEntry e) async {
    if (e.host.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final cur = await load();
    cur.removeWhere((x) => x.key == e.key);
    cur.insert(0, e);
    final capped = cur.take(_max).toList();
    await p.setString(_key, jsonEncode(capped.map((x) => x.toJson()).toList()));
  }

  Future<void> remove(String key) async {
    final p = await SharedPreferences.getInstance();
    final cur = await load();
    cur.removeWhere((x) => x.key == key);
    await p.setString(_key, jsonEncode(cur.map((x) => x.toJson()).toList()));
  }
}
