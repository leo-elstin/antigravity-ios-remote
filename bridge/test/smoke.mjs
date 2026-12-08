import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const tempDir = mkdtempSync(join(tmpdir(), "agy-bridge-test-"));
process.env.BRIDGE_DATA_DIR = tempDir;
process.env.BRIDGE_TOKEN = "test-bridge-token-1234567890";

const { createBridgeServer } = await import("../src/server.mjs");

const server = createBridgeServer();
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const { port } = server.address();
const baseUrl = `http://127.0.0.1:${port}`;
const headers = {
  Authorization: `Bearer ${process.env.BRIDGE_TOKEN}`,
  "Content-Type": "application/json",
};

try {
  // 1. Auth rejection check
  const unauthRes = await fetch(`${baseUrl}/api/health`);
  assert.equal(unauthRes.status, 401, "Expected 401 without token");

  // 2. Health check
  const healthRes = await fetch(`${baseUrl}/api/health`, { headers });
  assert.equal(healthRes.status, 200);
  const health = await healthRes.json();
  assert.equal(health.status, "ok");
  assert.equal(health.agy.available, true, "Expected agy CLI to be available");
  console.log("✓ /api/health:", health.host, "agy available:", health.agy.available);

  // 3. Models check
  const modelsRes = await fetch(`${baseUrl}/api/models`, { headers });
  assert.equal(modelsRes.status, 200);
  const { models } = await modelsRes.json();
  assert.ok(Array.isArray(models) && models.length > 0, "Expected non-empty model list");
  console.log(`✓ /api/models: ${models.length} models loaded`);

  // 4. Discovered host conversations (CLI + Desktop)
  const listRes = await fetch(`${baseUrl}/api/conversations`, { headers });
  assert.equal(listRes.status, 200);
  const { conversations: discovered } = await listRes.json();
  assert.ok(Array.isArray(discovered), "Expected conversations array");
  const cliCount = discovered.filter((c) => c.source === "cli").length;
  const desktopCount = discovered.filter((c) => c.source === "desktop").length;
  console.log(`✓ GET /api/conversations: ${discovered.length} synced (${desktopCount} desktop, ${cliCount} cli)`);

  if (discovered.length > 0) {
    const sample = discovered[0];
    const detailRes = await fetch(`${baseUrl}/api/conversations/${sample.id}`, { headers });
    assert.equal(detailRes.status, 200);
    const { conversation: detail } = await detailRes.json();
    assert.equal(detail.id, sample.id);
    assert.ok(Array.isArray(detail.messages), "Expected messages array on discovered conversation");
    console.log(
      `✓ GET /api/conversations/:id (${sample.source}): loaded ${detail.messages.length} messages ("${detail.title}")`
    );
  }

  // 5. Create conversation
  const createRes = await fetch(`${baseUrl}/api/conversations`, {
    method: "POST",
    headers,
    body: JSON.stringify({
      title: "Smoke Test",
      model: "gemini-4-carbon-low",
      mode: "",
    }),
  });
  assert.equal(createRes.status, 201);
  const { conversation } = await createRes.json();
  assert.ok(conversation.id);
  console.log("✓ POST /api/conversations:", conversation.id);

  // 6. Stream a real turn via SSE
  const msgRes = await fetch(`${baseUrl}/api/conversations/${conversation.id}/messages`, {
    method: "POST",
    headers,
    body: JSON.stringify({ prompt: "Reply with exactly: BRIDGE_OK" }),
  });
  assert.equal(msgRes.status, 200);
  assert.ok(msgRes.headers.get("content-type")?.includes("text/event-stream"));

  const sseText = await msgRes.text();
  assert.ok(sseText.includes("event: user_message"), "Expected user_message event");
  assert.ok(sseText.includes("event: session"), "Expected session event");
  assert.ok(sseText.includes("event: delta"), "Expected delta event");
  assert.ok(sseText.includes("event: done"), "Expected done event");
  console.log("✓ POST /api/conversations/:id/messages SSE stream verified");

  // 7. Verify persisted messages & deduplication
  const getRes = await fetch(`${baseUrl}/api/conversations/${conversation.id}`, { headers });
  assert.equal(getRes.status, 200);
  const fetched = await getRes.json();
  assert.equal(fetched.conversation.messages.length, 2);
  assert.ok(fetched.conversation.agyConversationId, "Expected agyConversationId saved");
  console.log(
    "✓ Persistence verified, assistant replied:",
    JSON.stringify(fetched.conversation.messages[1].text)
  );

  const listAfterRes = await fetch(`${baseUrl}/api/conversations`, { headers });
  const { conversations: afterList } = await listAfterRes.json();
  const matchingByAgyId = afterList.filter(
    (c) =>
      c.id === conversation.id ||
      c.id === fetched.conversation.agyConversationId ||
      c.agyConversationId === fetched.conversation.agyConversationId
  );
  assert.equal(matchingByAgyId.length, 1, "Expected zero duplicates between bridge and CLI discovery");
  console.log("✓ Deduplication verified");

  // 8. Delete conversation
  const delRes = await fetch(`${baseUrl}/api/conversations/${conversation.id}`, {
    method: "DELETE",
    headers,
  });
  assert.equal(delRes.status, 200);
  console.log("✓ DELETE /api/conversations/:id verified");
  console.log("\nAll bridge smoke tests passed!");
} finally {
  server.close();
  rmSync(tempDir, { recursive: true, force: true });
}
