#!/usr/bin/env node
"use strict";
// Codex CLI `notify` program. Codex appends the event JSON as a single argv
// argument, e.g. { type:"agent-turn-complete", "thread-id", "turn-id", cwd,
// "last-assistant-message", ... }. Maps it to a cln notification. Always exits 0.

const { postNotify } = require("../shared/post-notify-lib.js");

(async () => {
  let n = {};
  try {
    n = JSON.parse(process.argv[2] || "{}");
  } catch {
    n = {};
  }

  const type = n.type === "agent-turn-complete" ? "complete" : "custom";
  const summary = String(n["last-assistant-message"] || "Codex finished a turn.").slice(0, 1000);
  const projectDir = n.cwd || process.env.PROJECT_DIR || process.cwd();

  await postNotify({
    sessionId: null,
    projectDir,
    agent: "codex",
    type,
    summary,
    meta: { threadId: n["thread-id"], turnId: n["turn-id"], codexType: n.type },
  });
  process.exit(0);
})();
