import type { Identity } from "./identity.js";
import { log } from "./log.js";

const PROTOCOL = "cln/1";
const HOST = process.env.CLN_HUB_HOST ?? "127.0.0.1";
const BASE_PATH = "/api/cln/v1";

function candidatePorts(): number[] {
  const env = process.env.CLN_HUB_PORT;
  if (env && Number.isFinite(Number(env))) return [Number(env)];
  const ports: number[] = [];
  for (let p = 53319; p <= 53329; p++) ports.push(p);
  return ports;
}

let cachedBase: string | null = null;

interface JsonResult {
  status: number;
  body: any;
}

async function fetchJson(
  url: string,
  init: RequestInit & { timeoutMs?: number } = {},
): Promise<JsonResult> {
  const { timeoutMs = 4000, ...rest } = init;
  const res = await fetch(url, { ...rest, signal: AbortSignal.timeout(timeoutMs) });
  const text = await res.text();
  const body = text ? JSON.parse(text) : {};
  return { status: res.status, body };
}

async function probe(port: number): Promise<boolean> {
  try {
    const { status, body } = await fetchJson(`http://${HOST}:${port}${BASE_PATH}/health`, {
      timeoutMs: 1500,
    });
    return status === 200 && body?.protocol === PROTOCOL;
  } catch {
    return false;
  }
}

async function resolveBase(force = false): Promise<string | null> {
  if (cachedBase && !force) return cachedBase;
  for (const port of candidatePorts()) {
    if (await probe(port)) {
      cachedBase = `http://${HOST}:${port}${BASE_PATH}`;
      log(`hub at ${cachedBase}`);
      return cachedBase;
    }
  }
  cachedBase = null;
  return null;
}

async function post(path: string, payload: unknown, timeoutMs = 4000): Promise<any | null> {
  for (let attempt = 0; attempt < 2; attempt++) {
    const base = await resolveBase(attempt === 1);
    if (!base) {
      log(`hub unavailable, skipping POST ${path}`);
      return null;
    }
    try {
      const { body } = await fetchJson(`${base}${path}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
        timeoutMs,
      });
      return body;
    } catch (e) {
      log(`POST ${path} attempt ${attempt} failed: ${String(e)}`);
      cachedBase = null; // force re-resolve on next attempt
    }
  }
  return null;
}

export interface NotifyInput {
  sessionId: string | null;
  projectDir: string;
  agent: string;
  type: "complete" | "needs_input" | "error" | "custom";
  title?: string;
  summary: string;
  replyable?: boolean;
  meta?: Record<string, unknown>;
}

export interface NotifyResult {
  ok: boolean;
  notificationId?: string;
  requestId?: string | null;
  matchedSessionId?: string | null;
}

export async function register(id: Identity): Promise<any | null> {
  return post("/sessions/register", {
    protocol: PROTOCOL,
    sessionId: id.sessionId,
    label: id.label,
    agent: id.agent,
    projectDir: id.projectDir,
    pid: id.pid,
    startedAt: id.startedAt,
  });
}

export async function heartbeat(
  sessionId: string,
  state: "active" | "waiting" | "ended",
): Promise<any | null> {
  return post("/sessions/heartbeat", { protocol: PROTOCOL, sessionId, state });
}

export async function deregister(sessionId: string): Promise<any | null> {
  return post("/sessions/deregister", { protocol: PROTOCOL, sessionId }, 2000);
}

export async function notify(input: NotifyInput): Promise<NotifyResult | null> {
  return post("/notify", {
    protocol: PROTOCOL,
    source: "mcp",
    ts: Date.now(),
    ...input,
  });
}

export interface ReplyWaitResult {
  status: "reply" | "pending" | "timeout" | "consumed" | "unknown" | "hub_down" | "error";
  text?: string;
}

export async function replyWait(requestId: string, waitSec: number): Promise<ReplyWaitResult> {
  const base = await resolveBase();
  if (!base) return { status: "hub_down" };
  try {
    const { body } = await fetchJson(
      `${base}/reply/wait?requestId=${encodeURIComponent(requestId)}&waitSec=${waitSec}`,
      { method: "GET", timeoutMs: (waitSec + 5) * 1000 },
    );
    return body as ReplyWaitResult;
  } catch (e) {
    log(`replyWait failed: ${String(e)}`);
    return { status: "error" };
  }
}
