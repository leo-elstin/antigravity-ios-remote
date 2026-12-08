import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic

    var body: some View {
        @Bindable var store = store

        NavigationSplitView(columnVisibility: $columnVisibility) {
            ConversationListView()
        } detail: {
            if let conversationID = store.selectedConversationID {
                ChatView(conversationID: conversationID)
            } else {
                emptyDetailView
            }
        }
        .sheet(isPresented: $store.isShowingSettings) {
            ConnectionSettingsView()
        }
        .sheet(isPresented: $store.isShowingNewConversation) {
            NewConversationSheet()
        }
        .task {
            if store.isConfigured {
                await store.connectAndRefresh()
            }
        }
        .alert(
            "Connection Notice",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                store.errorMessage = nil
            }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private var emptyDetailView: some View {
        ZStack {
            GlassBackdrop()

            ContentUnavailableView {
                Label("Antigravity Remote", systemImage: "sparkles")
            } description: {
                if store.isConnected {
                    Text("Select a conversation or start a new session on \(store.hostName).")
                } else {
                    Text("Connect to your host Antigravity bridge to start chatting.")
                }
            } actions: {
                if store.isConnected {
                    Button {
                        store.isShowingNewConversation = true
                    } label: {
                        Label("New Conversation", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        store.isShowingSettings = true
                    } label: {
                        Label("Configure Connection", systemImage: "link")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}
