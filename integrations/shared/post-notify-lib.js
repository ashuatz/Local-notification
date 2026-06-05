"use strict";
// Shared notification poster used by Claude/Codex hooks. Plain CommonJS, no deps
// (Node 18+ global fetch). Resolves the local Hub by scanning the port range,
// then POSTs /notify. NEVER throws to the caller — a notification failure must
// never block or crash the agent.

const PROTOCOL = "cln/1";
const HOST = process.env.CLN_HUB_HOST || "127.0.0.1";
const BASE = "/api/cln/v1";

function ports() {
  const env = process.env.CLN_HUB_PORT;
  if (env && Number.isFinite(Number(env))) return [Number(env)];
  const out = [];
  for (let p = 53319; p <= 53329; p++) out.push(p);
  return out;
}

async function probe(port) {
  try {
    const res = await fetch(`http://${HOST}:${port}${BASE}/health`, {
      signal: AbortSignal.timeout(1200),
    });
    if (!res.ok) return false;
    const b = await res.json().catch(() => ({}));
    return b && b.protocol === PROTOCOL;
  } catch {
    return false;
  }
}

async function resolveBase() {
  for (const p of ports()) {
    if (await probe(p)) return `http://${HOST}:${p}${BASE}`;
  }
  return null;
}

async function postNotify(input) {
  const base = await resolveBase();
  if (!base) {
    process.stderr.write("[cln] hub offline; notification skipped\n");
    return false;
  }
  const payload = Object.assign(
    { protocol: PROTOCOL, source: "hook", ts: Date.now(), replyable: false },
    input,
  );
  try {
    const res = await fetch(`${base}/notify`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(4000),
    });
    return res.ok;
  } catch (e) {
    process.stderr.write(`[cln] notify failed: ${e}\n`);
    return false;
  }
}

module.exports = { postNotify, resolveBase, PROTOCOL };
