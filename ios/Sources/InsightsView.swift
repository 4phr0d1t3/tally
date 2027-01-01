import Charts
import SwiftUI

/// The Insights page's cards, in the order and with the ones hidden that the
/// user chose (kept in this device's preferences).
enum InsightCard: String, CaseIterable, Identifiable {
    case summary, byType, changes, flow, netWorth, savingsRate, subscriptions, topNames, calendar
    case coming, weekdays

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
        case .coming: "Rest of the month"
        case .weekdays: "Spending by weekday"
        }
    }
}

/// Where the money goes, for the same period as Movements. The layout
/// button turns on a mode to reorder the cards and to hide or show them.
/// Next to Movements (the Duo open and sideways), their capsule moves both.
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
                    ToolbarItem(placement: .topBarTrailing) { InsightsLayoutButton() }
                }
            }
            // As far from the top as the capsule next to it.
            .contentMargins(.top, nav.wide ? 16 : nil, for: .scrollContent)
            .topBar {
                if !nav.wide { PeriodCapsule().overListPadding() }
            }
            .marksUse(of: .insights)
        }
    }

    @ViewBuilder
    private func cardView(_ card: InsightCard, _ i: Insights) -> some View {
        switch card {
        case .summary:
            Section { Summary(insights: i, planned: store.plannedSpending) }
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
            Section {
                SpendingCalendar(days: i.days)
            } header: {
                HStack {
                    Text(card.title)
                    Spacer()
                    if let first = i.days.first {
                        Text(first.day.date.formatted(.dateTime.month(.wide).year()))
                    }
                }
            } footer: {
                Text("Tap a day to see its movements.")
            }
        case .coming:
            if let coming = store.coming {
                let underWay = Calendar.current.isDateInToday(coming.first.date)
                Section {
                    ComingList(coming: coming, underWay: underWay)
                } header: {
                    HStack {
                        Text(underWay ? card.title : "Recurring")
                        Spacer()
                        Text(coming.last.date.formatted(.dateTime.month(.wide).year()))
                    }
                } footer: {
                    if underWay {
                        Text("Your repeating movements from tomorrow to the end of the month.")
                    } else {
                        Text("Your repeating movements that month, and the balance it would start and end with.")
                    }
                }
            }
        case .weekdays:
            Section {
                WeekdayChart(days: i.byWeekday)
            } header: {
                Text(card.title)
            } footer: {
                Text("What you spend on each day of the week, on average, in this period.")
            }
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

/// Spent and earned in the period against the one before, and where
/// spending is headed against the month's budget.
private struct Summary: View {
    @Environment(Store.self) private var store
    let insights: Insights
    /// The month's planned expenses, when the period is a month.
    let planned: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spent").font(.subheadline).foregroundStyle(.secondary)
                    Text(insights.spent.text).font(.title2.bold()).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let before = insights.spentBefore {
                        Versus(now: insights.spent.cents, before: before.cents, upIsGood: false)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Income").font(.subheadline).foregroundStyle(.secondary)
                    Text(insights.income.text).font(.title2.bold()).monospacedDigit().foregroundStyle(.green)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let before = insights.incomeBefore {
                        Versus(now: insights.income.cents, before: before.cents, upIsGood: true)
                    }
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
                    if let planned, planned > 0 {
                        let over = projected.cents - planned
                        let budget = store.book.formatMoney(cents: planned)
                        Group {
                            if over > 0 {
                                Text("\(store.book.formatMoney(cents: over)) over your budget of \(budget).")
                            } else {
                                Text("\(store.book.formatMoney(cents: -over)) under your budget of \(budget).")
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(over > 0 ? Color.red : Color.green)
                    }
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

/// Up or down against the period before, in whole percent: green when it
/// is good news.
private struct Versus: View {
    let now: Int64
    let before: Int64
    let upIsGood: Bool

    var body: some View {
        if before > 0 {
            let delta = now - before
            let good: Bool? = delta == 0 ? nil : (delta > 0) == upIsGood
            HStack(spacing: 3) {
                Image(systemName: delta > 0 ? "arrow.up" : delta < 0 ? "arrow.down" : "equal")
                Text("\((abs(delta) * 100 + before / 2) / before)% vs. before")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(good == nil ? Color.secondary : good == true ? Color.green : Color.red)
        }
    }
}

/// A donut of spending by type, with the total in its middle; tapping a
/// type, on the chart or below it, shows its categories.
private struct ByGroupChart: View {
    @Environment(Store.self) private var store
    let insights: Insights
    @Binding var open: UInt8?

    /// The donut's hole, as a share of its size.
    private let hole = 0.62

    var body: some View {
        let picked = insights.byGroup.first { $0.group == open }
        Chart(insights.byGroup, id: \.group) { share in
            SectorMark(
                angle: .value("Spent", Self.amount(share.spent.cents)),
                innerRadius: .ratio(hole),
                angularInset: 1.5)
                .cornerRadius(4)
                .foregroundStyle(store.groupColor(share.group))
                .opacity(open == nil || open == share.group ? 1 : 0.35)
        }
        .chartLegend(.hidden)
        .chartBackground { proxy in
            GeometryReader { geo in
                if let frame = proxy.plotFrame {
                    let rect = geo[frame]
                    VStack(spacing: 2) {
                        Text(picked.map { store.groupName($0.group) } ?? String(localized: "Spent"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(picked?.spent.text ?? insights.spent.text)
                            .font(.headline)
                            .monospacedDigit()
                        if let picked {
                            Text(Self.percent(picked.spent.cents, of: insights.spent.cents))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: min(rect.width, rect.height) * hole * 0.8)
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let frame = proxy.plotFrame else { return }
                        let group = tapped(location, in: geo[frame])
                        withAnimation(.snappy) { open = open == group ? nil : group }
                    }
            }
        }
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

    /// The type under a tap at `point`, on a donut drawn in `rect` from the
    /// top and clockwise; `nil` in its hole or outside it.
    private func tapped(_ point: CGPoint, in rect: CGRect) -> UInt8? {
        let dx = point.x - rect.midX, dy = point.y - rect.midY
        let radius = min(rect.width, rect.height) / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance <= radius, distance >= radius * hole else { return nil }
        var angle = Double(atan2(dx, -dy))
        if angle < 0 { angle += 2 * Double.pi }
        // Where on the way round, against the shares added up (a share for
        // drawing, not money).
        let total = insights.byGroup.reduce(Int64(0)) { $0 + $1.spent.cents }
        guard total > 0 else { return nil }
        let at = Int64(Double(total) * angle / (2 * Double.pi))
        var sum: Int64 = 0
        for share in insights.byGroup {
            sum += share.spent.cents
            if at < sum { return share.group }
        }
        return insights.byGroup.last?.group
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

/// Twelve months of income and expenses, side by side; tapping a month
/// shows its numbers.
private struct MonthsChart: View {
    @Environment(Store.self) private var store
    let months: [MonthFlow]
    @State private var selected: Date?

    private struct Point: Identifiable {
        let id: String
        let month: Date
        let key: String
        let amount: Double
    }

    private var points: [Point] {
        months.flatMap { m -> [Point] in
            let date = monthDate(m)
            return [
                Point(id: "\(m.year)-\(m.month)-i", month: date, key: "income", amount: amount(m.incomeCents)),
                Point(id: "\(m.year)-\(m.month)-e", month: date, key: "expense", amount: amount(m.expenseCents)),
            ]
        }
    }

    var body: some View {
        if let shown = months.first(where: { monthDate($0) == selected }) ?? months.last {
            VStack(alignment: .leading, spacing: 4) {
                Text(monthDate(shown).formatted(.dateTime.month(.wide).year()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Label { Text(store.book.formatMoney(cents: shown.incomeCents)) } icon: {
                        Circle().fill(.green).frame(width: 10, height: 10)
                    }
                    Label { Text(store.book.formatMoney(cents: shown.expenseCents)) } icon: {
                        Circle().fill(.red).frame(width: 10, height: 10)
                    }
                }
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
        }
        Chart(points) { p in
            BarMark(
                x: .value("Month", p.month, unit: .month),
                y: .value("Amount", p.amount))
                .foregroundStyle(by: .value("Kind", p.key))
                .position(by: .value("Kind", p.key))
                .cornerRadius(3)
                .opacity(selected == nil || selected == p.month ? 1 : 0.35)
        }
        .chartForegroundStyleScale(["income": Color.green, "expense": Color.red])
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow))
            }
        }
        .monthTaps(months, $selected)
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

extension View {
    /// Tapping a chart over `months` picks the month under the finger (its
    /// first day); tapping it again, outside the months, or moving to
    /// another period, lets it go.
    fileprivate func monthTaps(_ months: [MonthFlow], _ selected: Binding<Date?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        var picked: Date?
                        if let frame = proxy.plotFrame,
                           let date: Date = proxy.value(atX: location.x - geo[frame].origin.x),
                           let m = months.first(where: {
                               Calendar.current.isDate(monthDate($0), equalTo: date, toGranularity: .month)
                           }) {
                            picked = monthDate(m)
                        }
                        withAnimation(.snappy) {
                            selected.wrappedValue = selected.wrappedValue == picked ? nil : picked
                        }
                    }
            }
        }
        .onChange(of: months.last.map(monthDate)) { selected.wrappedValue = nil }
    }
}

/// Every wallet added up at each month's end; tapping a month shows it.
private struct NetWorthChart: View {
    @Environment(Store.self) private var store
    let months: [MonthFlow]
    @State private var selected: Date?

    var body: some View {
        if let first = months.first,
           let shown = months.first(where: { monthDate($0) == selected }) ?? months.last {
            let change = shown.netWorthCents - first.netWorthCents
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.book.formatMoney(cents: shown.netWorthCents))
                        .font(.title2.bold())
                        .monospacedDigit()
                    Text(monthDate(shown).formatted(.dateTime.month(.wide).year()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: (change >= 0 ? "+" : "") + store.book.formatMoney(cents: change))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(change >= 0 ? Color.green : Color.red)
                    Text("since \(monthDate(first).formatted(.dateTime.month(.abbreviated).year()))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Chart {
                ForEach(months, id: \.month) { m in
                    AreaMark(x: .value("Month", monthDate(m), unit: .month), y: .value("Net worth", amount(m.netWorthCents)))
                        .foregroundStyle(store.accent.opacity(0.2))
                    LineMark(x: .value("Month", monthDate(m), unit: .month), y: .value("Net worth", amount(m.netWorthCents)))
                        .foregroundStyle(store.accent)
                        .interpolationMethod(.monotone)
                }
                if selected != nil {
                    PointMark(
                        x: .value("Month", monthDate(shown), unit: .month),
                        y: .value("Net worth", amount(shown.netWorthCents)))
                        .foregroundStyle(store.accent)
                        .symbolSize(80)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow))
                }
            }
            .monthTaps(months, $selected)
            .frame(height: 180)
            .padding(.vertical, 8)
        }
    }
}

/// What share of each month's income was kept: income less expenses.
/// Tapping a month shows its rate.
private struct SavingsRateChart: View {
    let months: [MonthFlow]
    @State private var selected: Date?

    /// Whole percent; none for a month without income.
    private func rate(_ m: MonthFlow) -> Int64? {
        guard m.incomeCents > 0 else { return nil }
        return (m.incomeCents - m.expenseCents) * 100 / m.incomeCents
    }

    var body: some View {
        if months.contains(where: { $0.incomeCents > 0 }),
           let shown = months.first(where: { monthDate($0) == selected }) ?? months.last {
            let kept = rate(shown)
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: kept.map { "\($0)%" } ?? "—")
                    .font(.title2.bold())
                    .monospacedDigit()
                    .foregroundStyle(kept.map { $0 >= 0 ? Color.green : Color.red } ?? Color.secondary)
                Spacer()
                Text(monthDate(shown).formatted(.dateTime.month(.wide).year()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            // Every month keeps its place, without a bar if nothing came in.
            Chart(months, id: \.month) { m in
                let kept = rate(m) ?? 0
                BarMark(x: .value("Month", monthDate(m), unit: .month), y: .value("Rate", Double(kept)))
                    .foregroundStyle(kept >= 0 ? Color.green : Color.red)
                    .cornerRadius(3)
                    .opacity(selected == nil || selected == monthDate(m) ? 1 : 0.35)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow))
                }
            }
            .monthTaps(months, $selected)
            .frame(height: 160)
            .padding(.vertical, 8)
        } else {
            Text("No income in these months.").foregroundStyle(.secondary)
        }
    }
}

/// Spending on each day of the week, on average; tapping a day shows it.
private struct WeekdayChart: View {
    @Environment(Store.self) private var store
    let days: [WeekdaySpend]
    @State private var selected: UInt8?

    /// "Mon" for 1 up to "Sun" for 7.
    private func name(_ weekday: UInt8) -> String {
        Calendar.current.shortStandaloneWeekdaySymbols[Int(weekday) % 7]
    }

    var body: some View {
        if let shown = days.first(where: { $0.weekday == selected })
            ?? days.max(by: { $0.average.cents < $1.average.cents }),
            days.contains(where: { $0.total.cents > 0 }) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Calendar.current.standaloneWeekdaySymbols[Int(shown.weekday) % 7].localizedCapitalized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(shown.average.text).font(.title2.bold()).monospacedDigit()
                    Text("on average").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(shown.total.text).font(.subheadline).monospacedDigit()
                    Text("in total").font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Chart(days, id: \.weekday) { d in
                BarMark(x: .value("Day", name(d.weekday)), y: .value("Average", amount(d.average.cents)))
                    .foregroundStyle(store.accent)
                    .cornerRadius(3)
                    .opacity(selected == nil || selected == d.weekday ? 1 : 0.35)
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onTapGesture { location in
                            var picked: UInt8?
                            if let frame = proxy.plotFrame,
                               let label: String = proxy.value(atX: location.x - geo[frame].origin.x) {
                                picked = days.first { name($0.weekday) == label }?.weekday
                            }
                            withAnimation(.snappy) { selected = selected == picked ? nil : picked }
                        }
                }
            }
            .frame(height: 160)
            .padding(.vertical, 8)
        } else {
            Text("No spending in this period.").foregroundStyle(.secondary)
        }
    }
}

/// The repeating movements still to come in a month, and the balance they
/// leave at its end.
private struct ComingList: View {
    @Environment(Store.self) private var store
    let coming: Coming
    /// This month, and not one to come.
    let underWay: Bool

    /// How many show before "and N more".
    private let shown = 8

    var body: some View {
        let change = coming.expected.cents - coming.balance.cents
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if underWay {
                        Text("Now")
                    } else {
                        Text(coming.first.date.formatted(.dateTime.day().month(.abbreviated)))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                Text(coming.balance.text).font(.title3.bold()).monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(coming.last.date.formatted(.dateTime.day().month(.abbreviated)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(coming.expected.text)
                    .font(.title3.bold())
                    .monospacedDigit()
                    .foregroundStyle(change > 0 ? Color.green : change < 0 ? Color.red : Color.primary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.vertical, 4)
        if coming.movements.isEmpty {
            Text("Nothing repeats before the month ends.").foregroundStyle(.secondary)
        } else {
            ForEach(Array(coming.movements.prefix(shown).enumerated()), id: \.offset) { _, m in
                MovementRow(movement: m, detail: Self.when(m.date))
            }
            if coming.movements.count > shown {
                Text("And \(coming.movements.count - shown) more")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// "Tomorrow", or "Friday, Dec 18".
    static func when(_ day: Day) -> String {
        if Calendar.current.isDateInTomorrow(day.date) { return String(localized: "Tomorrow") }
        return DayHeader.title(of: day)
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
/// Tapping a day opens its movements.
private struct SpendingCalendar: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let days: [DaySpend]

    /// Weeks start on Monday (2, as `Calendar` counts from Sunday).
    private let firstWeekday = 2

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
                        Button {
                            nav.sheet = .dayMovements(d.day)
                        } label: {
                            Text(verbatim: "\(d.day.day)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.primary)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(
                                    d.cents > 0 ? Color.red.opacity(0.15 + 0.7 * heat) : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(RoundedRectangle(cornerRadius: 8))
                        }
                        // Plain: in a list row, each day is its own button.
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: "\(d.day.day): \(store.book.formatMoney(cents: d.cents))"))
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }
}
