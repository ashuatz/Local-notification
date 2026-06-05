#!/usr/bin/env node
"use strict";
// CLI wrapper around postNotify(). Reads a JSON notification descriptor from
// argv[2] or stdin and forwards it to the local Hub. Always exits 0.
//
// Input shape: { projectDir, agent?, type?, title?, summary?, sessionId?, meta? }

const { postNotify } = require("./post-notify-lib.js");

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

(async () => {
  const input = await readInput();
  if (!input || !input.projectDir) {
    process.stderr.write("[cln] post-notify: missing/invalid input (need projectDir)\n");
    process.exit(0);
  }
  await postNotify({
    sessionId: input.sessionId ?? null,
    projectDir: input.projectDir,
    agent: input.agent ?? "other",
    type: input.type ?? "complete",
    title: input.title,
    summary: input.summary ?? "",
    meta: input.meta,
  });
  process.exit(0);
})();
