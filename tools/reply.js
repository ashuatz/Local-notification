#!/usr/bin/env node
"use strict";
// Send a reply to an outstanding `ask` request (simulates a phone/PC client).
//   node tools/reply.js <requestId> <reply text...>
//   CLN_HUB_HOST (default 127.0.0.1)  CLN_HUB_PORT (default 53319)  CLN_TOKEN (optional)

const HOST = process.env.CLN_HUB_HOST || "127.0.0.1";
const PORT = process.env.CLN_HUB_PORT || "53319";
const TOKEN = process.env.CLN_TOKEN || "";

const requestId = process.argv[2];
const text = process.argv.slice(3).join(" ");
if (!requestId) {
  console.error("usage: node tools/reply.js <requestId> <reply text...>");
  process.exit(1);
}

(async () => {
  const headers = { "Content-Type": "application/json" };
  if (TOKEN) headers["Authorization"] = `Bearer ${TOKEN}`;
  const res = await fetch(`http://${HOST}:${PORT}/api/cln/v1/reply`, {
    method: "POST",
    headers,
    body: JSON.stringify({ protocol: "cln/1", requestId, text }),
  });
  console.log(res.status, await res.text());
})();
