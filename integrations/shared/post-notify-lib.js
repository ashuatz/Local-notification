"use strict";
// Shared notification poster used by Claude/Codex hooks. Plain CommonJS, no deps
// (Node 18+ global fetch). Resolves the local Hub by probing the port range in
// parallel, then POSTs /notify (or /sessions/activity). NEVER throws to the
// caller — a notification failure must never block or crash the agent.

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

// Probes every candidate port in PARALLEL, so an offline Hub costs one probe
// timeout (~1.2s) instead of one per port (~13s for the full 53319-53329 range).
// The lowest responding port wins. With CLN_HUB_PORT set the candidate list is a
// single port, so that path is unchanged.
async function resolveBase() {
  const candidates = ports();

  const alive = await Promise.all(candidates.map(probe));

  const index = alive.findIndex(Boolean);
  if (index === -1) return null;

  return `http://${HOST}:${candidates[index]}${BASE}`;
}

// `opts.base` lets a caller that already resolved the Hub (e.g. the Stop hook,
// which resolves first so it can skip its summarizer when the Hub is down) reuse
// that base instead of paying for a second port scan. Omit it and we resolve.
async function postNotify(input, opts) {
  const base = (opts && opts.base) || (await resolveBase());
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

// Tells the Hub that a session started working (see PROTOCOL /sessions/activity).
// Same never-throw contract as postNotify().
async function postActivity(input, opts) {
  const base = (opts && opts.base) || (await resolveBase());
  if (!base) {
    process.stderr.write("[cln] hub offline; activity skipped\n");
    return false;
  }

  const payload = Object.assign({ protocol: PROTOCOL, ts: Date.now() }, input);

  try {
    const res = await fetch(`${base}/sessions/activity`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(4000),
    });
    return res.ok;
  } catch (e) {
    process.stderr.write(`[cln] activity failed: ${e}\n`);
    return false;
  }
}

const DEFAULT_SUMMARY_MAX = 600;

// Turns an assistant message (markdown) into a single plain-text blob suitable
// for an OS/phone notification: code blocks dropped, markdown markers removed,
// whitespace collapsed, capped at `max` characters with an ellipsis.
// `max` defaults to 600; pass 0 or Infinity to skip the cap.
function cleanForNotification(text, max) {
  if (typeof text !== "string" || text.length === 0) return "";

  let out = text.replace(/\r\n/g, "\n");

  // Fenced code blocks: drop the contents, keep a compact marker.
  out = out.replace(/```[\s\S]*?```/g, " [code] ");
  out = out.replace(/~~~[\s\S]*?~~~/g, " [code] ");
  out = out.replace(/```[\s\S]*$/g, " [code] "); // unterminated fence

  // Links / images -> their visible text.
  out = out.replace(/!\[([^\]]*)\]\([^)]*\)/g, "$1");
  out = out.replace(/\[([^\]]*)\]\([^)]*\)/g, "$1");

  // Inline code, emphasis, strikethrough.
  out = out.replace(/`+/g, "");
  out = out.replace(/(\*\*|__)(\s*\S[\s\S]*?)\1/g, "$2");
  out = out.replace(/(\*|_)(\S[^*_]*?)\1/g, "$2");
  out = out.replace(/~~([\s\S]*?)~~/g, "$1");

  // Line-leading markers: rules, headings, quotes, bullets, ordered lists.
  const lines = out.split("\n").map((line) => {
    let l = line.trim();
    if (/^([-*_]\s*){3,}$/.test(l)) return "";
    l = l.replace(/^#{1,6}\s*/, "");
    l = l.replace(/^>\s?/, "");
    l = l.replace(/^[-*+]\s+/, "• ");
    l = l.replace(/^\d+[.)]\s+/, "");
    return l.trim();
  });

  // Collapse whitespace: spaces/tabs -> one space, blank-line runs -> one break.
  out = lines
    .join("\n")
    .replace(/[ \t]+/g, " ")
    .replace(/\n{2,}/g, "\n")
    .replace(/^\n+|\n+$/g, "")
    .trim();

  const limit = max === undefined || max === null ? DEFAULT_SUMMARY_MAX : Number(max);
  if (!Number.isFinite(limit) || limit <= 0) return out;
  if (out.length <= limit) return out;

  return out.slice(0, Math.max(1, limit - 1)).trimEnd() + "…";
}

module.exports = {
  postNotify,
  postActivity,
  cleanForNotification,
  resolveBase,
  PROTOCOL,
  DEFAULT_SUMMARY_MAX,
};
