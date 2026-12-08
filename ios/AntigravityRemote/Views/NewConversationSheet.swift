import SwiftUI

struct NewConversationSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var selectedModel = ""
    @State private var selectedMode: AgentMode = .standard
    @State private var workspacePath = ""
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Session") {
                    TextField("Title (optional)", text: $title)

                    if !store.models.isEmpty {
                        Picker("Model", selection: $selectedModel) {
                            Text("Host Default").tag("")
                            ForEach(store.models) { model in
                                Text(model.name).tag(model.id)
                            }
                        }
                    }

                    Picker("Mode", selection: $selectedMode) {
                        ForEach(AgentMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage)
                                .tag(mode)
                        }
                    }
                }
                .listRowBackground(Rectangle().fill(.regularMaterial))

                Section {
                    TextField("Optional host workspace path", text: $workspacePath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Workspace")
                } footer: {
                    Text("Leave blank to use the bridge's current working directory on the remote host.")
                }
                .listRowBackground(Rectangle().fill(.regularMaterial))
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("New Conversation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task {
                            isCreating = true
                            await store.createConversation(
                                title: title,
                                model: selectedModel,
                                mode: selectedMode,
                                workspacePath: workspacePath
                            )
                            isCreating = false
                            dismiss()
                        }
                    }
                    .disabled(isCreating)
                }
            }
            .onAppear {
                if selectedModel.isEmpty, let first = store.models.first {
                    selectedModel = first.id
                }
            }
        }
        .presentationBackground(.ultraThinMaterial)
    }
}
