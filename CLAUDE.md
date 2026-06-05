# CLAUDE.md — LocalNotification (`cln/1`)

LAN-local "task-complete notification + 1-reply" tool for Claude Code / Codex CLI.
No cloud, no relay, no DB, no FCM — the PC hosts the server (Hub); clients connect over the LAN.

## Layout
- `packages/hub/` — **pure-Dart** Hub (shelf HTTP+WS, session registry, reply long-poll, UDP discovery). Runs standalone with `dart` (no Visual Studio C++ needed). Embedded into the Flutter desktop app.
- `mcp-server/` — TypeScript **stdio** MCP server launched per LLM session. Tools: `notify` (fire-and-forget), `ask` (blocks for ONE reply, returns it). Server name `localnotify`.
- `app/` — Flutter client (Windows + Android + web). Depends on `cln_hub` via path; imports it (and other desktop-only plugins) **only via conditional import** so web/Android builds stay clean.
- `integrations/` — Claude hooks (PowerShell) + `shared/post-notify.js` + `session-notify` SKILL.md; Codex `notify.js` + AGENTS snippet.
- `installer/` — `install.ps1` / `uninstall.ps1` / `firewall.ps1` (PowerShell 7).
- `docs/PROTOCOL.md` — **the wire contract. Single source of truth. Read it before changing any endpoint, frame, or field.**
- `tools/` — dev/test harness (`ws-tail.js`, `reply.js`, `integration-test.js`, `mcp-smoke.js`).

## Conventions (important)
- **Protocol-first**: any change to endpoints / WS frames / discovery payload / notification shape must stay consistent with `docs/PROTOCOL.md` (update the doc + all of Hub, MCP, client).
- **Platform code uses conditional imports**: `import 'x_stub.dart' if (dart.library.io) 'x_io.dart'`. Desktop-only plugins (tray/window/local_notifier/launch_at_startup) and `dart:io`/`cln_hub` must never reach the web build. Guard runtime calls with `Platform.isWindows`/`isAndroid`.
- **Hub is pure Dart** (no Flutter import) so it's testable with `dart test` and runnable via `dart run` without the GUI toolchain.
- **Notifications must never crash the agent**: all Hub/poster/MCP calls are wrapped in try/catch + timeouts and degrade silently if the Hub is down. The MCP server never writes to stdout (stderr only) — stdout is the JSON-RPC channel.
- Identity (token/fingerprint/alias) persists in `~/.cln/hub.json`.

## Commands (prepend Flutter to PATH first)
```
# Hub
cd packages/hub && dart analyze && dart test
# MCP
npm --prefix mcp-server ci && npm --prefix mcp-server run build
# App
flutter analyze app
cd app && flutter test test/models_test.dart test/discovery_test.dart test/widget_test.dart
# End-to-end (Hub running on :53319)
dart run packages/hub/bin/hub_server.dart
node tools/integration-test.js && node tools/mcp-smoke.js
```
`app/test/live_hub_test.dart` requires a running Hub on :53319 (skips otherwise).

## Verification rule
Before claiming a change is done: run `dart analyze`/`flutter analyze` (must be clean — warnings fail) and the relevant tests. For Hub/protocol changes, run `tools/integration-test.js` against a live Hub.

## Toolchain notes
- Hub + analyze + `dart test` + `flutter test` + `flutter build web`: no Visual Studio needed.
- `flutter build windows`: needs VS "Desktop development with C++". `flutter build apk`: needs Android SDK 36 + licenses.

## Ports
Discovery UDP multicast `224.0.0.167:53318`; Hub HTTP/WS `53319` (fallback scan 53319–53329).
