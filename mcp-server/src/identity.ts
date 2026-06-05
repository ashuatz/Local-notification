import { randomUUID } from "node:crypto";
import { basename } from "node:path";
import { hostname } from "node:os";

export type Agent = "claude" | "codex" | "other";

export interface Identity {
  sessionId: string;
  label: string;
  agent: Agent;
  projectDir: string;
  pid: number;
  host: string;
  startedAt: number;
}

function detectAgent(projectFromClaude: boolean): Agent {
  const a = process.env.CLN_AGENT?.toLowerCase();
  if (a === "claude" || a === "codex" || a === "other") return a;
  return projectFromClaude ? "claude" : "codex";
}

/**
 * Derive a stable-ish session identity. There is no session-id env var from
 * Claude Code / Codex, so we mint a UUID per process and use the project
 * directory (CLAUDE_PROJECT_DIR for Claude, PROJECT_DIR for Codex, else cwd)
 * for the human-readable label + hook correlation key.
 */
export function resolveIdentity(): Identity {
  const claudeDir = process.env.CLAUDE_PROJECT_DIR;
  const projectDir = claudeDir ?? process.env.PROJECT_DIR ?? process.cwd();
  return {
    sessionId: randomUUID(),
    label: basename(projectDir) || projectDir,
    agent: detectAgent(Boolean(claudeDir)),
    projectDir,
    pid: process.pid,
    host: hostname(),
    startedAt: Date.now(),
  };
}
