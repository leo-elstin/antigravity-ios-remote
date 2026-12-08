import { timingSafeEqual } from "node:crypto";
import { createServer } from "node:http";
import { hostname, networkInterfaces } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { cancelRun, checkAgyHealth, isRunning, listModels, runAgyTurn } from "./agy-runner.mjs";
import {
  buildDesktopContinuationPrompt,
  discoverCliConversations,
  discoverDesktopConversations,
  loadDiscoveredConversation,
  lookupWorkspacePath,
} from "./discovery.mjs";
import { BridgeStore } from "./store.mjs";

const __dirname = dirname(fileURLToPath(import.meta.url));
const DATA_DIR = process.env.BRIDGE_DATA_DIR || join(__dirname, "..", "data");
const HOST = process.env.BRIDGE_HOST || "127.0.0.1";
const PORT = Number(process.env.BRIDGE_PORT || 8787);

const store = new BridgeStore(DATA_DIR);

function isAuthorized(req) {
  const expected = store.getToken();
  const header = req.headers.authorization || "";
  if (!header.startsWith("Bearer ")) return false;
  const provided = header.slice("Bearer ".length).trim();
  const a = Buffer.from(provided);
  const b = Buffer.from(expected);
  if (a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

function sendJson(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
  });
  res.end(body);
}

function readJsonBody(req, maxBytes = 1024 * 1024) {
  return new Promise((resolve, reject) => {
    let raw = "";
    let size = 0;
    req.setEncoding("utf8");
    req.on("data", (chunk) => {
      size += Buffer.byteLength(chunk);
      if (size > maxBytes) {
        reject(new Error("Request body too large"));
        req.destroy();
        return;
      }
      raw += chunk;
    });
    req.on("end", () => {
      if (!raw.trim()) {
        resolve({});
        return;
      }
      try {
        resolve(JSON.parse(raw));
      } catch {
        reject(new Error("Invalid JSON body"));
      }
    });
    req.on("error", reject);
  });
}

function writeSse(res, event, data) {
  if (res.writableEnded) return;
  res.write(`event: ${event}\n`);
  res.write(`data: ${JSON.stringify(data)}\n\n`);
}

async function listAllConversations() {
  const bridgeItems = store.listConversations().map((c) => ({
    ...c,
    isRunning: isRunning(c.id),
  }));

  const seenIds = new Set();
  for (const item of bridgeItems) {
    seenIds.add(item.id);
    if (item.agyConversationId) seenIds.add(item.agyConversationId);
  }

  const [cliItems, desktopItems] = await Promise.all([
    discoverCliConversations(),
    Promise.resolve(discoverDesktopConversations()),
  ]);

  const merged = [...bridgeItems];

  for (const item of [...cliItems, ...desktopItems]) {
    if (seenIds.has(item.id) || store.isHidden(item.id)) continue;
    seenIds.add(item.id);
    merged.push({
      ...item,
      isRunning: item.isRunning || isRunning(item.id),
    });
  }

  // Conversations adopted from Desktop/CLI before workspace lookup existed have no project stored.
  for (const item of merged) {
    if (!item.workspacePath) {
      item.workspacePath = lookupWorkspacePath(item.agyConversationId || item.id);
    }
  }

  merged.sort((a, b) => new Date(b.updatedAt).getTime() - new Date(a.updatedAt).getTime());
  return merged;
}

export function createBridgeServer() {
  return createServer(async (req, res) => {
    try {
      const url = new URL(req.url || "/", `http://${req.headers.host || "localhost"}`);
      const pathname = url.pathname.replace(/\/+$/, "") || "/";
      const method = (req.method || "GET").toUpperCase();

      // All endpoints require Bearer authentication
      if (!isAuthorized(req)) {
        sendJson(res, 401, { error: "Unauthorized. Provide Authorization: Bearer <token>." });
        return;
      }

      // GET /api/health
      if (method === "GET" && pathname === "/api/health") {
        const agy = await checkAgyHealth();
        sendJson(res, 200, {
          status: "ok",
          host: hostname(),
          platform: process.platform,
          bridgeVersion: "1.1.0",
          agy,
        });
        return;
      }

      // GET /api/models
      if (method === "GET" && pathname === "/api/models") {
        const forceRefresh = url.searchParams.get("refresh") === "1";
        const models = await listModels({ forceRefresh });
        sendJson(res, 200, { models });
        return;
      }

      // GET /api/conversations (unified: bridge + local CLI + local Desktop)
      if (method === "GET" && pathname === "/api/conversations") {
        const conversations = await listAllConversations();
        sendJson(res, 200, { conversations });
        return;
      }

      // POST /api/conversations
      if (method === "POST" && pathname === "/api/conversations") {
        const body = await readJsonBody(req);
        const conv = store.createConversation({
          title: body.title,
          model: body.model,
          mode: body.mode,
          workspacePath: body.workspacePath,
          agyConversationId: body.agyConversationId,
          source: "bridge",
        });
        sendJson(res, 201, { conversation: { ...conv, isRunning: false } });
        return;
      }

      // Match /api/conversations/:id
      const convMatch = pathname.match(/^\/api\/conversations\/([^/]+)$/);
      if (convMatch) {
        const id = decodeURIComponent(convMatch[1]);

        if (method === "GET") {
          const conv = store.getConversation(id) || loadDiscoveredConversation(id);
          if (!conv) {
            sendJson(res, 404, { error: "Conversation not found" });
            return;
          }
          sendJson(res, 200, { conversation: { ...conv, isRunning: isRunning(conv.id) } });
          return;
        }

        if (method === "PATCH") {
          const body = await readJsonBody(req);
          let conv = store.getConversation(id);
          if (!conv) {
            const discovered = loadDiscoveredConversation(id);
            if (discovered) {
              conv = store.adoptConversation(discovered);
            }
          }
          if (!conv) {
            sendJson(res, 404, { error: "Conversation not found" });
            return;
          }
          const updated = store.updateConversation(conv.id, body);
          sendJson(res, 200, { conversation: { ...updated, isRunning: isRunning(updated.id) } });
          return;
        }

        if (method === "DELETE") {
          cancelRun(id);
          const deleted = store.deleteConversation(id);
          if (!deleted) {
            const discovered = loadDiscoveredConversation(id);
            if (discovered) {
              store.hideId(discovered.id);
              sendJson(res, 200, { deleted: true, hidden: true });
              return;
            }
            sendJson(res, 404, { error: "Conversation not found" });
            return;
          }
          sendJson(res, 200, { deleted: true });
          return;
        }
      }

      // POST /api/conversations/:id/cancel
      const cancelMatch = pathname.match(/^\/api\/conversations\/([^/]+)\/cancel$/);
      if (cancelMatch && method === "POST") {
        const id = decodeURIComponent(cancelMatch[1]);
        const cancelled = cancelRun(id);
        sendJson(res, 200, { cancelled });
        return;
      }

      // POST /api/conversations/:id/messages (SSE stream)
      const msgMatch = pathname.match(/^\/api\/conversations\/([^/]+)\/messages$/);
      if (msgMatch && method === "POST") {
        const id = decodeURIComponent(msgMatch[1]);
        let conv = store.getConversation(id);
        if (!conv) {
          const discovered = loadDiscoveredConversation(id);
          if (discovered) {
            conv = store.adoptConversation(discovered);
          }
        }
        if (!conv) {
          sendJson(res, 404, { error: "Conversation not found" });
          return;
        }

        const body = await readJsonBody(req);
        const prompt = typeof body.prompt === "string" ? body.prompt.trim() : "";
        if (!prompt) {
          sendJson(res, 400, { error: "prompt is required" });
          return;
        }

        // Persist optional overrides (model / mode)
        if (typeof body.model === "string" && body.model.trim()) {
          store.updateConversation(conv.id, { model: body.model.trim() });
        }
        if (typeof body.mode === "string") {
          store.updateConversation(conv.id, { mode: body.mode.trim() });
        }

        // If continuing a Desktop conversation for the first time via CLI, include recent context
        const priorMessages = [...conv.messages];
        const effectivePrompt =
          conv.source === "desktop" && !conv.agyConversationId
            ? buildDesktopContinuationPrompt(priorMessages, prompt)
            : prompt;

        const userMessage = store.appendMessage(conv.id, {
          role: "user",
          text: prompt,
          status: "done",
        });

        res.writeHead(200, {
          "Content-Type": "text/event-stream; charset=utf-8",
          "Cache-Control": "no-cache, no-transform",
          Connection: "keep-alive",
          "X-Accel-Buffering": "no",
        });

        const keepalive = setInterval(() => {
          if (!res.writableEnded) {
            res.write(": keepalive\n\n");
          }
        }, 15000);

        req.on("close", () => {
          clearInterval(keepalive);
        });

        writeSse(res, "user_message", userMessage);

        try {
          const result = await runAgyTurn({
            conversationId: conv.id,
            agyConversationId: conv.agyConversationId,
            prompt: effectivePrompt,
            model: conv.model,
            mode: conv.mode,
            workspacePath: conv.workspacePath,
            onEvent: (eventType, payload) => {
              if (eventType === "session" && payload.agyConversationId) {
                store.updateConversation(conv.id, {
                  agyConversationId: payload.agyConversationId,
                });
              }
              writeSse(res, eventType, payload);
            },
          });

          if (result.agyConversationId) {
            store.updateConversation(conv.id, {
              agyConversationId: result.agyConversationId,
            });
          }

          const assistantMessage = store.appendMessage(conv.id, {
            role: "assistant",
            text: result.text,
            thoughts: result.thoughts,
            steps: result.steps,
            usage: result.usage,
            status: result.status === "CANCELLED" ? "cancelled" : "done",
          });

          writeSse(res, "done", {
            message: assistantMessage,
            conversation: store.summarize(store.getConversation(conv.id)),
          });
        } catch (err) {
          writeSse(res, "error", {
            error: err?.message || "Failed to execute Antigravity turn",
          });
        } finally {
          clearInterval(keepalive);
          if (!res.writableEnded) {
            res.end();
          }
        }
        return;
      }

      sendJson(res, 404, { error: "Not found" });
    } catch (err) {
      if (!res.headersSent) {
        sendJson(res, 500, { error: err?.message || "Internal server error" });
      } else if (!res.writableEnded) {
        res.end();
      }
    }
  });
}

function getLanIps() {
  const ips = [];
  for (const entries of Object.values(networkInterfaces())) {
    for (const entry of entries || []) {
      if (!entry.internal && entry.family === "IPv4") {
        ips.push(entry.address);
      }
    }
  }
  return ips;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const server = createBridgeServer();
  server.listen(PORT, HOST, () => {
    const token = store.getToken();
    const displayHost = HOST === "0.0.0.0" ? getLanIps()[0] || "127.0.0.1" : HOST;
    const baseUrl = `http://${displayHost}:${PORT}`;
    const pairingUri = `antigravity-remote://connect?url=${encodeURIComponent(baseUrl)}&token=${encodeURIComponent(token)}`;

    console.log("");
    console.log("Antigravity iOS Bridge running");
    console.log(`  Listen:      http://${HOST}:${PORT}`);
    console.log(`  Auth Token:  ${token}`);
    console.log(`  Pairing URI: ${pairingUri}`);
    console.log(`  Data Dir:    ${DATA_DIR}`);
    console.log("");
    if (HOST === "127.0.0.1") {
      console.log("Tip: For remote iPhone access, expose via Tailscale Serve / Cloudflare Tunnel,");
      console.log("     or set BRIDGE_HOST=0.0.0.0 on a trusted LAN / Tailscale interface.");
      console.log("");
    }
  });
}
