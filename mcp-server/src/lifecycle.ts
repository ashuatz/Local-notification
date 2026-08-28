import type { Identity } from "./identity.js";
import * as hub from "./hubClient.js";
import { log } from "./log.js";

const HEARTBEAT_MS = 15_000;

export type SessionState = "active" | "waiting" | "ended";

// The state the heartbeat reports. `ask` flips it to "waiting" while it is
// blocked so the periodic ping cannot overwrite the Hub's `waiting` state
// (which is what drives the "awaiting reply" badge on the user's devices).
let currentState: SessionState = "active";

export function setSessionState(state: SessionState): void {
  currentState = state;
}

export function getSessionState(): SessionState {
  return currentState;
}

/**
 * Register the session on start, heartbeat periodically, and best-effort
 * deregister on exit. The Hub also evicts sessions whose lastSeen is stale
 * (TTL ~45s), so a hard kill that skips deregister still self-cleans.
 */
export function startLifecycle(id: Identity): void {
  void hub.register(id);

  const hb = setInterval(() => {
    void hub.heartbeat(id.sessionId, currentState);
  }, HEARTBEAT_MS);
  if (typeof hb.unref === "function") hb.unref();

  let done = false;
  const shutdown = (signal: string): void => {
    if (done) return;
    done = true;
    clearInterval(hb);
    log(`shutdown (${signal})`);
    void hub.deregister(id.sessionId);
    setTimeout(() => process.exit(0), 250);
  };

  process.on("SIGINT", () => shutdown("SIGINT"));
  process.on("SIGTERM", () => shutdown("SIGTERM"));
  process.on("beforeExit", () => {
    void hub.deregister(id.sessionId);
  });
}
