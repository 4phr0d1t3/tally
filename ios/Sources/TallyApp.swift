import SwiftUI

@main
struct TallyApp: App {
    @State private var opened = Result { try Store() }
    /// TestFlight only: switching to the made-up data, or back, opens it.
    @AppStorage(Store.sampleKey) private var sample = false

    var body: some Scene {
        WindowGroup {
            Group {
                switch opened {
                case .success(let store):
                    // Built anew for the other data: nothing of the screens
                    // carries over.
                    RootView().environment(store).id(sample)
                case .failure(let error):
                    ContentUnavailableView(
                        "Can't open your data",
                        systemImage: "exclamationmark.triangle",
                        description: Text(error.localizedDescription))
                }
            }
            .task { await finishPendingTips() }
            .onChange(of: sample) {
                opened = Result { try Store() }
            }
        }
    }
}
