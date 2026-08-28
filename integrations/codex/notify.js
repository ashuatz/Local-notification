#!/usr/bin/env node
"use strict";
// Codex CLI `notify` program. Codex appends the event JSON as a single argv
// argument, e.g. { type:"agent-turn-complete", "thread-id", "turn-id", cwd,
// "last-assistant-message", ... }. Maps it to a cln notification. Always exits 0.

// Codex has no turn-start event (only agent-turn-complete / approval events), so
// there is no counterpart to the Claude UserPromptSubmit activity hook here.

const { postNotify, cleanForNotification } = require("../shared/post-notify-lib.js");

(async () => {
  let n = {};
  try {
    n = JSON.parse(process.argv[2] || "{}");
  } catch {
    n = {};
  }

  const type = n.type === "agent-turn-complete" ? "complete" : "custom";
  const summary =
    cleanForNotification(String(n["last-assistant-message"] || ""), 1000) ||
    "Codex finished a turn.";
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
