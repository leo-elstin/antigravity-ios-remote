import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

/**
 * Simple file-backed store for bridge configuration (token, hidden IDs) and conversation history.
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
          if (!Array.isArray(parsed.hiddenIds)) parsed.hiddenIds = [];
          return parsed;
        }
      } catch {
        // Regenerate if corrupted
      }
    }
    const config = {
      token: randomBytes(24).toString("base64url"),
      hiddenIds: [],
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

  _persistConfig() {
    this._saveJson(this.configPath, this.config);
  }

  _persistConversations() {
    this._saveJson(this.conversationsPath, this.conversations);
  }

  getToken() {
    return process.env.BRIDGE_TOKEN?.trim() || this.config.token;
  }

  isHidden(id) {
    return Array.isArray(this.config.hiddenIds) && this.config.hiddenIds.includes(id);
  }

  hideId(id) {
    if (!Array.isArray(this.config.hiddenIds)) {
      this.config.hiddenIds = [];
    }
    if (!this.config.hiddenIds.includes(id)) {
      this.config.hiddenIds.push(id);
      this._persistConfig();
    }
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
      source: conv.source || "bridge",
      title: conv.title,
      model: conv.model,
      mode: conv.mode,
      workspacePath: conv.workspacePath ?? null,
      createdAt: conv.createdAt,
      updatedAt: conv.updatedAt,
      messageCount: conv.messages.length,
      lastMessagePreview: lastMessage ? lastMessage.text.replace(/\s+/g, " ").slice(0, 140) : "",
    };
  }

  getConversation(id) {
    return this.conversations.find((c) => c.id === id || c.agyConversationId === id) ?? null;
  }

  createConversation({ title, model, mode, workspacePath, agyConversationId, source } = {}) {
    const now = new Date().toISOString();
    const conv = {
      id: randomUUID(),
      agyConversationId: agyConversationId || null,
      source: source || "bridge",
      title: (title || "").trim() || "New Conversation",
      model: (model || "").trim() || "",
      mode: typeof mode === "string" ? mode.trim() : "",
      workspacePath: (workspacePath || "").trim() || null,
      createdAt: now,
      updatedAt: now,
      messages: [],
    };
    this.conversations.unshift(conv);
    this._persistConversations();
    return conv;
  }

  adoptConversation(discovered) {
    const existing = this.getConversation(discovered.id);
    if (existing) return existing;

    const conv = {
      id: discovered.id,
      agyConversationId: discovered.agyConversationId ?? null,
      source: discovered.source || "cli",
      title: discovered.title || "Antigravity Session",
      model: discovered.model || "",
      mode: discovered.mode || "",
      workspacePath: discovered.workspacePath ?? null,
      createdAt: discovered.createdAt || new Date().toISOString(),
      updatedAt: discovered.updatedAt || new Date().toISOString(),
      messages: Array.isArray(discovered.messages) ? discovered.messages : [],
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
    if (typeof patch.mode === "string") {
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
    const idx = this.conversations.findIndex((c) => c.id === id || c.agyConversationId === id);
    if (idx === -1) return false;
    const removed = this.conversations[idx];
    this.conversations.splice(idx, 1);
    // If it was adopted from CLI/Desktop, also hide its ID so it doesn't reappear from disk discovery
    if (removed.source === "cli" || removed.source === "desktop") {
      this.hideId(removed.id);
    }
    if (removed.agyConversationId) {
      this.hideId(removed.agyConversationId);
    }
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
