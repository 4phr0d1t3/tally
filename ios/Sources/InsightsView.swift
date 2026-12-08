import Charts
import SwiftUI

/// Where the money goes, for the same period as Movements: spending by type
/// (and its categories), the pace of the period, how it compares with the
/// one before, and twelve months of income and expenses.
struct InsightsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// The type whose categories show under the chart.
    @State private var openGroup: UInt8?

    var body: some View {
        NavigationStack {
            List {
                if let i = store.insights {
                    Section {
                        Summary(insights: i)
                    }
                    if !i.byGroup.isEmpty {
                        Section("Spending by type") {
                            ByGroupChart(insights: i, open: $openGroup)
                        }
                    }
                    if !i.changes.isEmpty {
                        Section("Against the period before") {
                            ForEach(i.changes.prefix(8), id: \.category) { ChangeRow(change: $0) }
                        }
                    }
                    Section("Income and expenses") {
                        MonthsChart(months: i.months)
                    }
                    Section {
                        Toggle(
                            "Count movements out of the budget",
                            isOn: Binding(
                                get: { store.insightsCountOutOfBudget },
                                set: { store.setInsightsCountOutOfBudget($0) }))
                            .tint(store.accent)
                    }
                }
            }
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

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                let dx = drag.translation.width
                guard store.canShift, abs(dx) > 80, abs(dx) > abs(drag.translation.height) * 2 else { return }
                withAnimation(.snappy) { store.shift(dx < 0 ? 1 : -1) }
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
