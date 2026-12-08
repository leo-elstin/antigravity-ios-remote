import { execFile, spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

const AGY_BIN = process.env.AGY_BIN || "agy";
const MODELS_CACHE_TTL_MS = 5 * 60 * 1000;

let cachedModels = null;
let cachedModelsAt = 0;

/**
 * Active child processes keyed by bridge conversation ID so clients can cancel in-flight turns.
 */
const activeProcesses = new Map();

export async function checkAgyHealth() {
  try {
    const { stdout } = await execFileAsync(AGY_BIN, ["help"], {
      timeout: 10000,
      windowsHide: true,
    });
    return {
      available: true,
      binary: AGY_BIN,
      summary: stdout.split(/\r?\n/).find((l) => l.trim()) || "Antigravity CLI ready",
    };
  } catch (err) {
    return {
      available: false,
      binary: AGY_BIN,
      error: err?.message || "agy binary not found in PATH",
    };
  }
}

export async function listModels({ forceRefresh = false } = {}) {
  const now = Date.now();
  if (!forceRefresh && cachedModels && now - cachedModelsAt < MODELS_CACHE_TTL_MS) {
    return cachedModels;
  }

  const { stdout } = await execFileAsync(AGY_BIN, ["models"], {
    timeout: 20000,
    windowsHide: true,
  });

  const models = [];
  for (const rawLine of stdout.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("Fetching")) continue;
    const parts = line.split(/\t+/);
    if (parts.length >= 2) {
      models.push({
        id: parts[0].trim(),
        name: parts.slice(1).join(" ").trim(),
      });
    } else if (/^[a-z0-9._-]+$/i.test(line)) {
      models.push({ id: line, name: line });
    }
  }

  cachedModels = models;
  cachedModelsAt = now;
  return models;
}

export function cancelRun(conversationId) {
  const proc = activeProcesses.get(conversationId);
  if (!proc) return false;
  try {
    proc.kill("SIGTERM");
    setTimeout(() => {
      if (!proc.killed) {
        try {
          proc.kill("SIGKILL");
        } catch {
          // Process already exited
        }
      }
    }, 2000);
    return true;
  } catch {
    return false;
  }
}

export function isRunning(conversationId) {
  return activeProcesses.has(conversationId);
}

/**
 * Runs a single turn against the unmodified official `agy` CLI in `--output-format stream-json` mode.
 * Emits normalized bridge events via `onEvent(type, payload)`.
 */
export function runAgyTurn({
  conversationId,
  agyConversationId,
  prompt,
  model,
  mode,
  workspacePath,
  onEvent,
}) {
  return new Promise((resolve, reject) => {
    if (activeProcesses.has(conversationId)) {
      reject(new Error("A turn is already running for this conversation."));
      return;
    }

    const args = ["--output-format", "stream-json"];

    if (agyConversationId) {
      args.push(`--conversation=${agyConversationId}`);
    }
    if (model) {
      args.push(`--model=${model}`);
    }
    if (mode && ["plan", "accept-edits", "auto"].includes(mode)) {
      args.push(`--mode=${mode}`);
    }

    // Attach prompt directly to `-p=` so flags are never misparsed as the prompt
    args.push(`-p=${prompt}`);

    const cwd =
      workspacePath && existsSync(workspacePath) ? workspacePath : process.cwd();

    const child = spawn(AGY_BIN, args, {
      cwd,
      stdio: ["ignore", "pipe", "pipe"],
      windowsHide: true,
    });

    activeProcesses.set(conversationId, child);

    let stdoutBuffer = "";
    let stderrText = "";
    let resolvedAgyConversationId = agyConversationId || null;
    let assistantText = "";
    let thoughtsText = "";
    let finalUsage = null;
    let finalStatus = "SUCCESS";
    const stepMap = new Map();

    const handleLine = (line) => {
      const trimmed = line.trim();
      if (!trimmed) return;

      let parsed;
      try {
        parsed = JSON.parse(trimmed);
      } catch {
        // Ignore non-JSON log lines if any
        return;
      }

      if (parsed.event === "init") {
        if (parsed.conversation_id) {
          resolvedAgyConversationId = parsed.conversation_id;
        }
        onEvent("session", {
          agyConversationId: resolvedAgyConversationId,
          model: parsed.init?.model || model || "",
          cwd: parsed.init?.cwd || cwd,
          permissionMode: parsed.init?.permission_mode || "",
        });
        return;
      }

      if (parsed.event === "step_update" && parsed.step_update) {
        const u = parsed.step_update;
        if (u.conversation_id && !resolvedAgyConversationId) {
          resolvedAgyConversationId = u.conversation_id;
        }

        const stepType = u.step_type || "step";
        const stepIndex = u.step_index ?? 0;

        if (u.thinking_delta || u.thought_delta) {
          const chunk = u.thinking_delta || u.thought_delta;
          thoughtsText += chunk;
          onEvent("thought", { delta: chunk, stepIndex });
        }

        if (stepType === "agent_response") {
          if (typeof u.text_delta === "string" && u.text_delta.length > 0) {
            assistantText += u.text_delta;
            onEvent("delta", { delta: u.text_delta, stepIndex });
          }
          if (u.usage) {
            finalUsage = normalizeUsage(u.usage);
          }
          return;
        }

        if (stepType !== "user_input") {
          const existing = stepMap.get(stepIndex) || {
            index: stepIndex,
            type: stepType,
            state: u.state || "ACTIVE",
            detail: "",
          };
          existing.state = u.state || existing.state;
          existing.type = stepType;

          const detailParts = [];
          if (u.tool_name) detailParts.push(u.tool_name);
          if (u.command) detailParts.push(u.command);
          if (u.path) detailParts.push(u.path);
          if (u.summary) detailParts.push(u.summary);
          if (u.text_delta && stepType !== "agent_response") {
            detailParts.push(u.text_delta);
          }
          if (detailParts.length > 0) {
            existing.detail = detailParts.join(" — ").slice(0, 240);
          }

          stepMap.set(stepIndex, existing);
          onEvent("step", existing);
        }
        return;
      }

      if (parsed.event === "result" && parsed.result) {
        const r = parsed.result;
        if (r.conversation_id) {
          resolvedAgyConversationId = r.conversation_id;
        }
        finalStatus = r.status || "SUCCESS";
        if (!assistantText && typeof r.response === "string") {
          assistantText = r.response;
          onEvent("delta", { delta: r.response, stepIndex: -1 });
        }
        if (r.usage) {
          finalUsage = normalizeUsage(r.usage);
        }
      }
    };

    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk) => {
      stdoutBuffer += chunk;
      let idx;
      while ((idx = stdoutBuffer.indexOf("\n")) !== -1) {
        const line = stdoutBuffer.slice(0, idx);
        stdoutBuffer = stdoutBuffer.slice(idx + 1);
        handleLine(line);
      }
    });

    child.stderr.setEncoding("utf8");
    child.stderr.on("data", (chunk) => {
      stderrText += chunk;
    });

    child.on("error", (err) => {
      activeProcesses.delete(conversationId);
      reject(err);
    });

    child.on("close", (code, signal) => {
      activeProcesses.delete(conversationId);
      if (stdoutBuffer.trim()) {
        handleLine(stdoutBuffer);
      }

      if (signal) {
        resolve({
          agyConversationId: resolvedAgyConversationId,
          text: assistantText.trimEnd(),
          thoughts: thoughtsText.trim(),
          steps: [...stepMap.values()],
          usage: finalUsage,
          status: "CANCELLED",
        });
        return;
      }

      if (code !== 0 && !assistantText) {
        reject(new Error(stderrText.trim() || `agy exited with code ${code}`));
        return;
      }

      resolve({
        agyConversationId: resolvedAgyConversationId,
        text: assistantText.trimEnd(),
        thoughts: thoughtsText.trim(),
        steps: [...stepMap.values()],
        usage: finalUsage,
        status: finalStatus,
      });
    });
  });
}

function normalizeUsage(u) {
  return {
    inputTokens: u.input_tokens ?? 0,
    outputTokens: u.output_tokens ?? 0,
    thinkingTokens: u.thinking_tokens ?? 0,
    totalTokens: u.total_tokens ?? 0,
  };
}
