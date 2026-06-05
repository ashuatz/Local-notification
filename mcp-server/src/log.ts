// All diagnostics MUST go to stderr — stdout is the MCP JSON-RPC channel.
export function log(...args: unknown[]): void {
  const line = args
    .map((a) => (typeof a === "string" ? a : JSON.stringify(a)))
    .join(" ");
  process.stderr.write(`[cln-mcp] ${line}\n`);
}
