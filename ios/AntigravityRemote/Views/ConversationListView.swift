import SwiftUI

struct ConversationListView: View {
    @Environment(AppStore.self) private var store
    @State private var searchText = ""

    private var filteredConversations: [ConversationSummary] {
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return store.conversations
        }
        return store.conversations.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.lastMessagePreview.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        @Bindable var store = store

        ZStack {
            GlassBackdrop()

            List(selection: $store.selectedConversationID) {
                Section {
                    statusRow
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section("Conversations") {
                    if filteredConversations.isEmpty {
                        ContentUnavailableView(
                            searchText.isEmpty ? "No Conversations" : "No Matches",
                            systemImage: searchText.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass",
                            description: Text(
                                searchText.isEmpty
                                    ? "Tap + to start a remote Antigravity session."
                                    : "Try a different search term."
                            )
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(filteredConversations) { conversation in
                            NavigationLink(value: conversation.id) {
                                ConversationRow(conversation: conversation)
                            }
                            .listRowBackground(Rectangle().fill(.ultraThinMaterial))
                        }
                        .onDelete { offsets in
                            Task {
                                await store.deleteConversations(at: offsets, in: filteredConversations)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("Antigravity")
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .searchable(text: $searchText, prompt: "Search conversations")
        .refreshable {
            await store.connectAndRefresh()
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    store.isShowingSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Connection Settings")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.isShowingNewConversation = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .disabled(!store.isConnected)
                .accessibilityLabel("New Conversation")
            }
        }
    }

    private var statusRow: some View {
        Button {
            store.isShowingSettings = true
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.isConnected ? store.hostName : "Not Connected")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: store.isConnected ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(store.isConnected ? .green : .orange)
                }

                Spacer()

                if store.isConnecting {
                    ProgressView()
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var statusSubtitle: String {
        if store.isConnecting { return "Connecting to bridge…" }
        if store.isConnected {
            return store.agyAvailable ? "Bridge online • agy ready" : "Bridge online • agy unavailable"
        }
        return "Tap to configure host URL & token"
    }
}

private struct ConversationRow: View {
    let conversation: ConversationSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(conversation.title)
                    .font(.headline)
                    .lineLimit(1)

                Spacer()

                Text(conversation.formattedDate)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !conversation.lastMessagePreview.isEmpty {
                Text(conversation.lastMessagePreview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                if !conversation.model.isEmpty {
                    Label(conversation.model, systemImage: "cpu")
                }
                Label(conversation.mode, systemImage: "slider.horizontal.3")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}
