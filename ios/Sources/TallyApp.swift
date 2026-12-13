import SwiftUI

/// The one `Store`: the screens and the Shortcuts actions share it, so
/// both write through the same `Book`. Opened once, on first use.
enum Shared {
    static let opened = Result { try Store() }
}

@main
struct TallyApp: App {
    @State private var opened = Shared.opened

    var body: some Scene {
        WindowGroup {
            switch opened {
            case .success(let store):
                // The lock reads the store: inside its environment.
                RootView()
                    .modifier(AppLock())
                    .environment(store)
                    .task { await finishPendingTips() }
            case .failure(let error):
                ContentUnavailableView(
                    "Can't open your data",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription))
            }
        }
    }
}
