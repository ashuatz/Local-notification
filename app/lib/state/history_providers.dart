import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/persistence/connection_history.dart';

class ConnectionHistoryNotifier extends AsyncNotifier<List<HistoryEntry>> {
  final _store = ConnectionHistory();

  @override
  Future<List<HistoryEntry>> build() => _store.load();

  Future<void> record(HistoryEntry e) async {
    await _store.add(e);
    state = AsyncData(await _store.load());
  }

  Future<void> remove(String key) async {
    await _store.remove(key);
    state = AsyncData(await _store.load());
  }
}

final connectionHistoryProvider =
    AsyncNotifierProvider<ConnectionHistoryNotifier, List<HistoryEntry>>(
  ConnectionHistoryNotifier.new,
);
