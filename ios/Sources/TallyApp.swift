import SwiftUI

@main
struct TallyApp: App {
    @State private var opened = Result { try Store() }

    var body: some Scene {
        WindowGroup {
            switch opened {
            case .success(let store):
                RootView().environment(store)
            case .failure(let error):
                ContentUnavailableView(
                    "Can't open your data",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription))
            }
        }
    }
}

/// The three tabs, with Apple's own tab bar.
struct RootView: View {
    var body: some View {
        TabView {
            MovementsView()
                .tabItem { Label("Movements", systemImage: "list.bullet") }
            WalletsView()
                .tabItem { Label("Wallets", systemImage: "wallet.bifold") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
