---
name: session-notify
description: Notify the user on their phone/PC when a task finishes, and optionally wait for one reply. Use when you complete a substantive task, hit an error worth surfacing, or need the user's go/no-go decision or next instruction while they are away from the terminal.
---

# Session notify

You have two MCP tools from the `localnotify` server that reach the user's LocalNotification devices (PC tray + phone) over the local network:

- **`notify`** — fire-and-forget. Call when you finish a task and do **not** need a reply.
  - `type: "complete"` for success, `"error"` if it failed/aborted, `"custom"` otherwise.
  - `summary`: one or two sentences describing what happened.

- **`ask`** — report a result **and block for one reply**. Call when you finish a unit of work and want the user's next instruction or a go/no-go decision. It delivers your message and returns the user's reply text (or a note that no reply arrived before the timeout). Continue based on what you get back.
  - `summary`: what you did / what you're asking.
  - `timeoutSec`: how long to wait (default 300).

## Guidance
- Use these only at **meaningful task boundaries**, never on trivial intermediate steps.
- Keep summaries short and human-readable.
- Write `summary` in the language the user is conversing in (Korean user → Korean), 1–2 sentences: it lands as a phone notification, not as terminal output. No markdown, no code blocks.
- Prefer `ask` when the next step genuinely depends on the user; prefer `notify` when you're just reporting done.
- If the hub is offline, the tools return a note saying so — proceed sensibly without blocking.
