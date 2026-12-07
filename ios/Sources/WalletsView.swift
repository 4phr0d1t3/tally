import SwiftUI

/// The total balance, and each wallet with its own. Tap one to edit it.
struct WalletsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total balance")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(store.balanceText)
                            .font(.largeTitle.bold())
                            .monospacedDigit()
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    ForEach(store.wallets, id: \.index) { wallet in
                        Button {
                            nav.sheet = .editWallet(wallet)
                        } label: {
                            HStack(spacing: 12) {
                                Badge(icon: wallet.icon, color: Look.color(wallet.color))
                                Text(wallet.name)
                                Spacer()
                                Text(wallet.balanceText)
                                    .foregroundStyle(wallet.balanceCents < 0 ? Color.red : Color.primary)
                                    .monospacedDigit()
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
            .navigationTitle("Wallets")
            .toolbar { PlusItem(nav: nav, sheet: .newWallet) }
        }
    }
}
