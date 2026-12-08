import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

/**
 * Simple file-backed store for bridge configuration (token) and conversation history.
 * Never touches Antigravity credentials; only stores bridge-level metadata and transcripts.
 */
export class BridgeStore {
  constructor(dataDir) {
    this.dataDir = dataDir;
    this.configPath = join(dataDir, "bridge-config.json");
    this.conversationsPath = join(dataDir, "conversations.json");
    mkdirSync(dataDir, { recursive: true });
    this.config = this._loadConfig();
    this.conversations = this._loadConversations();
  }

  _loadConfig() {
    if (existsSync(this.configPath)) {
      try {
        const parsed = JSON.parse(readFileSync(this.configPath, "utf8"));
        if (parsed && typeof parsed.token === "string" && parsed.token.length >= 16) {
          return parsed;
        }
      } catch {
        // Regenerate if corrupted
      }
    }
    const config = {
      token: randomBytes(24).toString("base64url"),
      createdAt: new Date().toISOString(),
    };
    this._saveJson(this.configPath, config);
    return config;
  }

  _loadConversations() {
    if (!existsSync(this.conversationsPath)) {
      return [];
    }
    try {
      const parsed = JSON.parse(readFileSync(this.conversationsPath, "utf8"));
      return Array.isArray(parsed) ? parsed : [];
    } catch {
      return [];
    }
  }

  _saveJson(filePath, data) {
    mkdirSync(dirname(filePath), { recursive: true });
    writeFileSync(filePath, JSON.stringify(data, null, 2), "utf8");
  }

  _persistConversations() {
    this._saveJson(this.conversationsPath, this.conversations);
  }

  getToken() {
    return process.env.BRIDGE_TOKEN?.trim() || this.config.token;
  }

  listConversations() {
    return [...this.conversations]
      .sort((a, b) => new Date(b.updatedAt).getTime() - new Date(a.updatedAt).getTime())
      .map((c) => this.summarize(c));
  }

  summarize(conv) {
    const lastMessage = conv.messages[conv.messages.length - 1];
    return {
      id: conv.id,
      agyConversationId: conv.agyConversationId ?? null,
      title: conv.title,
      model: conv.model,
      mode: conv.mode,
      workspacePath: conv.workspacePath ?? null,
      createdAt: conv.createdAt,
      updatedAt: conv.updatedAt,
      messageCount: conv.messages.length,
      lastMessagePreview: lastMessage ? lastMessage.text.slice(0, 140) : "",
    };
  }

  getConversation(id) {
    return this.conversations.find((c) => c.id === id) ?? null;
  }

  createConversation({ title, model, mode, workspacePath, agyConversationId } = {}) {
    const now = new Date().toISOString();
    const conv = {
      id: randomUUID(),
      agyConversationId: agyConversationId || null,
      title: (title || "").trim() || "New Conversation",
      model: (model || "").trim() || "",
      mode: (mode || "").trim() || "plan",
      workspacePath: (workspacePath || "").trim() || null,
      createdAt: now,
      updatedAt: now,
      messages: [],
    };
    this.conversations.unshift(conv);
    this._persistConversations();
    return conv;
  }

  updateConversation(id, patch) {
    const conv = this.getConversation(id);
    if (!conv) return null;

    if (typeof patch.title === "string" && patch.title.trim()) {
      conv.title = patch.title.trim();
    }
    if (typeof patch.model === "string") {
      conv.model = patch.model.trim();
    }
    if (typeof patch.mode === "string" && patch.mode.trim()) {
      conv.mode = patch.mode.trim();
    }
    if (patch.workspacePath !== undefined) {
      conv.workspacePath =
        typeof patch.workspacePath === "string" && patch.workspacePath.trim()
          ? patch.workspacePath.trim()
          : null;
    }
    if (typeof patch.agyConversationId === "string" && patch.agyConversationId.trim()) {
      conv.agyConversationId = patch.agyConversationId.trim();
    }

    conv.updatedAt = new Date().toISOString();
    this._persistConversations();
    return conv;
  }

  deleteConversation(id) {
    const idx = this.conversations.findIndex((c) => c.id === id);
    if (idx === -1) return false;
    this.conversations.splice(idx, 1);
    this._persistConversations();
    return true;
  }

  appendMessage(conversationId, message) {
    const conv = this.getConversation(conversationId);
    if (!conv) return null;

    const fullMessage = {
      id: message.id || randomUUID(),
      role: message.role,
      text: message.text || "",
      thoughts: message.thoughts || "",
      steps: Array.isArray(message.steps) ? message.steps : [],
      usage: message.usage ?? null,
      status: message.status || "done",
      createdAt: message.createdAt || new Date().toISOString(),
    };

    conv.messages.push(fullMessage);

    // Auto-title on first user prompt if still default
    if (
      fullMessage.role === "user" &&
      (conv.title === "New Conversation" || !conv.title.trim()) &&
      fullMessage.text.trim()
    ) {
      const cleaned = fullMessage.text.replace(/\s+/g, " ").trim();
      conv.title = cleaned.length > 48 ? `${cleaned.slice(0, 48)}…` : cleaned;
    }

    conv.updatedAt = new Date().toISOString();
    this._persistConversations();
    return fullMessage;
  }
}
