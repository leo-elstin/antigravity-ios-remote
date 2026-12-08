import { execFile, execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

const AGY_BIN = process.env.AGY_BIN || "agy";
const GEMINI_DIR = process.env.ANTIGRAVITY_GEMINI_DIR || join(homedir(), ".gemini");
const CLI_BRAIN_DIR = join(GEMINI_DIR, "antigravity-cli", "brain");
const DESKTOP_BRAIN_DIR = join(GEMINI_DIR, "antigravity", "brain");
// Antigravity's own conversation index; `workspace_uris` records each conversation's project folder.
const SUMMARY_DBS = [
  join(GEMINI_DIR, "antigravity", "conversation_summaries.db"),
  join(GEMINI_DIR, "antigravity-cli", "conversation_summaries.db"),
];
const MAX_DESKTOP_CONVERSATIONS = 40;
const MAX_CLI_CONVERSATIONS = 50;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Extracts the human prompt from an Antigravity USER_INPUT transcript entry.
 */
function extractUserText(rawContent) {
  if (typeof rawContent !== "string") return "";
  const match = rawContent.match(/<USER_REQUEST>\s*([\s\S]*?)\s*<\/USER_REQUEST>/);
  let text = match ? match[1] : rawContent;

  // Strip internal XML metadata blocks if present outside USER_REQUEST
  text = text
    .replace(/<ADDITIONAL_METADATA>[\s\S]*?<\/ADDITIONAL_METADATA>/g, "")
    .replace(/<USER_SETTINGS_CHANGE>[\s\S]*?<\/USER_SETTINGS_CHANGE>/g, "")
    .replace(/<SYSTEM_MESSAGE>[\s\S]*?<\/SYSTEM_MESSAGE>/g, "")
    .trim();

  return text;
}

/**
 * Parses a transcript.jsonl or transcript_full.jsonl file into normalized bridge ChatMessages.
 */
export function parseTranscriptFile(filePath, { maxMessages = 0 } = {}) {
  if (!existsSync(filePath)) {
    return { messages: [], model: "", firstUserText: "", lastMessagePreview: "", createdAt: null, updatedAt: null };
  }

  let raw;
  try {
    raw = readFileSync(filePath, "utf8");
  } catch {
    return { messages: [], model: "", firstUserText: "", lastMessagePreview: "", createdAt: null, updatedAt: null };
  }

  const lines = raw.split(/\r?\n/);
  const messages = [];
  let lastModel = "";
  let firstUserText = "";
  let createdAt = null;
  let updatedAt = null;
  let pendingSteps = [];

  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed) continue;

    let entry;
    try {
      entry = JSON.parse(trimmed);
    } catch {
      continue;
    }

    const ts = typeof entry.created_at === "string" ? entry.created_at : null;
    if (ts) {
      if (!createdAt) createdAt = ts;
      updatedAt = ts;
    }

    if (typeof entry.model === "string" && entry.model.trim()) {
      lastModel = entry.model.trim();
    }

    if (entry.type === "USER_INPUT" && entry.source === "USER_EXPLICIT") {
      const userText = extractUserText(entry.content);
      if (!userText) continue;
      if (!firstUserText) firstUserText = userText;
      pendingSteps = [];
      messages.push({
        id: `step-${entry.step_index ?? messages.length}`,
        role: "user",
        text: userText,
        thoughts: "",
        steps: [],
        usage: null,
        status: "done",
        createdAt: ts || new Date().toISOString(),
      });
      continue;
    }

    if (entry.type === "PLANNER_RESPONSE" && entry.source === "MODEL") {
      if (Array.isArray(entry.tool_calls)) {
        for (const call of entry.tool_calls) {
          if (!call?.name) continue;
          pendingSteps.push({
            index: pendingSteps.length,
            type: call.name,
            state: "DONE",
            detail: summarizeToolArgs(call.args),
          });
        }
      }

      const content = typeof entry.content === "string" ? entry.content.trim() : "";
      if (content) {
        const inputTokens = Number(entry.input_tokens || 0);
        const outputTokens = Number(entry.output_tokens || 0);
        const thinkingTokens = Number(entry.thinking_tokens || 0);
        const totalTokens = inputTokens + outputTokens + thinkingTokens;

        messages.push({
          id: `step-${entry.step_index ?? messages.length}`,
          role: "assistant",
          text: content,
          thoughts: typeof entry.thoughts === "string" ? entry.thoughts.trim() : "",
          steps: pendingSteps,
          usage: totalTokens > 0 ? { inputTokens, outputTokens, thinkingTokens, totalTokens } : null,
          status: "done",
          createdAt: ts || new Date().toISOString(),
        });
        pendingSteps = [];
      }
    }
  }

  const sliced = maxMessages > 0 && messages.length > maxMessages ? messages.slice(-maxMessages) : messages;
  const lastMsg = messages[messages.length - 1];

  return {
    messages: sliced,
    messageCount: messages.length,
    model: lastModel,
    firstUserText,
    lastMessagePreview: lastMsg ? lastMsg.text.replace(/\s+/g, " ").slice(0, 140) : "",
    createdAt,
    updatedAt,
  };
}

function summarizeToolArgs(args) {
  if (!args || typeof args !== "object") return "";
  const preferredKeys = ["Path", "CommandLine", "query", "toolSummary", "title", "focus"];
  for (const key of preferredKeys) {
    if (typeof args[key] === "string" && args[key].trim()) {
      return args[key].replace(/^"|"$/g, "").slice(0, 140);
    }
  }
  return "";
}

function getTranscriptPath(brainDir, id, { preferFull = false } = {}) {
  const logsDir = join(brainDir, id, ".system_generated", "logs");
  const fullPath = join(logsDir, "transcript_full.jsonl");
  const compactPath = join(logsDir, "transcript.jsonl");
  if (preferFull && existsSync(fullPath)) return fullPath;
  if (existsSync(compactPath)) return compactPath;
  if (existsSync(fullPath)) return fullPath;
  return null;
}

// `node:sqlite` is built into Node 22.5+ (flag-free from 22.13). Older Node falls back to the
// `sqlite3` CLI if present; otherwise workspace paths stay null.
let DatabaseSync = null;
try {
  ({ DatabaseSync } = await import("node:sqlite"));
} catch {
  DatabaseSync = null;
}

const workspaceCache = new Map(); // dbPath -> { mtimeMs, map: Map<conversationId, workspacePath> }

function readWorkspaceRows(dbPath) {
  const sql = "SELECT conversation_id, workspace_uris FROM conversation_summaries";
  if (DatabaseSync) {
    const db = new DatabaseSync(dbPath, { readOnly: true });
    try {
      return db.prepare(sql).all();
    } finally {
      db.close();
    }
  }
  const out = execFileSync("sqlite3", ["-readonly", "-json", dbPath, sql], {
    encoding: "utf8",
    timeout: 5000,
    windowsHide: true,
    stdio: ["ignore", "pipe", "ignore"],
  });
  return out.trim() ? JSON.parse(out) : [];
}

function workspaceFromUris(raw) {
  let uris;
  try {
    uris = JSON.parse(raw || "[]");
  } catch {
    return null;
  }
  const first = Array.isArray(uris) ? uris.find((u) => typeof u === "string" && u) : null;
  if (!first) return null;
  try {
    return first.startsWith("file:") ? fileURLToPath(first) : first;
  } catch {
    return first;
  }
}

function loadWorkspaceMap(dbPath) {
  let mtimeMs;
  try {
    mtimeMs = statSync(dbPath).mtimeMs;
  } catch {
    workspaceCache.delete(dbPath);
    return null;
  }
  const cached = workspaceCache.get(dbPath);
  if (cached && cached.mtimeMs === mtimeMs) return cached.map;

  const map = new Map();
  try {
    for (const row of readWorkspaceRows(dbPath)) {
      const path = workspaceFromUris(row.workspace_uris);
      if (row.conversation_id && path) map.set(String(row.conversation_id), path);
    }
  } catch {
    // Unreadable / locked DB or no sqlite available: keep the last good map if we have one.
    return cached?.map ?? null;
  }
  workspaceCache.set(dbPath, { mtimeMs, map });
  return map;
}

/**
 * Returns the project folder Antigravity recorded for a conversation, or null if unknown.
 */
export function lookupWorkspacePath(id) {
  if (!id) return null;
  for (const dbPath of SUMMARY_DBS) {
    const path = loadWorkspaceMap(dbPath)?.get(id);
    if (path) return path;
  }
  return null;
}

function makeTitle(raw, fallback = "Antigravity Session") {
  if (!raw || typeof raw !== "string") return fallback;
  const cleaned = raw.replace(/\s+/g, " ").trim();
  if (!cleaned || cleaned === "(untitled)") return fallback;
  return cleaned.length > 56 ? `${cleaned.slice(0, 56)}…` : cleaned;
}

/**
 * Discovers saved Antigravity CLI conversations via `agy conversations list`.
 */
export async function discoverCliConversations() {
  try {
    const { stdout } = await execFileAsync(
      AGY_BIN,
      ["conversations", "list", "--sort", "age", "--limit", String(MAX_CLI_CONVERSATIONS)],
      { timeout: 10000, windowsHide: true }
    );

    const results = [];
    for (const rawLine of stdout.split(/\r?\n/)) {
      // Example:
      // 80d8409c-2d9a-4cb1-9bde-3bf5ca42d16c  512.0 KB  2026-12-08 23:23  idle    /plan Hi
      const m = rawLine.match(
        /^([0-9a-f-]{36})\s+\S+\s+\S+\s+(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})\s+(\S+)\s*(.*)$/i
      );
      if (!m) continue;

      const [, id, modifiedStr, status, rawTitle] = m;
      const transcriptPath = getTranscriptPath(CLI_BRAIN_DIR, id, { preferFull: false });
      const parsed = transcriptPath ? parseTranscriptFile(transcriptPath) : null;

      let updatedAt = parsed?.updatedAt;
      if (!updatedAt) {
        const parsedDate = new Date(modifiedStr.replace(" ", "T"));
        updatedAt = Number.isNaN(parsedDate.getTime()) ? new Date().toISOString() : parsedDate.toISOString();
      }

      const title = makeTitle(
        rawTitle && rawTitle !== "(untitled)" ? rawTitle : parsed?.firstUserText,
        "CLI Session"
      );

      results.push({
        id,
        agyConversationId: id,
        source: "cli",
        title,
        model: parsed?.model || "",
        mode: "",
        workspacePath: lookupWorkspacePath(id),
        createdAt: parsed?.createdAt || updatedAt,
        updatedAt,
        messageCount: parsed?.messageCount ?? 0,
        lastMessagePreview: parsed?.lastMessagePreview || "",
        isRunning: status.toLowerCase() === "running",
      });
    }

    return results;
  } catch {
    return [];
  }
}

/**
 * Discovers recent Antigravity Desktop App conversations from ~/.gemini/antigravity/brain.
 */
export function discoverDesktopConversations() {
  if (!existsSync(DESKTOP_BRAIN_DIR)) return [];

  let entries;
  try {
    entries = readdirSync(DESKTOP_BRAIN_DIR, { withFileTypes: true });
  } catch {
    return [];
  }

  const candidates = [];
  for (const entry of entries) {
    if (!entry.isDirectory() || !UUID_RE.test(entry.name)) continue;
    const transcriptPath = getTranscriptPath(DESKTOP_BRAIN_DIR, entry.name, { preferFull: false });
    if (!transcriptPath) continue;
    try {
      const st = statSync(transcriptPath);
      candidates.push({ id: entry.name, transcriptPath, mtimeMs: st.mtimeMs });
    } catch {
      // Skip unreadable directory
    }
  }

  candidates.sort((a, b) => b.mtimeMs - a.mtimeMs);
  const recent = candidates.slice(0, MAX_DESKTOP_CONVERSATIONS);

  const results = [];
  for (const item of recent) {
    const parsed = parseTranscriptFile(item.transcriptPath);
    if (!parsed.messageCount) continue;

    const updatedAt = parsed.updatedAt || new Date(item.mtimeMs).toISOString();
    results.push({
      id: item.id,
      agyConversationId: null,
      source: "desktop",
      title: makeTitle(parsed.firstUserText, "Desktop Session"),
      model: parsed.model || "",
      mode: "",
      workspacePath: lookupWorkspacePath(item.id),
      createdAt: parsed.createdAt || updatedAt,
      updatedAt,
      messageCount: parsed.messageCount,
      lastMessagePreview: parsed.lastMessagePreview,
      isRunning: false,
    });
  }

  return results;
}

/**
 * Loads the full detail & transcript for a discovered CLI or Desktop conversation by ID.
 */
export function loadDiscoveredConversation(id) {
  if (!UUID_RE.test(id)) return null;

  // Check CLI brain first (natively resumable via `agy --conversation=<id>`)
  const cliPath = getTranscriptPath(CLI_BRAIN_DIR, id, { preferFull: true });
  if (cliPath) {
    const parsed = parseTranscriptFile(cliPath);
    const updatedAt = parsed.updatedAt || new Date().toISOString();
    return {
      id,
      agyConversationId: id,
      source: "cli",
      title: makeTitle(parsed.firstUserText, "CLI Session"),
      model: parsed.model || "",
      mode: "",
      workspacePath: lookupWorkspacePath(id),
      createdAt: parsed.createdAt || updatedAt,
      updatedAt,
      messages: parsed.messages,
      isRunning: false,
    };
  }

  // Check Desktop brain
  const desktopPath = getTranscriptPath(DESKTOP_BRAIN_DIR, id, { preferFull: true });
  if (desktopPath) {
    const parsed = parseTranscriptFile(desktopPath);
    const updatedAt = parsed.updatedAt || new Date().toISOString();
    return {
      id,
      agyConversationId: null,
      source: "desktop",
      title: makeTitle(parsed.firstUserText, "Desktop Session"),
      model: parsed.model || "",
      mode: "",
      workspacePath: lookupWorkspacePath(id),
      createdAt: parsed.createdAt || updatedAt,
      updatedAt,
      messages: parsed.messages,
      isRunning: false,
    };
  }

  return null;
}

/**
 * Builds a concise context handoff preamble when continuing a Desktop conversation
 * for the first time via `agy` CLI (since Desktop and CLI store sessions in separate dirs).
 */
export function buildDesktopContinuationPrompt(messages, newUserPrompt) {
  const recentTurns = (messages || []).slice(-8);
  if (recentTurns.length === 0) return newUserPrompt;

  const lines = recentTurns.map((m) => {
    const label = m.role === "user" ? "User" : "Assistant";
    const clipped = m.text.length > 1200 ? `${m.text.slice(0, 1200)}…` : m.text;
    return `${label}: ${clipped}`;
  });

  return [
    "Continuing an earlier Antigravity Desktop conversation. Recent transcript context:",
    "---",
    lines.join("\n\n"),
    "---",
    `New user message:\n${newUserPrompt}`,
  ].join("\n");
}
