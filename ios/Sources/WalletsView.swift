import SwiftUI

/// The total balance, and each wallet with its own. Tap one to edit it;
/// the reorder button (↑↓) lets them be dragged into another order.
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
                            HStack(spacing: 12) {
                                Badge(icon: wallet.icon, color: Look.color(wallet.color))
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
                                    .foregroundStyle(Look.moneyColor(wallet.balanceCents))
                                    .monospacedDigit()
                            }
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
                }
                PlusItem(nav: nav, sheet: .newWallet)
            }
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
        if page.money.cents > 0 && page.savings { return .blue }
        return Look.moneyColor(page.money.cents)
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
