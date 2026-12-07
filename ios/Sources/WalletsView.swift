import SwiftUI

/// The total balance, and each wallet with its own.
struct WalletsView: View {
    @Environment(Store.self) private var store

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
                        HStack(spacing: 12) {
                            Badge(icon: wallet.icon, color: Look.color(wallet.color))
                            Text(wallet.name)
                            Spacer()
                            Text(wallet.balanceText)
                                .foregroundStyle(wallet.balanceCents < 0 ? Color.red : Color.primary)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle("Wallets")
        }
    }
}
