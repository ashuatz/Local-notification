import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/persistence/ui_prefs.dart';

/// Exposes the sessions-panel toggles.
///
/// Unlike ConnectionHistoryNotifier this starts synchronously at the defaults
/// and swaps in the persisted values once SharedPreferences answers, so the
/// first frame (and widget tests) never has to deal with a loading state.
class UiPrefsNotifier extends Notifier<UiPrefs> {
  final _store = UiPrefsStore();

  bool _alive = true;

  // Set by any setter call. Once true, `_restore()` must not clobber
  // in-memory state that the user has already changed while the initial
  // SharedPreferences load was still in flight.
  bool _touched = false;

  @override
  UiPrefs build() {
    ref.onDispose(() => _alive = false);
    _restore();
    return const UiPrefs();
  }

  Future<void> setSessionsPanelExpanded(bool v) async {
    _touched = true;
    state = state.copyWith(sessionsPanelExpanded: v);
    await _store.setSessionsPanelExpanded(v);
  }

  Future<void> setShowIdleSessions(bool v) async {
    _touched = true;
    state = state.copyWith(showIdleSessions: v);
    await _store.setShowIdleSessions(v);
  }

  Future<void> toggleSessionsPanel() =>
      setSessionsPanelExpanded(!state.sessionsPanelExpanded);

  Future<void> toggleShowIdleSessions() =>
      setShowIdleSessions(!state.showIdleSessions);

  Future<void> _restore() async {
    try {
      final loaded = await _store.load();
      if (!_alive || _touched) return;

      state = loaded;
    } catch (_) {
      // Prefs are cosmetic — a missing/rejected store just keeps the defaults.
    }
  }
}

final uiPrefsProvider =
    NotifierProvider<UiPrefsNotifier, UiPrefs>(UiPrefsNotifier.new);
