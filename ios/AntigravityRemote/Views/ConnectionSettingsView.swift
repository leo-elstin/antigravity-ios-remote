import SwiftUI

struct ConnectionSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draftURL = ""
    @State private var draftToken = ""
    @State private var testStatus: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://your-host.ts.net", text: $draftURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    SecureField("Bridge Auth Token", text: $draftToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Host Bridge")
                } footer: {
                    Text("Run the bridge on your Antigravity host and expose it privately via Tailscale or Cloudflare Tunnel. Your token is stored in the iOS Keychain.")
                }
                .listRowBackground(Rectangle().fill(.regularMaterial))

                if store.isConnected {
                    Section("Connected Host") {
                        LabeledContent("Host", value: store.hostName)
                        LabeledContent("Platform", value: store.hostPlatform)
                        LabeledContent("Antigravity CLI", value: store.agyAvailable ? "Ready" : "Unavailable")
                        LabeledContent("Models Loaded", value: "\(store.models.count)")
                    }
                    .listRowBackground(Rectangle().fill(.regularMaterial))
                }

                if let testStatus {
                    Section {
                        Text(testStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Rectangle().fill(.regularMaterial))
                }

                Section {
                    Button {
                        Task { await saveAndConnect() }
                    } label: {
                        HStack {
                            Spacer()
                            if store.isConnecting {
                                ProgressView()
                            } else {
                                Text("Save & Connect")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(
                        draftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        draftToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        store.isConnecting
                    )
                }
                .listRowBackground(Rectangle().fill(.regularMaterial))
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                draftURL = store.baseURL
                draftToken = store.token
            }
        }
        .presentationBackground(.ultraThinMaterial)
    }

    private func saveAndConnect() async {
        store.baseURL = draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
        store.token = draftToken.trimmingCharacters(in: .whitespacesAndNewlines)
        store.saveConnectionSettings()

        await store.connectAndRefresh()
        if store.isConnected {
            testStatus = "Connected to \(store.hostName)."
            dismiss()
        } else {
            testStatus = store.errorMessage ?? "Unable to reach bridge."
        }
    }
}
