#!/usr/bin/env node
"use strict";
// Smoke-test the MCP server over stdio: initialize → tools/list → confirm it
// registered a session with the Hub → tools/call notify. Requires a Hub on
// CLN_HUB_PORT (default 53319).

const { spawn } = require("node:child_process");
const path = require("node:path");

const PORT = process.env.CLN_HUB_PORT || "53319";
const SERVER = path.join(__dirname, "..", "mcp-server", "dist", "index.js");
const PROJECT = "D:\\itest\\mcpproj";

const server = spawn(process.execPath, [SERVER], {
  env: { ...process.env, CLN_HUB_PORT: PORT, CLAUDE_PROJECT_DIR: PROJECT, CLN_AGENT: "claude" },
  stdio: ["pipe", "pipe", "pipe"],
});

let buf = "";
const pending = new Map();
let stdoutPolluted = false;

server.stdout.on("data", (d) => {
  buf += d.toString();
  let idx;
  while ((idx = buf.indexOf("\n")) >= 0) {
    const line = buf.slice(0, idx).trim();
    buf = buf.slice(idx + 1);
    if (!line) continue;
    let msg;
    try {
      msg = JSON.parse(line);
    } catch {
      stdoutPolluted = true;
      console.log("  [stdout non-JSON] " + line);
      continue;
    }
    if (msg.id != null && pending.has(msg.id)) {
      pending.get(msg.id)(msg);
      pending.delete(msg.id);
    }
  }
});
server.stderr.on("data", (d) => process.stderr.write("  [mcp-stderr] " + d));

function send(obj) {
  server.stdin.write(JSON.stringify(obj) + "\n");
}
function req(id, method, params) {
  return new Promise((resolve, reject) => {
    pending.set(id, resolve);
    send({ jsonrpc: "2.0", id, method, params });
    setTimeout(() => reject(new Error(`timeout on ${method}`)), 5000);
  });
}

(async () => {
  const init = await req(1, "initialize", {
    protocolVersion: "2024-11-05",
    capabilities: {},
    clientInfo: { name: "smoke", version: "1" },
  });
  console.log("initialize:", init.result ? "ok (" + init.result.serverInfo?.name + ")" : "FAIL");

  send({ jsonrpc: "2.0", method: "notifications/initialized" });

  const tools = await req(2, "tools/list", {});
  const names = (tools.result?.tools || []).map((t) => t.name).sort();
  console.log("tools:", names.join(", ") || "(none)");

  await new Promise((r) => setTimeout(r, 900)); // allow register-on-start
  const sessions = await (await fetch(`http://127.0.0.1:${PORT}/api/cln/v1/sessions`)).json();
  const found = (sessions.sessions || []).find((s) => s.projectDir === PROJECT);
  console.log("registered session:", found ? `${found.sessionId} label=${found.label} agent=${found.agent}` : "NONE");

  const call = await req(3, "tools/call", {
    name: "notify",
    arguments: { type: "complete", summary: "from mcp smoke" },
  });
  console.log("notify call:", JSON.stringify(call.result?.content?.[0]?.text || call.error));

  const ok =
    !!init.result &&
    names.includes("notify") &&
    names.includes("ask") &&
    !!found &&
    !stdoutPolluted;

  server.kill();
  console.log(ok ? "MCP_SMOKE_PASS" : "MCP_SMOKE_FAIL");
  process.exit(ok ? 0 : 1);
})().catch((e) => {
  console.error("ERROR", e);
  server.kill();
  process.exit(1);
});
