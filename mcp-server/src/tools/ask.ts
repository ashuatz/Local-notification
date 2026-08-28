import { z } from "zod";
import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import type { Identity } from "../identity.js";
import * as hub from "../hubClient.js";
import { setSessionState } from "../lifecycle.js";

// Each long-poll chunk; we loop until the overall timeout so a single HTTP
// request never hangs too long (survives idle-connection timeouts).
const CHUNK_SEC = 25;

export function registerAskTool(server: McpServer, id: Identity): void {
  server.tool(
    "ask",
    "Report a result to the user's devices AND block waiting for ONE reply, then return that reply text. " +
      "Use this when you finish a unit of work and want the user's next instruction or a go/no-go decision. " +
      "The user can reply from their phone or PC. If no reply arrives before the timeout, returns a note that " +
      "no reply was received and you should proceed sensibly. Use only at meaningful task boundaries.",
    {
      summary: z
        .string()
        .min(1)
        .max(1000)
        .describe("What you did / what you are asking. One or two sentences."),
      title: z.string().max(120).optional().describe("Optional short title"),
      timeoutSec: z
        .number()
        .int()
        .min(10)
        .max(3600)
        .default(300)
        .describe("How long to wait for a reply before giving up (seconds)"),
    },
    async ({ summary, title, timeoutSec }) => {
      const res = await hub.notify({
        sessionId: id.sessionId,
        projectDir: id.projectDir,
        agent: id.agent,
        type: "needs_input",
        title,
        summary,
        replyable: true,
        meta: { timeoutSec },
      });

      if (!res?.ok || !res?.requestId) {
        return {
          content: [
            {
              type: "text",
              text: "Could not reach the notification hub; no reply channel available. Proceeding without a reply.",
            },
          ],
        };
      }

      const requestId = res.requestId;
      const deadline = Date.now() + timeoutSec * 1000;

      // The Hub put the session in `waiting`; keep the heartbeat saying so
      // until this call returns (reply, timeout, or error), otherwise the next
      // 15s ping would report "active" and drop the waiting badge.
      setSessionState("waiting");

      try {
        while (Date.now() < deadline) {
          const remaining = Math.ceil((deadline - Date.now()) / 1000);
          const wait = Math.max(1, Math.min(CHUNK_SEC, remaining));
          const r = await hub.replyWait(requestId, wait);
          if (r.status === "reply" && typeof r.text === "string") {
            return { content: [{ type: "text", text: `User replied:\n${r.text}` }] };
          }
          if (r.status === "timeout") break;
          if (r.status === "consumed") {
            return {
              content: [{ type: "text", text: "The reply was already handled on another device." }],
            };
          }
          if (r.status === "unknown" || r.status === "hub_down") {
            return {
              content: [
                {
                  type: "text",
                  text: "Reply channel closed unexpectedly; proceeding without a reply.",
                },
              ],
            };
          }
          // "pending" or "error" -> loop again until deadline
        }

        return {
          content: [{ type: "text", text: "No reply received within the timeout; proceeding." }],
        };
      } finally {
        // The agent resumes work the moment `ask` returns, however it returned.
        setSessionState("active");
      }
    },
  );
}
