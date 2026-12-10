import SwiftUI

@main
struct TallyApp: App {
    @State private var opened = Result { try Store() }

    var body: some Scene {
        WindowGroup {
            switch opened {
            case .success(let store):
                RootView().environment(store)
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
