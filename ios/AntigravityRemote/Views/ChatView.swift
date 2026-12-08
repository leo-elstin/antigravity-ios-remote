import SwiftUI

struct ChatView: View {
    @Environment(AppStore.self) private var store
    let conversationID: String

    @State private var draft = ""
    @FocusState private var isComposerFocused: Bool

    private let quickPrompts = [
        ("Check workspace status", "git status & recent changes"),
        ("Summarize this project", "architecture and key files"),
        ("Plan a new feature", "break down next steps")
    ]

    private var messages: [ChatMessage] {
        store.activeConversation?.messages ?? []
    }

    private var currentMode: AgentMode {
        AgentMode(rawValue: store.activeConversation?.mode ?? "") ?? .standard
    }

    private var currentModelLabel: String {
        guard let activeModelID = store.activeConversation?.model, !activeModelID.isEmpty else {
            return "Default"
        }
        if let match = store.models.first(where: { $0.id == activeModelID }) {
            return match.name
        }
        return activeModelID
    }

    var body: some View {
        ZStack {
            GlassBackdrop()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if store.isLoadingConversation && messages.isEmpty {
                            ProgressView("Loading conversation…")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 64)
                        } else if messages.isEmpty && !store.isStreaming {
                            agenticEmptyState
                        } else {
                            ForEach(messages) { message in
                                MessageRowView(message: message)
                                    .id(message.id)
                            }

                            if store.isStreaming {
                                StreamingMessageRow(
                                    text: store.streamingText,
                                    thoughts: store.streamingThoughts,
                                    steps: store.streamingSteps
                                )
                                .id("streaming-turn")
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: store.streamingText) { _, _ in
                    scrollToBottom(proxy)
                }
            }
        }
        .navigationTitle(store.activeConversation?.title ?? "Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                sessionMenu
            }
        }
        .safeAreaInset(edge: .bottom) {
            floatingComposer
        }
        .task(id: conversationID) {
            if store.activeConversation?.id != conversationID {
                await store.loadConversation(id: conversationID)
            }
        }
    }

    // MARK: - Clean Agentic Empty State

    private var agenticEmptyState: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)

                Text("How can I help?")
                    .font(.title2.weight(.semibold))

                if !store.hostName.isEmpty {
                    Text("Connected to \(store.hostName)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 48)

            VStack(spacing: 10) {
                ForEach(quickPrompts, id: \.0) { title, subtitle in
                    Button {
                        Task { await store.sendPrompt(title) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 14))
                    .tint(.secondary)
                }
            }
            .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Minimal Top Toolbar Menu

    private var sessionMenu: some View {
        Menu {
            if let source = store.activeConversation?.source {
                Label("Source: \(source.capitalized)", systemImage: source == "desktop" ? "desktopcomputer" : source == "cli" ? "terminal" : "iphone")
            }

            if let workspace = store.activeConversation?.workspacePath, !workspace.isEmpty {
                Label(workspace, systemImage: "folder")
            }

            Divider()

            Button {
                Task { await store.loadConversation(id: conversationID) }
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Session Options")
    }

    // MARK: - Floating Frosted Glass Composer (Claude iOS Style)

    private var floatingComposer: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Message Antigravity…", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .focused($isComposerFocused)
                .padding(.horizontal, 4)

            HStack(spacing: 8) {
                // Inline Model Picker
                if !store.models.isEmpty {
                    Menu {
                        ForEach(store.models) { model in
                            Button {
                                Task { await store.updateActiveConversation(model: model.id) }
                            } label: {
                                if store.activeConversation?.model == model.id {
                                    Label(model.name, systemImage: "checkmark")
                                } else {
                                    Text(model.name)
                                }
                            }
                        }
                    } label: {
                        Label(currentModelLabel, systemImage: "cpu")
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .buttonBorderShape(.capsule)
                    .tint(.secondary)
                }

                // Inline Mode Picker
                Menu {
                    ForEach(AgentMode.allCases) { mode in
                        Button {
                            Task { await store.updateActiveConversation(mode: mode) }
                        } label: {
                            if currentMode == mode {
                                Label(mode.title, systemImage: "checkmark")
                            } else {
                                Label(mode.title, systemImage: mode.systemImage)
                            }
                        }
                    }
                } label: {
                    Label(currentMode.title, systemImage: currentMode.systemImage)
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .buttonBorderShape(.capsule)
                .tint(currentMode == .standard ? .secondary : .accentColor)

                Spacer(minLength: 4)

                // Send / Stop Button
                if store.isStreaming {
                    Button {
                        Task { await store.cancelActiveTurn() }
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .tint(.red)
                    .accessibilityLabel("Stop Generation")
                } else {
                    Button {
                        let text = draft
                        draft = ""
                        isComposerFocused = false
                        Task { await store.sendPrompt(text) }
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send Prompt")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            if store.isStreaming {
                proxy.scrollTo("streaming-turn", anchor: .bottom)
            } else if let lastID = messages.last?.id {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        }
    }
}
