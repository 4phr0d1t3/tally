import SwiftUI

/// The total balance, and each wallet with its own. Tap one to edit it;
/// the reorder button (↑↓) lets them be dragged into another order.
/// Archived wallets wait at the end, folded, to be brought back.
struct WalletsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// The archived wallet asked about.
    @State private var unarchiving: WalletInfo?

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
                if !store.archivedWallets.isEmpty && !nav.reordering {
                    Section {
                        DisclosureGroup {
                            ForEach(store.archivedWallets, id: \.index) { wallet in
                                Button {
                                    unarchiving = wallet
                                } label: {
                                    // Faded: out of the list until brought back.
                                    WalletRow(wallet: wallet)
                                        .opacity(0.6)
                                }
                                .tint(.primary)
                            }
                        } label: {
                            LabeledContent("Archived") {
                                Text(verbatim: "\(store.archivedWallets.count)")
                            }
                        }
                    }
                }
            }
            .confirmationDialog(
                Text(verbatim: unarchiving?.name ?? ""),
                isPresented: Binding(get: { unarchiving != nil }, set: { if !$0 { unarchiving = nil } }),
                titleVisibility: .visible, presenting: unarchiving
            ) { wallet in
                Button("Unarchive") {
                    _ = store.run { try $0.unarchiveWallet(index: wallet.index) }
                }
            }
            .environment(\.editMode, .constant(nav.reordering ? .active : .inactive))
            .navigationTitle("Wallets")
            .toolbar {
                if !nav.rail {
                    ToolbarItem(placement: .topBarLeading) { ReorderButton() }
                }
                PlusItem(nav: nav, sheet: .newWallet)
            }
        }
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
