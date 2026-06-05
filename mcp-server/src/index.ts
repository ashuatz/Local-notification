#!/usr/bin/env node
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { resolveIdentity } from "./identity.js";
import { registerNotifyTool } from "./tools/notify.js";
import { registerAskTool } from "./tools/ask.js";
import { startLifecycle } from "./lifecycle.js";
import { log } from "./log.js";

async function main(): Promise<void> {
  const id = resolveIdentity();
  log(`session ${id.sessionId} label=${id.label} agent=${id.agent} dir=${id.projectDir}`);

  const server = new McpServer({ name: "localnotify", version: "1.0.0" });
  registerNotifyTool(server, id);
  registerAskTool(server, id);

  // Register with the local Hub + heartbeat (non-fatal if hub is down).
  startLifecycle(id);

  const transport = new StdioServerTransport();
  await server.connect(transport);
  log("ready on stdio");
}

main().catch((e) => {
  log(`fatal: ${String(e)}`);
  process.exit(1);
});
