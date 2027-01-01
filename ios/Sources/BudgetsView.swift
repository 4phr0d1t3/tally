import SwiftUI

/// The user's budget, month by month: a card per category type with each
/// planned category as its icon in a ring that fills as it is spent (or, for
/// income, received). The pencil turns on edit mode: every category shows,
/// and a tap sets its amount, its period, and whether what is left rolls
/// over, for that period only or from it on.
struct BudgetsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        NavigationStack {
            List {
                if let view = store.budgetView {
                    if !view.lines.isEmpty || !view.sections.isEmpty {
                        Section { BudgetSummary(view: view) }
                    }
                    if store.budgetEditing {
                        ForEach(store.categoryGroups, id: \.group) { section in
                            Section {
                                if section.group != 10 {
                                    TypeAmountRow(group: section.group, view: view)
                                }
                                TileGrid(categories: section.categories.map(\.index), view: view)
                            } header: {
                                Text(store.groupName(section.group))
                            }
                        }
                    } else {
                        ForEach(view.sections, id: \.group) { section in
                            Section {
                                if let plan = section.plan {
                                    TypePlanRow(line: plan)
                                }
                                let lines = view.lines.filter { $0.group == section.group }
                                if !lines.isEmpty {
                                    TileGrid(categories: lines.map(\.category), view: view)
                                }
                            } header: {
                                SectionHeader(title: store.groupName(section.group), sum: section.sum, income: false)
                            }
                        }
                        if !view.unplannedCategories.isEmpty {
                            Section {
                                UnplannedRows(list: view.unplannedCategories)
                            } header: {
                                HStack {
                                    Text("Unplanned")
                                    Spacer()
                                    Text(view.unplanned.text).monospacedDigit()
                                }
                            } footer: {
                                Text("Spent this month where nothing is planned. Tap one to plan it.")
                            }
                        }
                        let income = view.lines.filter(\.income)
                        if !income.isEmpty || !view.unplannedIncome.isEmpty {
                            // What came in where nothing was expected goes
                            // under the rings: the total has it too.
                            Section {
                                if !income.isEmpty {
                                    TileGrid(categories: income.map(\.category), view: view)
                                }
                                UnplannedRows(list: view.unplannedIncome, income: true)
                            } header: {
                                if income.isEmpty {
                                    HStack {
                                        Text(store.groupName(10))
                                        Spacer()
                                        Text(view.income.used.text).monospacedDigit()
                                    }
                                } else {
                                    SectionHeader(title: store.groupName(10), sum: view.income, income: true)
                                }
                            }
                        }
                    }
                }
            }
            .simultaneousGesture(swipe)
            .sensoryFeedback(.selection, trigger: store.anchor) { _, _ in nav.shows(.budgets) }
            .overlay {
                if !store.budgetEditing, let view = store.budgetView, view.lines.isEmpty,
                   view.sections.isEmpty, view.unplannedCategories.isEmpty, view.unplannedIncome.isEmpty {
                    ContentUnavailableView(
                        "No budget yet",
                        systemImage: "target",
                        description: Text("Tap the pencil to plan how much to spend, or expect, by category."))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(nav.rail ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !nav.rail {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(
                            "Edit budget",
                            systemImage: store.budgetEditing ? "pencil.circle.fill" : "pencil"
                        ) {
                            withAnimation { store.budgetEditing.toggle() }
                        }
                    }
                }
            }
            .topBar { MonthCapsule().overListPadding() }
            .marksUse(of: .budgets)
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                let dx = drag.translation.width
                guard abs(dx) > 80, abs(dx) > abs(drag.translation.height) * 2 else { return }
                withAnimation(.snappy) { store.shiftBudget(dx < 0 ? 1 : -1) }
            }
    }
}

/// Previous, the month, next, in one capsule.
struct MonthCapsule: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous", -1)
            BudgetMonth().frame(maxWidth: .infinity)
            arrow("chevron.right", "Next", 1)
        }
        .frame(height: RoundButton.size)
        .glass(Capsule())
    }

    private func arrow(_ icon: String, _ label: LocalizedStringKey, _ delta: Int32) -> some View {
        Button {
            withAnimation(.snappy) { store.shiftBudget(delta) }
        } label: {
            Glyph(name: icon, size: RoundButton.size)
                .foregroundStyle(.primary)
                .frame(width: RoundButton.size + 8, height: RoundButton.size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

/// The month on screen; a tap goes back to this one.
struct BudgetMonth: View {
    @Environment(Store.self) private var store

    var body: some View {
        Button {
            withAnimation(.snappy) { store.budgetToday() }
        } label: {
            Text(store.title(of: .month, around: store.anchor))
                .font(.headline)
                .lineLimit(1)
                .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
    }
}

/// Categories with movements this month and nothing planned; a tap plans one.
private struct UnplannedRows: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let list: [CategorySpend]
    var income = false

    var body: some View {
        ForEach(list, id: \.category) { spend in
            if let c = store.category(spend.category) {
                let row = HStack(spacing: 12) {
                    Badge(icon: c.icon, color: store.groupColor(c.group))
                    Text(c.name)
                    Spacer()
                    Text(spend.spent.text).monospacedDigit()
                }
                // A plan for a category of expenses is to spend: income in
                // one (a refund...) only shows.
                if income && c.group != 10 {
                    row
                } else {
                    Button {
                        withAnimation { store.budgetEditing = true }
                        nav.sheet = .plan(.category(index: c.index))
                    } label: {
                        row
                    }
                    .tint(.primary)
                }
            }
        }
    }
}

/// Expenses spent of planned, and income received of expected.
private struct BudgetSummary: View {
    let view: BudgetView

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if view.expenses.planned.cents > 0 {
                Row(title: "Spent", sum: view.expenses, income: false)
            }
            if view.income.planned.cents > 0 {
                Row(title: "Received", sum: view.income, income: true)
                HStack {
                    Text("Left to plan").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(view.unassigned.text)
                        .monospacedDigit()
                        .foregroundStyle(view.unassigned.cents < 0 ? Color.red : Color.primary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private struct Row: View {
        let title: LocalizedStringKey
        let sum: BudgetSum
        let income: Bool

        var body: some View {
            let color = budgetColor(used: sum.used.cents, planned: sum.planned.cents, income: income)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(sum.used.text)
                        .font(.title2.bold())
                        .monospacedDigit()
                        .foregroundStyle(color)
                    Text(verbatim: "/ \(sum.planned.text)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Bar(fraction: share(sum.used.cents, of: sum.planned.cents), color: color)
            }
        }
    }
}

/// A type's name, and what is left of it (or, for income, still to come).
private struct SectionHeader: View {
    let title: String
    let sum: BudgetSum
    let income: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            LeftText(left: sum.left, income: income)
        }
    }
}

/// "$300.00 left" or "Over by $20.00" (for income, past what was expected:
/// in green).
private struct LeftText: View {
    let left: Money
    let income: Bool

    var body: some View {
        let amount = String(left.text.drop { $0 == "-" })
        if left.cents >= 0 {
            Text("\(amount) left")
                .monospacedDigit()
        } else {
            Text("Over by \(amount)")
                .monospacedDigit()
                .foregroundStyle(income ? Color.green : Color.red)
        }
    }
}

/// Categories as rings; in edit mode a tap sets the amount, otherwise it
/// shows the category's movements.
private struct TileGrid: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let categories: [UInt16]
    let view: BudgetView

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 18) {
            ForEach(categories, id: \.self) { index in
                if let c = store.category(index) {
                    let line = view.lines.first { $0.category == index }
                    Button {
                        if store.budgetEditing {
                            nav.sheet = .plan(.category(index: index))
                        } else if let line {
                            nav.sheet = .budgetMovements(line)
                        }
                    } label: {
                        Tile(category: c, line: line)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

/// A category's icon inside a ring that fills as it is used, its name, and
/// what is left (in edit mode: its amount and period).
private struct Tile: View {
    @Environment(Store.self) private var store
    let category: CategoryInfo
    let line: BudgetLine?

    var body: some View {
        let income = category.group == 10
        let color = store.groupColor(category.group)
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 6)
                if let line {
                    Circle()
                        .trim(from: 0, to: share(line.used.cents, of: line.planned.cents))
                        .stroke(
                            budgetColor(used: line.used.cents, planned: line.planned.cents, income: income, base: color),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Badge(icon: category.icon, color: color, size: 52, filled: line != nil)
            }
            .frame(width: 70, height: 70)
            Text(category.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let line {
                if store.budgetEditing {
                    Text(verbatim: "\(line.planned.text)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    LeftText(left: line.left, income: income)
                        .font(.caption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            } else {
                Text("Not planned")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// How far into the plan: the type's color (green in the summary) while
/// there is room, yellow near the end, red once overspent. For income, its
/// color all along.
func budgetColor(used: Int64, planned: Int64, income: Bool, base: Color = .green) -> Color {
    if income { return base }
    guard planned > 0 else { return used > 0 ? .red : base }
    if used > planned { return .red }
    return used * 10 >= planned * 8 ? .yellow : base
}

/// A share for drawing, not money.
private func share(_ used: Int64, of planned: Int64) -> Double {
    guard planned > 0 else { return used > 0 ? 1 : 0 }
    return min(1, Double(used) / Double(planned))
}

/// A rounded progress bar.
struct Bar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(color)
                    .frame(width: max(8, g.size.width * fraction))
            }
        }
        .frame(height: 8)
        .animation(.snappy, value: fraction)
    }
}

// MARK: A category's movements

/// The movements of a category in its budget period.
struct BudgetMovements: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let line: BudgetLine

    var body: some View {
        let days = store.book.budgetMovements(line: line)
        List {
            ForEach(days, id: \.date) { day in
                Section(DayHeader.title(of: day.date)) {
                    ForEach(day.movements, id: \.index) { MovementRow(movement: $0) }
                }
            }
        }
        .overlay {
            if days.isEmpty {
                ContentUnavailableView("No movements", systemImage: "list.bullet")
            }
        }
        .navigationTitle(store.category(line.category)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
        }
    }
}

/// The movements of one day, from the Insights calendar.
struct DayMovements: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let day: Day

    var body: some View {
        let movements = store.book.days(period: .day, anchor: day).flatMap(\.movements)
        List {
            ForEach(movements, id: \.index) { MovementRow(movement: $0) }
        }
        .overlay {
            if movements.isEmpty {
                ContentUnavailableView("No movements", systemImage: "list.bullet")
            }
        }
        .navigationTitle(DayHeader.title(of: day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
        }
    }
}

// MARK: Plan form

/// A category's, or a whole type's, amount in the budget: how much, for
/// which period, and whether what is left rolls over. Saving asks whether
/// it is for this period only or from it on.
struct PlanForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let target: PlanTarget

    @State private var cents: Int64 = 0
    @State private var period: Period = .month
    @State private var rollover = false
    @State private var planned = false
    @State private var loaded = false
    @State private var asking = false
    @State private var error: String?
    @FocusState private var focus: FormField?

    private static let periods: [(LocalizedStringKey, Period)] = [
        ("Day", .day),
        ("Week", .week),
        ("Month", .month),
        ("Year", .year),
        ("Last 7 days", .lastDays(days: 7)),
        ("Last 30 days", .lastDays(days: 30)),
    ]

    var body: some View {
        let c: CategoryInfo? = if case .category(let index) = target { store.category(index) } else { nil }
        let group: UInt8? = if case .group(let index) = target { index } else { nil }
        let income = c?.group == 10
        Form {
            Section {
                if let c {
                    HStack(spacing: 12) {
                        Badge(icon: c.icon, color: store.groupColor(c.group), size: 54)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.title3)
                            Text(income ? "Expected income" : "To spend")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let group {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(store.groupColor(group))
                            .frame(width: 54, height: 54)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.groupName(group)).font(.title3)
                            Text("For the whole type")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                MoneyField(cents: $cents, focus: $focus, large: true)
            }
            Section {
                Picker("Every", selection: $period) {
                    ForEach(Self.periods.indices, id: \.self) { i in
                        Text(Self.periods[i].0).tag(Self.periods[i].1)
                    }
                }
                .systemTint(store)
                if !income {
                    Toggle("Roll over what is left", isOn: $rollover)
                        .tint(store.accent)
                }
            }
        }
        .navigationTitle("Budget")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .formControls(
            cancel: { dismiss() },
            save: { asking = true },
            remove: planned
                ? Removal(icon: "trash", label: "Remove from budget", action: {
                    cents = 0
                    asking = true
                })
                : nil,
            keyboard: focus != nil, hideKeyboard: { focus = nil })
        .alert("Which periods?", isPresented: $asking) {
            Button("This period only") { save(onlyThisPeriod: true) }
            Button("From this period on") { save(onlyThisPeriod: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Earlier periods keep their amounts.")
        }
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let p = store.book.plan(target: target, anchor: store.anchor) {
                cents = p.amountCents
                period = p.period
                rollover = p.rollover
                planned = true
            } else {
                focus = .amount
            }
        }
    }

    private func save(onlyThisPeriod: Bool) {
        error = store.run {
            try $0.setPlan(
                target: target, period: period, amountCents: cents, rollover: rollover,
                anchor: store.anchor, onlyThisPeriod: onlyThisPeriod)
        }
        if error == nil { dismiss() }
    }
}

// MARK: Whole types

/// In edit mode, a type's own amount: set it, or see the one it has.
private struct TypeAmountRow: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let group: UInt8
    let view: BudgetView

    var body: some View {
        let plan = view.sections.first { $0.group == group }?.plan
        Button {
            nav.sheet = .plan(.group(index: group))
        } label: {
            HStack {
                Text("Whole type")
                Spacer()
                Text(plan?.planned.text ?? String(localized: "Not planned"))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .tint(.primary)
    }
}

/// A type planned as a whole: everything spent in it, against its amount.
private struct TypePlanRow: View {
    @Environment(Store.self) private var store
    let line: BudgetLine

    var body: some View {
        let color = budgetColor(
            used: line.used.cents, planned: line.planned.cents, income: false, base: store.groupColor(line.group))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Whole type").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(line.used.text).monospacedDigit().foregroundStyle(color)
                Text(verbatim: "/ \(line.planned.text)").foregroundStyle(.secondary).monospacedDigit()
            }
            Bar(fraction: share(line.used.cents, of: line.planned.cents), color: color)
        }
        .padding(.vertical, 4)
    }
}
