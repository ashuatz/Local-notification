import { z } from "zod";
import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import type { Identity } from "../identity.js";
import * as hub from "../hubClient.js";

export function registerNotifyTool(server: McpServer, id: Identity): void {
  server.tool(
    "notify",
    "Send a one-way completion/status notification to the user's LocalNotification devices (PC tray + phone). " +
      "Call this when you finish a task and do NOT need a reply. Provide a concise, human-readable summary. " +
      "Only use at meaningful task boundaries, not for trivial intermediate steps.",
    {
      type: z
        .enum(["complete", "needs_input", "error", "custom"])
        .default("complete")
        .describe(
          "complete = task done; error = failed/aborted; needs_input = waiting on the user; custom = anything else",
        ),
      title: z.string().max(120).optional().describe("Optional short title"),
      summary: z
        .string()
        .min(1)
        .max(1000)
        .describe("One or two sentence human-readable summary of what happened"),
    },
    async ({ type, title, summary }) => {
      const res = await hub.notify({
        sessionId: id.sessionId,
        projectDir: id.projectDir,
        agent: id.agent,
        type,
        title,
        summary,
        replyable: false,
      });
      const ok = res?.ok === true;
      return {
        content: [
          {
            type: "text",
            text: ok
              ? "Notification delivered to the user's devices."
              : "Notification could not be delivered (hub offline); continuing anyway.",
          },
        ],
      };
    },
  );
}
