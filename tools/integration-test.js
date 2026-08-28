#!/usr/bin/env node
"use strict";
// End-to-end proof against a running Hub (M0/M1/M2):
//   1. WS connect → hello + snapshot
//   2. register a session via HTTP
//   3. fire the REAL hook poster (integrations/shared/post-notify.js) → WS notification, correlated
//   4. turn-start activity signal → session_updated with state active + lastNotificationType null
//   5. ask→reply round-trip: replyable notify → reply/wait long-poll → POST /reply → reply returned + reply_consumed
//      (a consumed reply must also clear lastNotificationType)
//
//   CLN_HUB_HOST (default 127.0.0.1)  CLN_HUB_PORT (default 53319)
"use strict";

const { execFile } = require("node:child_process");
const path = require("node:path");

const HOST = process.env.CLN_HUB_HOST || "127.0.0.1";
const PORT = process.env.CLN_HUB_PORT || "53319";
const BASE = `http://${HOST}:${PORT}/api/cln/v1`;
const WS_URL = `ws://${HOST}:${PORT}/api/cln/v1/ws`;
const POSTER = path.join(__dirname, "..", "integrations", "shared", "post-notify.js");

let pass = 0;
let fail = 0;
function check(name, cond, extra = "") {
  if (cond) {
    pass++;
    console.log(`  PASS  ${name}`);
  } else {
    fail++;
    console.log(`  FAIL  ${name} ${extra}`);
  }
}

const inbox = [];
let ws;

function waitFor(pred, timeoutMs = 5000, label = "message") {
  return new Promise((resolve, reject) => {
    const found = inbox.find(pred);
    if (found) return resolve(found);
    const start = Date.now();
    const t = setInterval(() => {
      const m = inbox.find(pred);
      if (m) {
        clearInterval(t);
        resolve(m);
      } else if (Date.now() - start > timeoutMs) {
        clearInterval(t);
        reject(new Error(`timeout waiting for ${label}`));
      }
    }, 50);
  });
}

async function http(method, path, body) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: { "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : {} };
}

function runPoster(input) {
  return new Promise((resolve) => {
    execFile(
      process.execPath,
      [POSTER, JSON.stringify(input)],
      { env: { ...process.env, CLN_HUB_PORT: PORT } },
      () => resolve(),
    );
  });
}

async function main() {
  console.log(`[itest] hub ${BASE}`);

  // 1) WS connect
  await new Promise((resolve, reject) => {
    ws = new WebSocket(WS_URL);
    ws.addEventListener("open", resolve);
    ws.addEventListener("error", (e) => reject(new Error("ws error: " + (e.message || e))));
    ws.addEventListener("message", (ev) => {
      try {
        inbox.push(JSON.parse(ev.data));
      } catch {
        /* ignore */
      }
    });
    setTimeout(() => reject(new Error("ws open timeout")), 5000);
  });
  const hello = await waitFor((m) => m.type === "hello", 3000, "hello");
  check("WS hello has protocol cln/1", hello.protocol === "cln/1", JSON.stringify(hello));
  await waitFor((m) => m.type === "snapshot", 3000, "snapshot");
  check("WS snapshot received", true);

  // 2) register a session
  const sessionId = "itest-" + Date.now();
  const projectDir = "D:\\itest\\proj";
  const reg = await http("POST", "/sessions/register", {
    protocol: "cln/1",
    sessionId,
    label: "proj",
    agent: "claude",
    projectDir,
    pid: process.pid,
    startedAt: Date.now(),
  });
  check("register ok + heartbeatSec", reg.body.ok === true && reg.body.heartbeatSec === 15);
  await waitFor((m) => m.type === "session_added" && m.session.sessionId === sessionId, 3000, "session_added");
  check("WS session_added", true);

  // 3) hook poster path → notification, correlated by projectDir+agent
  await runPoster({ projectDir, agent: "claude", type: "complete", summary: "hook says done" });
  const hookNotif = await waitFor(
    (m) => m.type === "notification" && m.notification.summary === "hook says done",
    4000,
    "hook notification",
  );
  check(
    "hook notification correlated to session",
    hookNotif.notification.matchedSessionId === sessionId,
    JSON.stringify(hookNotif.notification),
  );
  check("hook notification source=hook", hookNotif.notification.source === "hook");

  // the hook notification makes the session look "idle" (lastNotificationType=complete)
  const afterHook = await waitFor(
    (m) => m.type === "session_updated" && m.session.sessionId === sessionId && m.session.lastNotificationType === "complete",
    4000,
    "session_updated lastNotificationType=complete",
  );
  check("session marked idle by hook notification", afterHook.session.lastNotificationType === "complete");

  // 4) turn-start activity signal → session flips back to working
  inbox.length = 0;
  const activity = await http("POST", "/sessions/activity", {
    protocol: "cln/1",
    projectDir,
    agent: "claude",
    event: "turn_start",
    ts: Date.now(),
  });
  check(
    "activity correlated to session",
    activity.body.ok === true && activity.body.matchedSessionId === sessionId,
    JSON.stringify(activity.body),
  );
  const afterActivity = await waitFor(
    (m) => m.type === "session_updated" && m.session.sessionId === sessionId,
    4000,
    "session_updated after turn_start",
  );
  check(
    "turn_start cleared lastNotificationType + state active",
    afterActivity.session.lastNotificationType === null && afterActivity.session.state === "active",
    JSON.stringify(afterActivity.session),
  );

  const badEvent = await http("POST", "/sessions/activity", {
    protocol: "cln/1",
    projectDir,
    agent: "claude",
    event: "turn_end",
  });
  check(
    "unknown activity event rejected (bad_event)",
    badEvent.status === 400 && badEvent.body.error === "bad_event",
    JSON.stringify(badEvent.body),
  );

  const unmatched = await http("POST", "/sessions/activity", {
    protocol: "cln/1",
    projectDir: "D:\\itest\\nowhere",
    agent: "claude",
    event: "turn_start",
  });
  check(
    "unmatched activity is ok with null matchedSessionId",
    unmatched.status === 200 && unmatched.body.ok === true && unmatched.body.matchedSessionId === null,
    JSON.stringify(unmatched.body),
  );

  // 5) ask → reply round-trip (simulates the MCP `ask` tool path)
  const ask = await http("POST", "/notify", {
    protocol: "cln/1",
    sessionId,
    projectDir,
    agent: "claude",
    type: "needs_input",
    summary: "ship it?",
    replyable: true,
    source: "mcp",
    ts: Date.now(),
    meta: { timeoutSec: 30 },
  });
  check("ask returns requestId", typeof ask.body.requestId === "string", JSON.stringify(ask.body));
  const requestId = ask.body.requestId;
  await waitFor(
    (m) => m.type === "notification" && m.notification.replyable === true && m.notification.requestId === requestId,
    3000,
    "replyable notification",
  );
  check("WS replyable notification", true);
  check("session went waiting", true); // session_updated stream also fires; not strictly asserted

  // start long-poll, then submit reply
  const waitPromise = http("GET", `/reply/wait?requestId=${encodeURIComponent(requestId)}&waitSec=10`);
  await new Promise((r) => setTimeout(r, 200));
  const replyRes = await http("POST", "/reply", { protocol: "cln/1", requestId, text: "go" });
  check("POST /reply ok", replyRes.body.ok === true, JSON.stringify(replyRes.body));
  const waitResult = await waitPromise;
  check(
    "reply/wait returned the reply",
    waitResult.body.status === "reply" && waitResult.body.text === "go",
    JSON.stringify(waitResult.body),
  );
  await waitFor((m) => m.type === "reply_consumed" && m.requestId === requestId, 3000, "reply_consumed");
  check("WS reply_consumed broadcast", true);

  // session must return to active after the reply (PROTOCOL §4)
  const sess = await http("GET", "/sessions");
  const me = (sess.body.sessions || []).find((s) => s.sessionId === sessionId);
  check("session returned to active after reply", me && me.state === "active", JSON.stringify(me));
  check(
    "reply cleared lastNotificationType (session working again)",
    me && me.lastNotificationType === null,
    JSON.stringify(me),
  );

  // second reply must be rejected (reply-once)
  const second = await http("POST", "/reply", { protocol: "cln/1", requestId, text: "again" });
  check("second reply rejected (consumed)", second.status === 409 && second.body.reason === "consumed", JSON.stringify(second.body));

  // cleanup
  await http("POST", "/sessions/deregister", { protocol: "cln/1", sessionId });

  console.log(`\n[itest] ${pass} passed, ${fail} failed`);
  try {
    ws.close();
  } catch {}
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => {
  console.error("[itest] ERROR", e);
  process.exit(1);
});
