import Charts
import SwiftUI

/// The Insights page's cards, in the order and with the ones hidden that the
/// user chose (kept in this device's preferences).
enum InsightCard: String, CaseIterable, Identifiable {
    case summary, byType, changes, flow, netWorth, savingsRate, subscriptions, topNames, calendar

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .summary: "Spent and income"
        case .byType: "Spending by type"
        case .changes: "Against the period before"
        case .flow: "Income and expenses"
        case .netWorth: "Net worth"
        case .savingsRate: "Savings rate"
        case .subscriptions: "Subscriptions"
        case .topNames: "Where it goes"
        case .calendar: "Spending by day"
        }
    }
}

/// Where the money goes, for the same period as Movements. The layout
/// button turns on a mode to reorder the cards and to hide or show them.
struct InsightsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// The type whose categories show under the chart.
    @State private var openGroup: UInt8?
    @AppStorage("insightsOrder") private var savedOrder = ""
    @AppStorage("insightsHidden") private var savedHidden = ""

    /// Every card, in the user's order (new ones last).
    private var order: [InsightCard] {
        let saved = savedOrder.split(separator: ",").compactMap { InsightCard(rawValue: String($0)) }
        return saved + InsightCard.allCases.filter { !saved.contains($0) }
    }

    private var hidden: Set<InsightCard> {
        Set(savedHidden.split(separator: ",").compactMap { InsightCard(rawValue: String($0)) })
    }

    var body: some View {
        NavigationStack {
            List {
                if nav.insightsEditing {
                    Section {
                        ForEach(order) { card in
                            let shown = !hidden.contains(card)
                            HStack(spacing: 12) {
                                Button {
                                    toggle(card)
                                } label: {
                                    Image(systemName: shown ? "eye" : "eye.slash")
                                        .foregroundStyle(shown ? store.accent : Color.secondary)
                                        .frame(width: 32)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(shown ? "Hide" : "Show"))
                                Text(card.title)
                                    .foregroundStyle(shown ? Color.primary : Color.secondary)
                            }
                        }
                        .onMove { from, to in
                            var cards = order
                            cards.move(fromOffsets: from, toOffset: to)
                            savedOrder = cards.map(\.rawValue).joined(separator: ",")
                        }
                    } footer: {
                        Text("Drag to reorder; the eye hides or shows a card.")
                    }
                    Section {
                        Toggle(
                            "Count movements out of the budget",
                            isOn: Binding(
                                get: { store.insightsCountOutOfBudget },
                                set: { store.setInsightsCountOutOfBudget($0) }))
                            .tint(store.accent)
                    }
                } else if let i = store.insights {
                    ForEach(order.filter { !hidden.contains($0) }) { card in
                        cardView(card, i)
                    }
                }
            }
            .environment(\.editMode, .constant(nav.insightsEditing ? .active : .inactive))
            .simultaneousGesture(swipe)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(nav.rail ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !nav.rail {
                    ToolbarItemGroup(placement: .principal) {
                        Button("Previous", systemImage: "chevron.left") { store.shift(-1) }
                            .disabled(!store.canShift)
                        PeriodMenu()
                        Button("Next", systemImage: "chevron.right") { store.shift(1) }
                            .disabled(!store.canShift)
                    }
                    ToolbarItem(placement: .topBarTrailing) { InsightsLayoutButton() }
                }
            }
            .topBar {
                if nav.rail {
                    PeriodCapsule()
                        .listEdges()
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                }
            }
        }
    }

    @ViewBuilder
    private func cardView(_ card: InsightCard, _ i: Insights) -> some View {
        switch card {
        case .summary:
            Section { Summary(insights: i) }
        case .byType:
            if !i.byGroup.isEmpty {
                Section(card.title) { ByGroupChart(insights: i, open: $openGroup) }
            }
        case .changes:
            if !i.changes.isEmpty {
                Section(card.title) {
                    ForEach(i.changes.prefix(8), id: \.category) { ChangeRow(change: $0) }
                }
            }
        case .flow:
            Section(card.title) { MonthsChart(months: i.months) }
        case .netWorth:
            Section(card.title) { NetWorthChart(months: i.months) }
        case .savingsRate:
            Section(card.title) { SavingsRateChart(months: i.months) }
        case .subscriptions:
            Section {
                SubscriptionsList(list: i.subscriptions)
            } header: {
                Text(card.title)
            } footer: {
                Text("Charges that came back in at least three of the last twelve months, for about the same.")
            }
        case .topNames:
            if !i.topNames.isEmpty {
                Section(card.title) { TopNames(list: i.topNames) }
            }
        case .calendar:
            Section(card.title) { SpendingCalendar(days: i.days) }
        }
    }

    private func toggle(_ card: InsightCard) {
        var set = hidden
        if set.contains(card) { set.remove(card) } else { set.insert(card) }
        savedHidden = set.map(\.rawValue).sorted().joined(separator: ",")
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                let dx = drag.translation.width
                guard !nav.insightsEditing, store.canShift, abs(dx) > 80,
                      abs(dx) > abs(drag.translation.height) * 2 else { return }
                withAnimation(.snappy) { store.shift(dx < 0 ? 1 : -1) }
            }
    }
}

/// Turns the cards' layout mode on and off; in the app's color while on.
struct InsightsLayoutButton: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    var round = false

    var body: some View {
        if round {
            RoundButton(
                systemImage: "slider.horizontal.3", label: "Arrange cards",
                tint: nav.insightsEditing ? store.accent : nil
            ) {
                withAnimation { nav.insightsEditing.toggle() }
            }
            .accessibilityAddTraits(nav.insightsEditing ? .isSelected : [])
        } else {
            Button("Arrange cards", systemImage: "slider.horizontal.3") {
                withAnimation { nav.insightsEditing.toggle() }
            }
        }
    }
}

/// Spent and earned in the period, and where spending is headed.
private struct Summary: View {
    let insights: Insights

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spent").font(.subheadline).foregroundStyle(.secondary)
                    Text(insights.spent.text).font(.title2.bold()).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Income").font(.subheadline).foregroundStyle(.secondary)
                    Text(insights.income.text).font(.title2.bold()).monospacedDigit().foregroundStyle(.green)
                }
            }
            if insights.saved.cents != 0 {
                HStack {
                    Text("Saved").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(insights.saved.text).font(.headline).monospacedDigit().foregroundStyle(.blue)
                }
            }
            if let projected = insights.projected, insights.daysElapsed < insights.daysTotal {
                VStack(alignment: .leading, spacing: 6) {
                    Text("At this pace you will spend \(projected.text) by the end of the period.")
                        .font(.subheadline)
                    // A share for drawing, not money.
                    Bar(
                        fraction: Double(insights.daysElapsed) / Double(max(insights.daysTotal, 1)),
                        color: .secondary)
                    Text("Day \(Int(insights.daysElapsed)) of \(Int(insights.daysTotal))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

/// A donut of spending by type; tapping a type below shows its categories.
private struct ByGroupChart: View {
    @Environment(Store.self) private var store
    let insights: Insights
    @Binding var open: UInt8?

    var body: some View {
        Chart(insights.byGroup, id: \.group) { share in
            SectorMark(
                angle: .value("Spent", Self.amount(share.spent.cents)),
                innerRadius: .ratio(0.62),
                angularInset: 1.5)
                .cornerRadius(4)
                .foregroundStyle(store.groupColor(share.group))
                .opacity(open == nil || open == share.group ? 1 : 0.35)
        }
        .chartLegend(.hidden)
        .frame(height: 220)
        .padding(.vertical, 8)
        ForEach(insights.byGroup, id: \.group) { share in
            Button {
                withAnimation(.snappy) { open = open == share.group ? nil : share.group }
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(store.groupColor(share.group))
                        .frame(width: 14, height: 14)
                        .frame(width: 40, height: 40)
                    Text(store.groupName(share.group))
                    Spacer()
                    Text(share.spent.text).monospacedDigit()
                    Text(Self.percent(share.spent.cents, of: insights.spent.cents))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                }
            }
            .tint(.primary)
            if open == share.group {
                ForEach(insights.byCategory.filter { $0.group == share.group }, id: \.category) { c in
                    if let index = c.category, let info = store.category(index) {
                        HStack(spacing: 12) {
                            Badge(icon: info.icon, color: store.groupColor(info.group), size: 32)
                            Text(info.name)
                            Spacer()
                            Text(c.spent.text).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(.leading, 28)
                    }
                }
            }
        }
    }

    /// For drawing only: charts take floating point.
    static func amount(_ cents: Int64) -> Double { Double(cents) / 100 }

    static func percent(_ part: Int64, of whole: Int64) -> String {
        guard whole > 0 else { return "" }
        return "\((part * 100 + whole / 2) / whole)%"
    }
}

/// A category's spending now against the period before: up in red, down in
/// green.
private struct ChangeRow: View {
    @Environment(Store.self) private var store
    let change: CategoryChange

    var body: some View {
        let delta = change.nowCents - change.beforeCents
        HStack(spacing: 12) {
            if let c = store.category(change.category) {
                Badge(icon: c.icon, color: store.groupColor(c.group))
                Text(c.name)
            } else {
                Text(verbatim: "?")
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(store.book.formatMoney(cents: change.nowCents)).monospacedDigit()
                HStack(spacing: 4) {
                    Image(systemName: delta > 0 ? "arrow.up" : delta < 0 ? "arrow.down" : "equal")
                    if change.beforeCents > 0 {
                        Text(verbatim: "\(abs(delta) * 100 / change.beforeCents)%")
                    } else {
                        Text("New")
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(delta > 0 ? Color.red : delta < 0 ? Color.green : Color.secondary)
            }
        }
    }
}

/// Twelve months of income and expenses, side by side.
private struct MonthsChart: View {
    let months: [MonthFlow]

    private struct Point: Identifiable {
        let id: String
        let month: Date
        let key: String
        let amount: Double
    }

    private var points: [Point] {
        months.flatMap { m -> [Point] in
            let date = Calendar.current.date(from: DateComponents(year: Int(m.year), month: Int(m.month), day: 1)) ?? .now
            return [
                Point(id: "\(m.year)-\(m.month)-i", month: date, key: "income", amount: Double(m.incomeCents) / 100),
                Point(id: "\(m.year)-\(m.month)-e", month: date, key: "expense", amount: Double(m.expenseCents) / 100),
            ]
        }
    }

    var body: some View {
        Chart(points) { p in
            BarMark(
                x: .value("Month", p.month, unit: .month),
                y: .value("Amount", p.amount))
                .foregroundStyle(by: .value("Kind", p.key))
                .position(by: .value("Kind", p.key))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(["income": Color.green, "expense": Color.red])
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow))
            }
        }
        .frame(height: 220)
        .padding(.vertical, 8)
        HStack(spacing: 16) {
            Label { Text("Income") } icon: { Circle().fill(.green).frame(width: 10, height: 10) }
            Label { Text("Expense") } icon: { Circle().fill(.red).frame(width: 10, height: 10) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

// MARK: Net worth, savings rate

/// For drawing only: charts take floating point.
private func amount(_ cents: Int64) -> Double { Double(cents) / 100 }

private func monthDate(_ m: MonthFlow) -> Date {
    Calendar.current.date(from: DateComponents(year: Int(m.year), month: Int(m.month), day: 1)) ?? .now
}

/// Every wallet added up at each month's end.
private struct NetWorthChart: View {
    @Environment(Store.self) private var store
    let months: [MonthFlow]

    var body: some View {
        if let last = months.last {
            let first = months.first?.netWorthCents ?? 0
            let change = last.netWorthCents - first
            HStack(alignment: .firstTextBaseline) {
                Text(store.book.formatMoney(cents: last.netWorthCents))
                    .font(.title2.bold())
                    .monospacedDigit()
                Spacer()
                Text(verbatim: (change >= 0 ? "+" : "") + store.book.formatMoney(cents: change))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(change >= 0 ? Color.green : Color.red)
            }
            Chart(months, id: \.month) { m in
                AreaMark(x: .value("Month", monthDate(m), unit: .month), y: .value("Net worth", amount(m.netWorthCents)))
                    .foregroundStyle(store.accent.opacity(0.2))
                LineMark(x: .value("Month", monthDate(m), unit: .month), y: .value("Net worth", amount(m.netWorthCents)))
                    .foregroundStyle(store.accent)
                    .interpolationMethod(.monotone)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow))
                }
            }
            .frame(height: 180)
            .padding(.vertical, 8)
        }
    }
}

/// What share of each month's income was kept: income less expenses.
private struct SavingsRateChart: View {
    let months: [MonthFlow]

    private struct RatePoint {
        let month: Date
        let rate: Int64
    }

    /// Whole percent; none for a month without income.
    private func rate(_ m: MonthFlow) -> Int64? {
        guard m.incomeCents > 0 else { return nil }
        return (m.incomeCents - m.expenseCents) * 100 / m.incomeCents
    }

    var body: some View {
        let rated = months.compactMap { m in rate(m).map { RatePoint(month: monthDate(m), rate: $0) } }
        if let latest = rated.last {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(latest.rate)%")
                    .font(.title2.bold())
                    .monospacedDigit()
                    .foregroundStyle(latest.rate >= 0 ? Color.green : Color.red)
                Spacer()
                Text(latest.month.formatted(.dateTime.month(.wide)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Chart(rated, id: \.month) { p in
                BarMark(x: .value("Month", p.month, unit: .month), y: .value("Rate", Double(p.rate)))
                    .foregroundStyle(p.rate >= 0 ? Color.green : Color.red)
                    .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow))
                }
            }
            .frame(height: 160)
            .padding(.vertical, 8)
        } else {
            Text("No income in these months.").foregroundStyle(.secondary)
        }
    }
}

// MARK: Subscriptions, names, calendar

private struct SubscriptionsList: View {
    @Environment(Store.self) private var store
    let list: [Subscription]

    var body: some View {
        if list.isEmpty {
            Text("None found yet.").foregroundStyle(.secondary)
        } else {
            ForEach(list, id: \.name) { s in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name)
                        Text("\(s.amount.text) a month")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(s.yearly.text).monospacedDigit()
                        Text("a year").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            let total = list.reduce(Int64(0)) { $0 + $1.yearly.cents }
            HStack {
                Text("Total a year").font(.subheadline.weight(.semibold))
                Spacer()
                Text(store.book.formatMoney(cents: total)).monospacedDigit().font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// The names the period's spending went to, the most first.
private struct TopNames: View {
    @Environment(Store.self) private var store
    let list: [NameSpend]

    var body: some View {
        let top = list.first?.spent.cents ?? 1
        ForEach(list, id: \.name) { n in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(n.name).lineLimit(1)
                    Text(verbatim: "×\(n.count)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(n.spent.text).monospacedDigit()
                }
                // A share for drawing, not money.
                Bar(fraction: Double(n.spent.cents) / Double(max(top, 1)), color: store.accent)
            }
            .padding(.vertical, 2)
        }
    }
}

/// The month as a calendar: the more spent on a day, the stronger its red.
private struct SpendingCalendar: View {
    @Environment(Store.self) private var store
    let days: [DaySpend]

    /// 1 Sunday ... 7 Saturday, from the user's week start.
    private var firstWeekday: Int {
        switch store.weekStart {
        case .monday: 2
        case .sunday: 1
        case .saturday: 7
        }
    }

    var body: some View {
        if let first = days.first {
            let most = max(days.map(\.cents).max() ?? 0, 1)
            let weekday = Calendar.current.component(.weekday, from: first.day.date)
            let blanks = (weekday - firstWeekday + 7) % 7
            let names = Calendar.current.veryShortStandaloneWeekdaySymbols
            VStack(spacing: 6) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    // Ids of their own: the headers' and the blanks' numbers
                    // would collide in the same grid.
                    ForEach(0..<7, id: \.self) { i in
                        Text(names[(firstWeekday - 1 + i) % 7])
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .id("name\(i)")
                    }
                    ForEach(0..<blanks, id: \.self) { i in
                        Color.clear.frame(height: 36).id("blank\(i)")
                    }
                    ForEach(days, id: \.day) { d in
                        // A share for drawing, not money.
                        let heat = Double(d.cents) / Double(most)
                        Text(verbatim: "\(d.day.day)")
                            .font(.caption.monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(
                                d.cents > 0 ? Color.red.opacity(0.15 + 0.7 * heat) : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel(Text(verbatim: "\(d.day.day): \(store.book.formatMoney(cents: d.cents))"))
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }
}
