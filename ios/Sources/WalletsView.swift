import SwiftUI

/// The total balance, and each wallet with its own. Tap one to edit it;
/// the reorder button (↑↓) lets them be dragged into another order.
/// The archive button (a box) opens the archived ones, to bring them back.
struct WalletsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TotalsPager()
                }
                Section {
                    ForEach(store.wallets, id: \.index) { wallet in
                        Button {
                            nav.sheet = .editWallet(wallet)
                        } label: {
                            WalletRow(wallet: wallet)
                        }
                        .tint(.primary)
                    }
                    .onMove(perform: store.moveWallets)
                }
            }
            .environment(\.editMode, .constant(nav.reordering ? .active : .inactive))
            .navigationTitle("Wallets")
            .toolbar {
                if !nav.rail {
                    ToolbarItem(placement: .topBarLeading) { ReorderButton() }
                    if !store.archivedWallets.isEmpty {
                        ToolbarItem(placement: .topBarLeading) { ArchivedButton(sheet: .archivedWallets) }
                    }
                }
                PlusItem(nav: nav, sheet: .newWallet)
            }
        }
    }
}

/// The archived wallets, faded. A tap asks, next to the row: bring it back
/// to its place in the list, or delete it for good with its movements
/// (after a warning). Closes itself when none are left.
struct ArchivedWallets: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The wallet asked about, and the one about to be deleted.
    @State private var asking: WalletInfo?
    @State private var deleting: WalletInfo?
    @State private var error: String?

    var body: some View {
        List {
            ForEach(store.archivedWallets, id: \.index) { wallet in
                Button {
                    asking = wallet
                } label: {
                    WalletRow(wallet: wallet)
                        .opacity(0.6)
                }
                .tint(.primary)
                .confirmationDialog(
                    Text(verbatim: wallet.name),
                    isPresented: Binding(
                        get: { asking?.index == wallet.index },
                        set: { if !$0 { asking = nil } }),
                    titleVisibility: .visible
                ) {
                    Button("Unarchive") {
                        error = store.run { try $0.unarchiveWallet(index: wallet.index) }
                    }
                    Button("Delete", role: .destructive) { deleting = wallet }
                }
            }
        }
        .alert(
            "Delete this wallet?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { wallet in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                error = store.run { try $0.deleteWallet(index: wallet.index) }
            }
        } message: { wallet in
            Text(verbatim: warning(for: wallet))
        }
        .errorAlert($error)
        .onChange(of: store.archivedWallets.isEmpty) { _, empty in
            if empty { dismiss() }
        }
        .navigationTitle("Archived")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
        }
    }

    /// What deleting a wallet takes with it: its movements, and when some
    /// are transfers, the balances of the wallets on their other end.
    private func warning(for wallet: WalletInfo) -> String {
        let usage = store.book.walletUsage(index: wallet.index)
        var parts = [String(localized: "This can't be undone. Its movements are deleted too: \(Int(usage.movements)).")]
        if usage.transfers > 0 {
            parts.append(String(localized: "Transfers among them: \(Int(usage.transfers)). The other wallets' balances change too."))
        }
        return parts.joined(separator: "\n\n")
    }
}

/// A wallet's icon, name and balance.
private struct WalletRow: View {
    @Environment(Store.self) private var store
    let wallet: WalletInfo

    var body: some View {
        HStack(spacing: 12) {
            Badge(icon: wallet.icon, color: store.color(wallet.color))
            VStack(alignment: .leading, spacing: 2) {
                Text(wallet.name)
                if wallet.savings {
                    Text("Savings")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(wallet.balanceText)
                .foregroundStyle(Look.moneyColor(wallet.balanceCents, savings: wallet.savings))
                .monospacedDigit()
        }
    }
}

/// The wallets added up, a page per total: every wallet, the money in
/// spending wallets, their debt, and savings. Swipe sideways; the dots say
/// which page it is.
struct TotalsPager: View {
    @Environment(Store.self) private var store
    @State private var page = 0

    private struct Page {
        let title: LocalizedStringKey
        let money: Money
        var savings = false
    }

    /// Green above zero, red below; savings above zero in blue.
    private func color(of page: Page) -> Color {
        Look.moneyColor(page.money.cents, savings: page.savings)
    }

    var body: some View {
        if let t = store.totals {
            let pages = [
                Page(title: "Total balance", money: t.all),
                Page(title: "In your favor", money: t.positive),
                Page(title: "Debt", money: t.debt),
                Page(title: "Savings", money: t.savings, savings: true),
            ]
            VStack(spacing: 10) {
                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(pages[i].title)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            // Numbers go on the right, as everywhere in the app.
                            Text(pages[i].money.text)
                                .font(.largeTitle.bold())
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .foregroundStyle(color(of: pages[i]))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 80)
                HStack(spacing: 7) {
                    ForEach(pages.indices, id: \.self) { i in
                        Circle()
                            .fill(i == page ? Color.primary : Color.secondary.opacity(0.4))
                            .frame(width: 7, height: 7)
                    }
                }
                .animation(.snappy, value: page)
                .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
        }
    }
}
