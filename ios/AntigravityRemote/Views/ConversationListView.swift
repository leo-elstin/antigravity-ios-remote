import SwiftUI

struct ConversationListView: View {
    @Environment(AppStore.self) private var store
    @State private var searchText = ""
    @State private var sourceFilter: ConversationSourceFilter = .all

    private var filteredConversations: [ConversationSummary] {
        let bySource = store.conversations.filter { conv in
            switch sourceFilter {
            case .all: true
            case .desktop: conv.source == "desktop"
            case .cli: conv.source == "cli"
            case .bridge: conv.source == nil || conv.source == "bridge"
            }
        }
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return bySource
        }
        return bySource.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.lastMessagePreview.localizedCaseInsensitiveContains(searchText) ||
            ($0.projectName?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    /// Conversations grouped by workspace folder; most recently active project first,
    /// conversations without a project last.
    private var projectGroups: [ProjectGroup] {
        var groups: [String: [ConversationSummary]] = [:]
        var order: [String] = []
        for conversation in filteredConversations {
            let key = conversation.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(conversation)
        }
        // `order` follows the bridge's newest-first sort, so it is already most-recent-project-first.
        let sortedKeys = order.filter { !$0.isEmpty } + order.filter(\.isEmpty)
        return sortedKeys.map { key in
            let items = groups[key] ?? []
            return ProjectGroup(
                id: key,
                title: key.isEmpty ? "No Project" : (items.first?.projectName ?? key),
                conversations: items
            )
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

                if filteredConversations.isEmpty {
                    Section("Conversations") {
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
                    }
                } else {
                    ForEach(projectGroups) { group in
                        Section {
                            ForEach(group.conversations) { conversation in
                                NavigationLink(value: conversation.id) {
                                    ConversationRow(conversation: conversation)
                                }
                                .listRowBackground(Rectangle().fill(.ultraThinMaterial))
                            }
                            .onDelete { offsets in
                                Task {
                                    await store.deleteConversations(at: offsets, in: group.conversations)
                                }
                            }
                        } header: {
                            Label {
                                Text("\(group.title) (\(group.conversations.count))")
                            } icon: {
                                Image(systemName: group.id.isEmpty ? "tray" : "folder")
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
                Menu {
                    Picker("Source", selection: $sourceFilter) {
                        ForEach(ConversationSourceFilter.allCases) { filter in
                            Label(filter.title, systemImage: filter.systemImage)
                                .tag(filter)
                        }
                    }
                } label: {
                    Image(
                        systemName: sourceFilter == .all
                            ? "line.3.horizontal.decrease.circle"
                            : "line.3.horizontal.decrease.circle.fill"
                    )
                }
                .accessibilityLabel("Filter Conversations")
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
                Label(conversation.sourceTitle, systemImage: conversation.sourceSystemImage)
                if !conversation.model.isEmpty {
                    Label(conversation.model, systemImage: "cpu")
                        .lineLimit(1)
                }
                if !conversation.mode.isEmpty {
                    Label(conversation.mode, systemImage: "slider.horizontal.3")
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

private struct ProjectGroup: Identifiable {
    /// Full workspace path ("" for conversations without a project).
    let id: String
    let title: String
    let conversations: [ConversationSummary]
}
