#!/usr/bin/env node
"use strict";
// Connect to a cln Hub WebSocket and pretty-print every event.
// Uses Node's global WebSocket (Node 21+). Reconnects on close.
//   CLN_HUB_HOST (default 127.0.0.1)  CLN_HUB_PORT (default 53319)  CLN_TOKEN (optional)

const HOST = process.env.CLN_HUB_HOST || "127.0.0.1";
const PORT = process.env.CLN_HUB_PORT || "53319";
const TOKEN = process.env.CLN_TOKEN || "";
const url =
  `ws://${HOST}:${PORT}/api/cln/v1/ws` + (TOKEN ? `?token=${encodeURIComponent(TOKEN)}` : "");

function ts() {
  return new Date().toISOString().slice(11, 19);
}

function connect() {
  console.log(`[ws-tail ${ts()}] connecting ${url}`);
  const ws = new WebSocket(url);
  let ping;

  ws.addEventListener("open", () => {
    console.log(`[ws-tail ${ts()}] open`);
    ping = setInterval(() => {
      try {
        ws.send(JSON.stringify({ type: "ping" }));
      } catch {
        /* ignore */
      }
    }, 20000);
  });

  ws.addEventListener("message", (ev) => {
    try {
      const obj = JSON.parse(ev.data);
      if (obj.type === "pong") return;
      console.log(`[ws-tail ${ts()}] ${obj.type}\n` + JSON.stringify(obj, null, 2));
    } catch {
      console.log(`[ws-tail ${ts()}] ${String(ev.data)}`);
    }
  });

  ws.addEventListener("error", (e) => {
    console.log(`[ws-tail ${ts()}] error ${e.message || e}`);
  });

  ws.addEventListener("close", () => {
    if (ping) clearInterval(ping);
    console.log(`[ws-tail ${ts()}] closed; reconnecting in 2s`);
    setTimeout(connect, 2000);
  });
}

connect();
