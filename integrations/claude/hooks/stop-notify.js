#!/usr/bin/env node
"use strict";
// Worker behind the Claude Code "Stop" hook (stop-notify.ps1 pipes the raw hook
// JSON here). Builds a human-readable summary of what Claude just said and posts
// it to the local Hub as a `complete` notification.
//
// Hook payload: { session_id, transcript_path, cwd, hook_event_name:"Stop",
//                 stop_hook_active, last_assistant_message? }
//
// The Hub is resolved FIRST: if none is listening the hook exits 0 immediately,
// without reading the transcript or running the summarizer.
//
// Summary source, in order:
//   1. `last_assistant_message` from the hook payload,
//   2. the last assistant text block in the JSONL transcript,
//   3. the literal fallback "Claude finished.".
// With CLN_SUMMARY_LANG set (e.g. `ko`) a short `claude -p --model haiku` call
// condenses that text into 1-2 sentences in the requested language; any failure
// falls back to the cleaned/truncated original. PRIVACY: that opt-in path sends
// up to SUMMARY_INPUT_MAX chars of the final message to Anthropic through the
// user's own Claude CLI. Unset (the default) nothing leaves the machine.
//
// Env: CLN_SUMMARY_LANG (opt-in LLM summary), CLN_SUMMARY_MAX (default 600),
//      CLN_DEBUG (print the computed summary to stderr),
//      CLN_HOOK_NESTED (set inside the nested `claude -p` call → exit at once).
//
// Never throws, never blocks the agent, always exits 0.

const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

const {
  postNotify,
  cleanForNotification,
  resolveBase,
} = require("../../shared/post-notify-lib.js");

const FALLBACK_SUMMARY = "Claude finished.";
const DEFAULT_SUMMARY_MAX = 600;
const SUMMARY_INPUT_MAX = 6000; // chars fed to the summarizer
const SUMMARY_MIN_CHARS = 120; // shorter messages are already notification-sized
const CLAUDE_TIMEOUT_MS = 30000;
const TRANSCRIPT_TAIL_BYTES = 2 * 1024 * 1024;
const WATCHDOG_MS = 45000;

const LANG_LABELS = { ko: "한국어", en: "English", ja: "日本語" };

function debug(msg) {
  if (!process.env.CLN_DEBUG) return;
  process.stderr.write(`[cln] stop-notify: ${msg}\n`);
}

async function readInput() {
  if (process.argv[2]) {
    try {
      return JSON.parse(process.argv[2]);
    } catch {
      /* fall through to stdin */
    }
  }

  const chunks = [];
  for await (const c of process.stdin) chunks.push(c);

  const raw = Buffer.concat(chunks).toString("utf8").trim();
  if (!raw) return null;

  try {
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

// --- final-message extraction -------------------------------------------------

function textFromMessage(message) {
  if (!message) return "";

  const content = message.content;
  if (typeof content === "string") return content.trim();
  if (!Array.isArray(content)) return "";

  const parts = [];
  for (const block of content) {
    if (!block || block.type !== "text") continue;
    const t = typeof block.text === "string" ? block.text.trim() : "";
    if (t) parts.push(t);
  }

  return parts.join("\n\n").trim();
}

function readTail(filePath, maxBytes) {
  const stat = fs.statSync(filePath);
  if (stat.size <= maxBytes) return fs.readFileSync(filePath, "utf8");

  const fd = fs.openSync(filePath, "r");
  try {
    const buf = Buffer.alloc(maxBytes);
    fs.readSync(fd, buf, 0, maxBytes, stat.size - maxBytes);
    return buf.toString("utf8");
  } finally {
    fs.closeSync(fd);
  }
}

// Walks the JSONL transcript backwards for the last assistant entry that carries
// a non-empty text block (tool_use-only turns are skipped).
function finalMessageFromTranscript(transcriptPath) {
  if (!transcriptPath || typeof transcriptPath !== "string") return "";

  let raw = "";
  try {
    raw = readTail(transcriptPath, TRANSCRIPT_TAIL_BYTES);
  } catch (e) {
    debug(`transcript unreadable: ${e}`);
    return "";
  }

  const lines = raw.split(/\r?\n/);
  for (let i = lines.length - 1; i >= 0; i--) {
    const line = lines[i].trim();
    if (!line) continue;

    let entry = null;
    try {
      entry = JSON.parse(line);
    } catch {
      continue; // truncated first line of the tail, or a non-JSON line
    }

    if (!entry || entry.type !== "assistant") continue;

    const text = textFromMessage(entry.message);
    if (text) return text;
  }

  return "";
}

function finalMessage(hook) {
  const direct =
    typeof hook.last_assistant_message === "string" ? hook.last_assistant_message.trim() : "";
  if (direct) {
    debug("source=last_assistant_message");
    return direct;
  }

  const fromTranscript = finalMessageFromTranscript(hook.transcript_path);
  if (fromTranscript) {
    debug("source=transcript");
    return fromTranscript;
  }

  debug("source=fallback");
  return "";
}

// --- optional LLM summary -----------------------------------------------------

function emptyMcpConfigPath() {
  const dir = path.join(os.homedir(), ".cln");
  const file = path.join(dir, "empty-mcp.json");

  if (!fs.existsSync(file)) {
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(file, JSON.stringify({ mcpServers: {} }), "utf8");
  }

  return file;
}

function quoteArg(a) {
  if (a === '') return '""'; // empty args must survive the shell
  if (!/[\s"]/.test(a)) return a;
  return `"${a.replace(/"/g, '\\"')}"`;
}

// Runs `claude -p` in a deliberately powerless configuration: the text being
// summarized is untrusted (it is whatever the assistant just printed, which may
// quote injected content), so the nested run gets no tools, no skills, no user
// settings and no MCP servers:
//   --tools ''              no built-in tools (no Bash/Edit/Read/WebFetch)
//   --disable-slash-commands  no skills
//   --setting-sources ''    ignore user/project/local settings (and their hooks)
//   --strict-mcp-config + an empty --mcp-config: no MCP servers at all, in
//                           particular not localnotify (it would register a
//                           bogus session)
// CLN_HOOK_NESTED additionally short-circuits our own hooks. Returns "" on any
// failure — the caller then keeps the plain cleaned text.
function runClaudeSummary(text, lang) {
  const label = LANG_LABELS[lang] || lang;
  const prompt = [
    `다음은 AI 코딩 어시스턴트가 사용자에게 보낸 마지막 메시지다. 핸드폰 알림용으로 ${label}로 1~2문장(최대 200자) 요약만 출력해라. 다른 말 없이 요약문만.`,
    "",
    text.slice(0, SUMMARY_INPUT_MAX),
  ].join("\n");

  const mcpConfig = emptyMcpConfigPath();
  const args = [
    "-p",
    "--model",
    "haiku",
    "--output-format",
    "text",
    "--no-session-persistence",
    "--tools",
    "",
    "--disable-slash-commands",
    "--setting-sources",
    "",
    "--strict-mcp-config",
    "--mcp-config",
    mcpConfig,
  ];
  const opts = {
    input: prompt,
    encoding: "utf8",
    env: Object.assign({}, process.env, { CLN_HOOK_NESTED: "1" }),
    cwd: os.tmpdir(),
    timeout: CLAUDE_TIMEOUT_MS,
    windowsHide: true,
    maxBuffer: 4 * 1024 * 1024,
    shell: false,
  };

  let res = spawnSync("claude", args, opts);

  // On Windows the CLI may only exist as claude.cmd, which Node refuses to spawn
  // without a shell — retry through the shell with explicit quoting.
  if (res.error && res.error.code === "ENOENT" && process.platform === "win32") {
    debug("claude not on PATH as an executable; retrying claude.cmd via shell");
    const cmdline = ["claude.cmd", ...args.map(quoteArg)].join(" ");
    res = spawnSync(cmdline, Object.assign({}, opts, { shell: true }));
  }

  if (res.error) {
    debug(`claude -p failed: ${res.error}`);
    return "";
  }
  if (res.status !== 0) {
    debug(`claude -p exited ${res.status}: ${String(res.stderr || "").trim().slice(0, 300)}`);
    return "";
  }

  return String(res.stdout || "").trim();
}

function summaryMax() {
  const raw = Number(process.env.CLN_SUMMARY_MAX);
  if (Number.isFinite(raw) && raw > 0) return Math.floor(raw);
  return DEFAULT_SUMMARY_MAX;
}

// --- main ---------------------------------------------------------------------

(async () => {
  try {
    if (process.env.CLN_HOOK_NESTED) process.exit(0); // recursion guard

    // Guards the two hangs nothing else bounds: stdin never closing (readInput()
    // would await forever) and an async post that never settles. The nested
    // `claude -p` summarizer is NOT one of them — spawnSync enforces its own
    // CLAUDE_TIMEOUT_MS (30s). Deliberately not .unref()'d: an unref'd timer is
    // ignored by the event loop, so it could neither hold the process together
    // nor fire to kill it while stdin hangs. Every exit path calls process.exit,
    // which discards the pending timer, so a fast run does not linger.
    // WATCHDOG_MS must exceed 30s (child) + postNotify budget and stay under
    // Claude Code's 60s default hook timeout.
    setTimeout(() => {
      process.stderr.write("[cln] stop-notify: watchdog fired; exiting\n");
      process.exit(0);
    }, WATCHDOG_MS);

    // Resolve the Hub BEFORE doing any work: with no Hub listening there is
    // nobody to notify, so the (expensive) transcript read and `claude -p`
    // summary must not run at all. Reused below so we scan the ports once.
    const base = await resolveBase();
    if (!base) {
      process.stderr.write("[cln] hub offline; notification skipped\n");
      process.exit(0);
    }

    const hook = await readInput();
    if (!hook) {
      process.stderr.write("[cln] stop-notify: missing/invalid hook payload\n");
      process.exit(0);
    }

    const projectDir = String(hook.cwd || process.cwd());
    const max = summaryMax();

    const raw = finalMessage(hook);
    const cleanedFull = cleanForNotification(raw, 0); // untruncated, for the summarizer
    let summary = cleanForNotification(raw, max) || FALLBACK_SUMMARY;
    let summarized = false;

    const lang = String(process.env.CLN_SUMMARY_LANG || "").trim();
    if (lang && cleanedFull.length > SUMMARY_MIN_CHARS) {
      let llm = "";
      try {
        llm = runClaudeSummary(cleanedFull, lang);
      } catch (e) {
        debug(`summarizer threw: ${e}`);
      }

      const cleanedLlm = cleanForNotification(llm, max);
      if (cleanedLlm) {
        summary = cleanedLlm;
        summarized = true;
      }
    }

    debug(`summarized=${summarized} len=${summary.length} summary=${JSON.stringify(summary)}`);

    // Claude's Stop payload has no stop_reason today; only treat an explicit
    // non-end_turn value as an error instead of inventing one.
    const stopReason = typeof hook.stop_reason === "string" ? hook.stop_reason : "";
    const type = stopReason && stopReason !== "end_turn" ? "error" : "complete";

    await postNotify(
      {
        sessionId: null,
        projectDir,
        agent: "claude",
        type,
        summary,
        meta: {
          claudeSessionId: hook.session_id ? String(hook.session_id) : undefined,
          stopHookActive: Boolean(hook.stop_hook_active),
          summarized,
        },
      },
      { base },
    );
  } catch (e) {
    process.stderr.write(`[cln] stop-notify: ${e}\n`);
  }

  process.exit(0);
})();
