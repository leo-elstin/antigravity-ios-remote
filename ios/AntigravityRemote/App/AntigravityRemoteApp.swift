import SwiftUI

@main
struct AntigravityRemoteApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .onOpenURL { url in
                    store.handleIncomingURL(url)
                }
        }
    }
}
