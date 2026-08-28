import 'package:shared_preferences/shared_preferences.dart';

/// User-facing layout toggles for the sessions panel.
class UiPrefs {
  /// Whether the bottom sessions panel shows its chip strip (vs. header only).
  final bool sessionsPanelExpanded;

  /// Whether finished (idle) sessions are listed alongside the running ones.
  final bool showIdleSessions;

  const UiPrefs({
    this.sessionsPanelExpanded = true,
    this.showIdleSessions = false,
  });

  UiPrefs copyWith({bool? sessionsPanelExpanded, bool? showIdleSessions}) => UiPrefs(
        sessionsPanelExpanded: sessionsPanelExpanded ?? this.sessionsPanelExpanded,
        showIdleSessions: showIdleSessions ?? this.showIdleSessions,
      );
}

/// Persists [UiPrefs] in SharedPreferences so the layout survives a restart.
///
/// Same shape as ConnectionHistory: plain async load/save, no Flutter imports.
class UiPrefsStore {
  static const _kPanelExpanded = 'cln_ui_sessions_panel_expanded';
  static const _kShowIdle = 'cln_ui_show_idle_sessions';

  Future<UiPrefs> load() async {
    final p = await SharedPreferences.getInstance();
    return UiPrefs(
      sessionsPanelExpanded: p.getBool(_kPanelExpanded) ?? true,
      showIdleSessions: p.getBool(_kShowIdle) ?? false,
    );
  }

  Future<void> setSessionsPanelExpanded(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kPanelExpanded, v);
  }

  Future<void> setShowIdleSessions(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kShowIdle, v);
  }
}
