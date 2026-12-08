import Foundation

// MARK: - Health & Models

struct HealthResponse: Codable, Sendable {
    let status: String
    let host: String
    let platform: String
    let bridgeVersion: String
    let agy: AgyHealth
}

struct AgyHealth: Codable, Sendable {
    let available: Bool
    let binary: String
    let summary: String?
    let error: String?
}

struct ModelsResponse: Codable, Sendable {
    let models: [ModelOption]
}

struct ModelOption: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

enum AgentMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard = ""
    case plan = "plan"
    case acceptEdits = "accept-edits"
    case auto = "auto"

    var id: String { rawValue.isEmpty ? "default" : rawValue }

    var title: String {
        switch self {
        case .standard: "Default"
        case .plan: "Plan"
        case .acceptEdits: "Accept Edits"
        case .auto: "Auto"
        }
    }

    var systemImage: String {
        switch self {
        case .standard: "sparkles"
        case .plan: "list.bullet.clipboard"
        case .acceptEdits: "pencil.and.outline"
        case .auto: "bolt.fill"
        }
    }
}

enum ConversationSourceFilter: String, CaseIterable, Identifiable {
    case all
    case desktop
    case cli
    case bridge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .desktop: "Desktop"
        case .cli: "CLI"
        case .bridge: "Mobile"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "tray.full"
        case .desktop: "desktopcomputer"
        case .cli: "terminal"
        case .bridge: "iphone"
        }
    }
}

// MARK: - Conversations & Messages

struct ConversationsResponse: Codable, Sendable {
    let conversations: [ConversationSummary]
}

struct ConversationDetailResponse: Codable, Sendable {
    let conversation: ConversationDetail
}

struct ConversationSummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let agyConversationId: String?
    var source: String?
    var title: String
    var model: String
    var mode: String
    var workspacePath: String?
    let createdAt: String
    var updatedAt: String
    var messageCount: Int
    var lastMessagePreview: String
    var isRunning: Bool?

    var formattedDate: String {
        DateFormatting.relativeString(from: updatedAt)
    }

    /// Folder name of the conversation's workspace (handles both `/` and Windows `\` separators).
    var projectName: String? {
        guard let path = workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
            return nil
        }
        let components = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return components.last.map(String.init) ?? path
    }

    var sourceTitle: String {
        switch source {
        case "desktop": "Desktop"
        case "cli": "CLI"
        default: "Mobile"
        }
    }

    var sourceSystemImage: String {
        switch source {
        case "desktop": "desktopcomputer"
        case "cli": "terminal"
        default: "iphone"
        }
    }
}

struct ConversationDetail: Codable, Identifiable, Sendable {
    let id: String
    var agyConversationId: String?
    var source: String?
    var title: String
    var model: String
    var mode: String
    var workspacePath: String?
    let createdAt: String
    var updatedAt: String
    var messages: [ChatMessage]
    var isRunning: Bool?
}

struct ChatMessage: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let role: String // "user" | "assistant"
    var text: String
    var thoughts: String
    var steps: [AgentStep]
    var usage: TokenUsage?
    var status: String
    let createdAt: String

    var isUser: Bool { role == "user" }
}

struct AgentStep: Codable, Identifiable, Hashable, Sendable {
    let index: Int
    var type: String
    var state: String
    var detail: String

    var id: Int { index }

    var displayTitle: String {
        type.replacingOccurrences(of: "_", with: " ").capitalized
    }

    var isDone: Bool {
        state.uppercased() == "DONE"
    }
}

struct TokenUsage: Codable, Hashable, Sendable {
    let inputTokens: Int
    let outputTokens: Int
    let thinkingTokens: Int
    let totalTokens: Int
}

// MARK: - SSE Event Payloads

struct SessionEventPayload: Codable, Sendable {
    let agyConversationId: String?
    let model: String?
    let cwd: String?
    let permissionMode: String?
}

struct DeltaEventPayload: Codable, Sendable {
    let delta: String
    let stepIndex: Int?
}

struct DoneEventPayload: Codable, Sendable {
    let message: ChatMessage
    let conversation: ConversationSummary?
}

struct ErrorEventPayload: Codable, Sendable {
    let error: String
}

enum BridgeSSEEvent: Sendable {
    case userMessage(ChatMessage)
    case session(SessionEventPayload)
    case thought(String)
    case delta(String)
    case step(AgentStep)
    case done(DoneEventPayload)
    case error(String)
}

// MARK: - Date Helper

enum DateFormatting {
    private nonisolated(unsafe) static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private nonisolated(unsafe) static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private nonisolated(unsafe) static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    static func relativeString(from iso: String) -> String {
        let date = isoWithFractional.date(from: iso) ?? isoStandard.date(from: iso)
        guard let date else { return "" }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}
