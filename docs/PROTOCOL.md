# cln/1 — LocalNotification Wire Protocol

> Single source of truth for every component (Dart Hub, TS MCP server, hooks, Flutter clients).
> Protocol id string: **`cln/1`**. Base HTTP path: **`/api/cln/v1`**.

LAN-local, no cloud, no relay, no DB. Each PC runs a **Hub** (embedded in the Flutter desktop app, or
standalone via `dart run`). Producers (MCP server, CLI hooks) push notifications into the Hub; subscriber
clients (Android phone, other PCs, the host PC's own UI) receive them over WebSocket and may send back
**one** reply per request.

---

## 0. Transport & encoding

- HTTP/1.1 + WebSocket over plain TCP (no TLS in v1; self-signed TLS is a future option).
- All bodies are UTF-8 JSON unless stated. `Content-Type: application/json`.
- Every JSON body and discovery datagram carries `"protocol": "cln/1"`. Receivers **MUST drop** any message
  whose `protocol` field is absent or not `cln/1` (this is how we ignore LocalSend packets on the shared
  multicast group).
- Timestamps (`ts`, `startedAt`, …): integer epoch milliseconds (UTC).

### Ports (defaults)
| Purpose | Default | Notes |
|---|---|---|
| Discovery (UDP multicast) | **53318** | group `224.0.0.167` |
| Hub HTTP + WebSocket (TCP) | **53319** | if occupied, bind first free in `53319–53329` and **advertise the actually-bound port** |

The HTTP server binds `0.0.0.0` (`InternetAddress.anyIPv4`) so LAN peers can reach it. Windows: requires the
network profile to be **Private** and inbound firewall rules for UDP 53318 + the bound TCP port.

---

## 1. Authentication & pairing

A request is **trusted-local** if its remote address is loopback (`127.0.0.1` / `::1`). Producers (MCP server,
hooks) are always trusted-local. LAN clients are **remote** and must authenticate.

- **Token**: a random string minted by the Hub. Remote requests present it as `Authorization: Bearer <token>`
  (HTTP) or `?token=<token>` (WebSocket, since native clients set it on the upgrade URL).
- **Auth matrix**:

| Endpoint | trusted-local | remote |
|---|---|---|
| `/health`, `/info`, `/pair/*` | open | open (pairing bootstrap) |
| `/sessions/*` (lifecycle), `/notify`, `/reply/wait` | open | token required |
| `/sessions` (list), `/reply`, WebSocket `/ws` | open | token required |

- **Pairing flow** (remote client obtains a token):
  1. Client discovers Hub (multicast or manual IP) → `GET /api/cln/v1/info`.
  2. Client calls `POST /api/cln/v1/pair/request {protocol, deviceName}` → Hub shows a **6-digit PIN** in its
     UI and returns `{pairingId}`.
  3. Client calls `POST /api/cln/v1/pair/confirm {protocol, pairingId, pin}` → on match, returns
     `{token, hubFingerprint}`. Client stores `{hubFingerprint → token}`.
  - **QR shortcut**: the Hub UI may display a QR encoding `{host, hubPort, fingerprint, token}`; scanning it
    skips the PIN exchange (the token is conveyed directly).
- MVP may ship a single Hub-wide token (one PIN for all devices); per-device tokens + revocation come later.
- Remote requests with a missing/invalid token → **401** `{ok:false, error:"unauthorized"}`.
- **Reply authorization (known MVP limitation)**: with a single shared token, any holder is trusted — there is currently no per-device check that the replier "owns" a given `requestId`. All paired devices are assumed to be the user's own. Per-device tokens + reply-origin binding (so only the intended device may answer a given `ask`) are a planned enhancement alongside per-device pairing.

---

## 2. Enumerations

```
SessionState     : "active" | "waiting" | "ended"
NotificationType : "complete" | "needs_input" | "error" | "custom"
Agent            : "claude" | "codex" | "other"
NotificationSource : "hook" | "mcp"
```

`waiting` = an `ask` is outstanding (session is blocked on a human reply).

---

## 3. Objects

### Session
```json
{
  "sessionId": "uuid",         // minted by MCP server at startup (one per process)
  "label": "LocalNotification",// basename(projectDir)
  "agent": "claude",
  "projectDir": "d:\\Dev\\LocalNotification",
  "pid": 12345,
  "state": "active",
  "startedAt": 1733300000000,
  "lastSeen": 1733300012000,   // updated by heartbeat; Hub evicts if now-lastSeen > 45000ms
  "lastNotificationType": "complete" | null
}
```

### Notification
```json
{
  "notificationId": "uuid",
  "sessionId": "uuid" | null,        // resolved by correlation; may be null if unmatched
  "matchedSessionId": "uuid" | null,
  "agent": "claude",
  "projectDir": "d:\\Dev\\...",
  "type": "complete",
  "title": "Build finished" | null,
  "summary": "All tests pass. Ready for review.",
  "replyable": false,                 // true ⇒ a `requestId` is present and a reply is awaited
  "requestId": "uuid" | null,
  "source": "mcp",
  "ts": 1733300012345
}
```

### Reply
```json
{ "requestId": "uuid", "text": "yes, ship it", "ts": 1733300050000 }
```

### HubInfo (announcement / `GET /info` body)
```json
{
  "protocol": "cln/1",
  "alias": "ASHU-DESKTOP",
  "deviceType": "desktop",        // "desktop" | "mobile"
  "host": "192.168.0.10",
  "hubPort": 53319,
  "wsPath": "/api/cln/v1/ws",
  "fingerprint": "sha256-ish-stable-id",  // stable Hub identity (survives IP changes)
  "sessionCount": 2,
  "sessionsDigest": "crc-or-hash",         // changes when the session set changes
  "ts": 1733300012345
}
```

---

## 4. HTTP endpoints (base `/api/cln/v1`)

### Session lifecycle — MCP server → Hub (trusted-local)
- `POST /sessions/register`
  body `{protocol, sessionId, label, agent, projectDir, pid, startedAt}`
  → `200 {ok:true, heartbeatSec:15}`
- `POST /sessions/heartbeat`
  body `{protocol, sessionId, state}` → `200 {ok:true}` · `404 {ok:false,error:"unknown_session"}` (client must re-register)
- `POST /sessions/deregister`
  body `{protocol, sessionId}` → `200 {ok:true}`

### Notification ingest — MCP `notify`/`ask` AND hooks
- `POST /notify`
  body `{protocol, sessionId|null, projectDir, agent, type, title?, summary, replyable?:bool, source, ts, meta?}`
  → `200 {ok:true, notificationId, requestId|null, matchedSessionId|null}`
  - **Correlation (keystone)** — resolve target session, in order:
    1. exact `sessionId` if present and known;
    2. else newest **active** session with matching `projectDir` **and** `agent`;
    3. else unmatched (`matchedSessionId:null`) — still broadcast to all subscribers (never drop).
  - **Dedup/upgrade** — within a **10s** window keyed by `(matchedSessionId ‖ projectDir, type)`: a `source:"mcp"`
    notification (rich `summary`) **replaces/upgrades** a prior `source:"hook"` one (emit a single
    `notification` event, or a `notification` followed by an `notification` update with the same
    `notificationId`). A hook arriving after an mcp one in-window is suppressed.
  - If `replyable:true`, the Hub mints a `requestId`, stores an open reply-request with deadline
    `ts + (timeoutSec*1000)` (timeoutSec conveyed in `meta.timeoutSec`, default 300), sets matched session
    `state:"waiting"`, and includes `requestId` in the broadcast `notification`.

### Reply path — the one round-trip
- `GET /reply/wait?requestId=<id>&waitSec=<=30` — **long-poll** (MCP server, trusted-local).
  Blocks up to `min(waitSec, remaining-until-deadline)`. Returns one of:
  - `200 {status:"reply", text}` — a reply arrived (returned exactly once);
  - `200 {status:"pending"}` — `waitSec` elapsed, request still open → caller should poll again;
  - `200 {status:"timeout"}` — request deadline passed with no reply;
  - `200 {status:"consumed"}` — reply already returned to a prior wait;
  - `404 {status:"unknown"}` — no such requestId.
  `ask` loops re-polling on `pending` until its own deadline.
- `POST /reply` — subscriber client sends the reply (remote ⇒ token).
  body `{protocol, requestId, text}` →
  - `200 {ok:true}` — accepted; wakes the waiting `reply/wait`; broadcasts `reply_consumed`; session → `active`;
  - `409 {ok:false, reason:"consumed"}` — someone already replied (1 reply per request);
  - `410 {ok:false, reason:"expired"}` — past deadline;
  - `404 {ok:false, reason:"unknown"}`.

### Query / meta
- `GET /health` → `200 {ok:true, protocol:"cln/1", uptimeSec}` (open)
- `GET /info` → `200 <HubInfo>` (open)
- `GET /sessions` → `200 {protocol:"cln/1", sessions:[Session,…]}` (remote ⇒ token)
- `POST /register` → LocalSend-style subnet-scan fallback target: records the calling peer and replies with own
  `<HubInfo>`. body `{protocol, ...peerInfo}` (open)
- `POST /pair/request`, `POST /pair/confirm` — see §1 (open)

Errors use `{ok:false, error:"..."}` with appropriate HTTP status (400 malformed, 401 unauthorized, 404, 409, 410).

---

## 5. WebSocket — `GET /api/cln/v1/ws` (remote ⇒ `?token=`)

On connect the Hub immediately sends `hello` then `snapshot`. All frames are JSON objects with a `type` field.

**Server → client**
```jsonc
{"type":"hello","protocol":"cln/1","host":"192.168.0.10","alias":"ASHU-DESKTOP","hubVersion":"1.0.0"}
{"type":"snapshot","sessions":[ Session, … ]}
{"type":"session_added","session": Session }
{"type":"session_updated","session": Session }
{"type":"session_removed","sessionId":"uuid"}
{"type":"notification","notification": Notification }
{"type":"reply_consumed","requestId":"uuid"}   // lock the reply box on every device
{"type":"pong"}
```

**Client → server**
```jsonc
{"type":"ping"}                                  // keepalive; Hub responds {"type":"pong"}
{"type":"reply","requestId":"uuid","text":"..."} // optional alt to POST /reply (same semantics)
```

v1 fans out **all** events to every connected client (no server-side per-session filtering). Subscription
preferences (which sessions to *notify the user about*) are a **client-side** concern; the wire delivers
everything and the client decides what to surface. (`subscribe`/`filter` frames are reserved for a later
version.)

Reconnect: client uses exponential backoff + jitter (1s→30s cap). After reconnect it relies on the fresh
`snapshot` to reconcile state; any reply boxes for `requestId`s no longer open are closed via `reply_consumed`
or absence from a re-query.

---

## 6. Discovery (UDP multicast)

- Group `224.0.0.167`, port `53318`. Hub joins the group, enables `multicastLoopback` (so the host PC's own
  UI/client can discover it), and:
  - **announces** the `<HubInfo>` datagram every **5s** and immediately (1s debounce) when the session set
    changes;
  - **listens** for peer announcements; **drops** datagrams where `protocol != "cln/1"`.
- Clients that hear an announcement with a changed `sessionsDigest` pull `GET /sessions` (or rely on their open
  WS). Identity is keyed on `fingerprint`, not `host:port`, so IP changes don't create duplicates.
  - The Hub **MUST persist its `fingerprint`** (and token) across restarts (e.g. `~/.cln/hub.json`) — otherwise a
    restarted Hub announces a new fingerprint and clients show it as a duplicate device.
- **Fallback (multicast blocked / AP isolation)**: client may `POST /register` to each host in the local /24 on
  the candidate port range, and/or the user enters `host:port` (or scans a QR) manually. Manual connect is
  always available.

---

## 7. Versioning & compatibility

- Wire is versioned by the `cln/1` string and the `/api/cln/v1` path. Breaking changes ⇒ `cln/2` + `/v2`.
- `hello` carries `hubVersion`; clients may warn on mismatch but must tolerate unknown extra fields
  (forward-compatible parsing). Unknown enum values degrade to `other`/`custom`.
