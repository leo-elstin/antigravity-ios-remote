import Foundation
import Observation

@MainActor
@Observable
final class AppStore {
    // Connection settings
    var baseURL: String
    var token: String
    var isConnected = false
    var isConnecting = false
    var hostName = ""
    var hostPlatform = ""
    var agyAvailable = false
    var errorMessage: String?

    // Data
    var models: [ModelOption] = []
    var conversations: [ConversationSummary] = []
    var selectedConversationID: String?
    var activeConversation: ConversationDetail?
    var isLoadingConversation = false

    // Streaming state for the active turn
    var isStreaming = false
    var streamingText = ""
    var streamingThoughts = ""
    var streamingSteps: [AgentStep] = []

    // UI sheet triggers
    var isShowingSettings = false
    var isShowingNewConversation = false

    private var streamTask: Task<Void, Never>?

    init() {
        self.baseURL = KeychainStore.loadBaseURL()
        self.token = KeychainStore.loadToken()
        if self.baseURL.isEmpty || self.token.isEmpty {
            self.isShowingSettings = true
        }
    }

    var client: BridgeClient {
        BridgeClient(baseURLString: baseURL, token: token)
    }

    var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Deep Link Pairing (antigravity-remote://connect?url=...&token=...)

    func handleIncomingURL(_ url: URL) {
        guard url.scheme == "antigravity-remote",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return
        }

        if let serverURL = items.first(where: { $0.name == "url" })?.value {
            baseURL = serverURL
        }
        if let authToken = items.first(where: { $0.name == "token" })?.value {
            token = authToken
        }

        saveConnectionSettings()
        Task { await connectAndRefresh() }
    }

    func saveConnectionSettings() {
        KeychainStore.saveBaseURL(baseURL)
        KeychainStore.saveToken(token)
    }

    // MARK: - Connection & Loading

    func connectAndRefresh() async {
        guard isConfigured else {
            isConnected = false
            isShowingSettings = true
            return
        }

        isConnecting = true
        errorMessage = nil
        defer { isConnecting = false }

        do {
            let health = try await client.health()
            hostName = health.host
            hostPlatform = health.platform
            agyAvailable = health.agy.available
            isConnected = true

            async let fetchedModels = client.listModels()
            async let fetchedConversations = client.listConversations()

            let (loadedModels, loadedConversations) = try await (fetchedModels, fetchedConversations)
            models = loadedModels
            conversations = loadedConversations

            if let selectedID = selectedConversationID {
                await loadConversation(id: selectedID)
            }
        } catch {
            isConnected = false
            errorMessage = error.localizedDescription
        }
    }

    func refreshConversations() async {
        guard isConfigured else { return }
        do {
            conversations = try await client.listConversations()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadConversation(id: String) async {
        selectedConversationID = id
        isLoadingConversation = true
        errorMessage = nil
        defer { isLoadingConversation = false }

        do {
            activeConversation = try await client.getConversation(id: id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createConversation(
        title: String,
        model: String,
        mode: AgentMode,
        workspacePath: String
    ) async {
        errorMessage = nil
        do {
            let created = try await client.createConversation(
                title: title.isEmpty ? "New Conversation" : title,
                model: model,
                mode: mode.rawValue,
                workspacePath: workspacePath
            )
            activeConversation = created
            selectedConversationID = created.id
            await refreshConversations()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteConversations(at offsets: IndexSet, in list: [ConversationSummary]) async {
        for index in offsets {
            guard list.indices.contains(index) else { continue }
            await deleteConversation(id: list[index].id)
        }
    }

    func deleteConversation(id: String) async {
        do {
            try await client.deleteConversation(id: id)
            conversations.removeAll { $0.id == id }
            if selectedConversationID == id {
                selectedConversationID = nil
                activeConversation = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateActiveConversation(model: String? = nil, mode: AgentMode? = nil) async {
        guard let id = activeConversation?.id else { return }
        do {
            let updated = try await client.updateConversation(
                id: id,
                model: model,
                mode: mode?.rawValue
            )
            activeConversation = updated
            await refreshConversations()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Messaging & Streaming

    func sendPrompt(_ rawPrompt: String) async {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isStreaming else { return }

        // Auto-create a conversation if none is selected
        if activeConversation == nil {
            let defaultModel = models.first?.id ?? ""
            await createConversation(title: "", model: defaultModel, mode: .standard, workspacePath: "")
        }

        guard let convID = activeConversation?.id else { return }

        errorMessage = nil
        isStreaming = true
        streamingText = ""
        streamingThoughts = ""
        streamingSteps = []

        // Optimistically display user message immediately
        let tempUserID = "local-\(UUID().uuidString)"
        let optimisticUser = ChatMessage(
            id: tempUserID,
            role: "user",
            text: prompt,
            thoughts: "",
            steps: [],
            usage: nil,
            status: "done",
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
        activeConversation?.messages.append(optimisticUser)

        let model = activeConversation?.model
        let mode = activeConversation?.mode

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stream = self.client.streamMessage(
                    conversationId: convID,
                    prompt: prompt,
                    model: model,
                    mode: mode
                )

                for try await event in stream {
                    switch event {
                    case .userMessage(let confirmed):
                        if let idx = self.activeConversation?.messages.firstIndex(where: { $0.id == tempUserID }) {
                            self.activeConversation?.messages[idx] = confirmed
                        }
                    case .session(let info):
                        if let agyID = info.agyConversationId {
                            self.activeConversation?.agyConversationId = agyID
                        }
                    case .thought(let chunk):
                        self.streamingThoughts += chunk
                    case .delta(let chunk):
                        self.streamingText += chunk
                    case .step(let step):
                        if let idx = self.streamingSteps.firstIndex(where: { $0.index == step.index }) {
                            self.streamingSteps[idx] = step
                        } else {
                            self.streamingSteps.append(step)
                        }
                    case .done(let payload):
                        self.activeConversation?.messages.append(payload.message)
                        if let summary = payload.conversation {
                            self.activeConversation?.title = summary.title
                        }
                        self.streamingText = ""
                        self.streamingThoughts = ""
                        self.streamingSteps = []
                    case .error(let msg):
                        self.errorMessage = msg
                    }
                }
            } catch is CancellationError {
                // Handled by cancelActiveTurn
            } catch {
                self.errorMessage = error.localizedDescription
            }

            self.isStreaming = false
            await self.refreshConversations()
        }

        await streamTask?.value
    }

    func cancelActiveTurn() async {
        guard let convID = activeConversation?.id else { return }
        streamTask?.cancel()
        try? await client.cancelTurn(conversationId: convID)
        isStreaming = false
        await loadConversation(id: convID)
    }
}
