import SwiftUI

struct ChatView: View {
    @Environment(AppStore.self) private var store
    let conversationID: String

    @State private var draft = ""
    @FocusState private var isComposerFocused: Bool

    private var messages: [ChatMessage] {
        store.activeConversation?.messages ?? []
    }

    private var currentMode: AgentMode {
        AgentMode(rawValue: store.activeConversation?.mode ?? "") ?? .standard
    }

    var body: some View {
        ZStack {
            GlassBackdrop()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if store.isLoadingConversation && messages.isEmpty {
                            ProgressView("Loading conversation…")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 48)
                        } else if messages.isEmpty && !store.isStreaming {
                            ContentUnavailableView(
                                "Start a Turn",
                                systemImage: "text.bubble",
                                description: Text("Send a prompt below to run Antigravity on \(store.hostName).")
                            )
                            .padding(.top, 48)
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
                    .padding(.horizontal)
                    .padding(.vertical, 12)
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
            composerBar
        }
        .task(id: conversationID) {
            if store.activeConversation?.id != conversationID {
                await store.loadConversation(id: conversationID)
            }
        }
    }

    // MARK: - Native Toolbar Session Menu

    private var sessionMenu: some View {
        Menu {
            if !store.models.isEmpty {
                Menu("Model") {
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
                }
            }

            Menu("Mode") {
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

    // MARK: - Native Frosted Glass Composer

    private var composerBar: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(alignment: .bottom, spacing: 10) {
                TextField("Ask Antigravity…", text: $draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                    )

                if store.isStreaming {
                    Button {
                        Task { await store.cancelActiveTurn() }
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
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
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send Prompt")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(.ultraThinMaterial)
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
