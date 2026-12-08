import SwiftUI

/// One budget at a time in its period: what is spent of the total and of
/// each limit. The capsule on top picks another budget and moves between
/// periods, as does swiping sideways.
struct BudgetsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        NavigationStack {
            List {
                if let p = store.budgetProgress {
                    Section {
                        BudgetTotal(progress: p)
                    }
                    if !p.lines.isEmpty {
                        Section("Limits") {
                            ForEach(p.lines.indices, id: \.self) { i in
                                LimitRow(line: p.lines[i])
                            }
                        }
                    }
                }
            }
            .simultaneousGesture(swipe)
            .sensoryFeedback(.selection, trigger: store.budgetAnchor)
            .overlay {
                if store.budgets.isEmpty {
                    ContentUnavailableView(
                        "No budgets",
                        systemImage: "target",
                        description: Text("Plan how much to spend in a period, in total or by category."))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(nav.rail ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !nav.rail {
                    if store.budget != nil {
                        ToolbarItemGroup(placement: .principal) {
                            Button("Previous", systemImage: "chevron.left") { store.shiftBudget(-1) }
                            BudgetMenu()
                            Button("Next", systemImage: "chevron.right") { store.shiftBudget(1) }
                        }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if let budget = store.budget {
                            Button("Edit budget", systemImage: "pencil") { nav.sheet = .editBudget(budget) }
                        }
                        Button("Add", systemImage: "plus") { nav.sheet = .newBudget }
                    }
                }
            }
            .topBar {
                if nav.rail && store.budget != nil {
                    BudgetCapsule()
                        .listEdges()
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                }
            }
        }
    }

    /// As in Movements: the next period to the left, the previous to the
    /// right.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                let dx = drag.translation.width
                guard store.budget != nil, abs(dx) > 80, abs(dx) > abs(drag.translation.height) * 2 else { return }
                withAnimation(.snappy) { store.shiftBudget(dx < 0 ? 1 : -1) }
            }
    }
}

/// Previous, the budget (a tap picks another) with its period, and next.
struct BudgetCapsule: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous", -1)
            BudgetMenu()
                .frame(maxWidth: .infinity)
            arrow("chevron.right", "Next", 1)
        }
        .frame(height: RoundButton.size + 8)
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

/// The budget's name over its period; a tap picks another budget.
struct BudgetMenu: View {
    @Environment(Store.self) private var store

    var body: some View {
        Menu {
            Picker("Budget", selection: Binding(get: { store.budgetIndex ?? 0 }, set: { store.selectBudget($0) })) {
                ForEach(store.budgets, id: \.index) { b in
                    Text(b.name).tag(b.index)
                }
            }
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(store.budget?.name ?? "").font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                if let budget = store.budget {
                    Text(store.title(of: budget.period, around: store.budgetAnchor))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 4)
        }
        .tint(.primary)
    }
}

/// How far into the budget: green while there is room, yellow near the end,
/// red once overspent.
func budgetColor(spent: Int64, planned: Int64) -> Color {
    guard planned > 0 else { return spent > 0 ? .red : .green }
    if spent > planned { return .red }
    return spent * 10 >= planned * 8 ? .yellow : .green
}

/// Spent out of the total, and what is left.
struct BudgetTotal: View {
    let progress: BudgetProgress

    var body: some View {
        let total = progress.total
        let color = budgetColor(spent: total.spent.cents, planned: total.planned.cents)
        VStack(alignment: .leading, spacing: 10) {
            Text("Spent")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Spacer()
                Text(total.spent.text)
                    .font(.largeTitle.bold())
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(color)
                Text(verbatim: "/ \(total.planned.text)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Bar(fraction: fraction(total), color: color)
            HStack {
                if total.left.cents >= 0 {
                    Text("Left")
                    Spacer()
                    Text(total.left.text).monospacedDigit()
                } else {
                    Text("Over by")
                    Spacer()
                    Text(verbatim: String(total.left.text.drop { $0 == "-" }))
                        .monospacedDigit()
                        .foregroundStyle(.red)
                }
            }
            .font(.subheadline)
            if progress.carried.cents > 0 {
                Text("Includes \(progress.carried.text) left from the period before.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}

/// A limit's category or type, how much of it is spent, and the bar.
struct LimitRow: View {
    @Environment(Store.self) private var store
    let line: BudgetLine

    var body: some View {
        let color = budgetColor(spent: line.spent.cents, planned: line.planned.cents)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                LimitLabel(target: line.target)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(line.spent.text)
                        .foregroundStyle(color)
                        .monospacedDigit()
                    Text(verbatim: "/ \(line.planned.text)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Bar(fraction: fraction(line), color: color)
        }
        .padding(.vertical, 4)
    }
}

/// What a limit is for: a category's badge and name, or a type's color and
/// name.
struct LimitLabel: View {
    @Environment(Store.self) private var store
    let target: LimitTarget?

    var body: some View {
        switch target {
        case .category(let index):
            if let c = store.category(index) {
                HStack(spacing: 12) {
                    Badge(icon: c.icon, color: store.groupColor(c.group))
                    Text(c.name)
                }
            }
        case .group(let index):
            HStack(spacing: 12) {
                Circle()
                    .fill(store.groupColor(index))
                    .frame(width: 14, height: 14)
                    .frame(width: 40, height: 40)
                Text(store.groupName(index))
            }
        case nil:
            Text("Total")
        }
    }
}

private func fraction(_ line: BudgetLine) -> Double {
    guard line.planned.cents > 0 else { return line.spent.cents > 0 ? 1 : 0 }
    // A share for drawing, not money.
    return min(1, Double(line.spent.cents) / Double(line.planned.cents))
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

// MARK: Form

/// A budget: name, amount, period, whether what is left rolls over, and
/// limits for types or categories within the total.
struct BudgetForm: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    let editing: BudgetInfo?

    @State private var name = ""
    @State private var cents: Int64 = 0
    @State private var period: Period = .month
    @State private var rollover = false
    @State private var limits: [BudgetLimit] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmArchive = false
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
        Form {
            Section {
                MoneyField(cents: $cents, focus: $focus, large: true)
                TextField("Name", text: $name)
                    .limit($name, bytes: Limits.movementName)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
            }
            Section {
                Picker("Period", selection: $period) {
                    ForEach(Self.periods.indices, id: \.self) { i in
                        Text(Self.periods[i].0).tag(Self.periods[i].1)
                    }
                }
                .systemTint(store)
                Toggle("Roll over what is left", isOn: $rollover)
                    .tint(store.accent)
            }
            Section {
                ForEach(limits.indices, id: \.self) { i in
                    HStack(spacing: 12) {
                        LimitLabel(target: limits[i].target)
                        MoneyField(
                            cents: Binding(get: { limits[i].amountCents }, set: { limits[i].amountCents = $0 }),
                            focus: $focus, field: .limit(i))
                    }
                }
                .onDelete { limits.remove(atOffsets: $0) }
                AddLimitMenu(limits: $limits)
            } header: {
                Text("Limits")
            } footer: {
                Text("Parts of the total set aside for a type or a category. Swipe one to remove it.")
            }
            if editing != nil && !nav.rail {
                Section {
                    Button("Archive budget", role: .destructive) { confirmArchive = true }
                }
            }
        }
        .navigationTitle(editing == nil ? "New budget" : "Budget")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .formControls(
            cancel: { dismiss() }, save: save,
            remove: editing == nil
                ? nil : Removal(icon: "archivebox", label: "Archive budget", action: { confirmArchive = true }),
            keyboard: focus != nil, hideKeyboard: { focus = nil })
        .alert("Archive this budget?", isPresented: $confirmArchive) {
            Button("Cancel", role: .cancel) {}
            Button("Archive", role: .destructive, action: archive)
        }
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let b = editing {
                name = b.name
                cents = b.amountCents
                period = b.period
                rollover = b.rollover
                limits = b.limits
            } else {
                focus = .amount
            }
        }
    }

    private func save() {
        let input = BudgetInput(name: name, amountCents: cents, period: period, rollover: rollover, limits: limits)
        var created: UInt16?
        error = store.run { book in
            if let b = editing {
                try book.updateBudget(index: b.index, input: input)
            } else {
                created = try book.addBudget(input: input)
            }
        }
        guard error == nil else { return }
        if let created { store.showBudget(created) }
        dismiss()
    }

    private func archive() {
        guard let b = editing else { return }
        error = store.run { try $0.archiveBudget(index: b.index) }
        if error == nil { dismiss() }
    }
}

/// Adds a limit for a type or for a category not limited yet.
struct AddLimitMenu: View {
    @Environment(Store.self) private var store
    @Binding var limits: [BudgetLimit]

    var body: some View {
        Menu {
            Menu("Type") {
                ForEach(store.categoryGroups, id: \.group) { section in
                    let target = LimitTarget.group(index: section.group)
                    Button(store.groupName(section.group)) { add(target) }
                        .disabled(taken(target))
                }
            }
            ForEach(store.categoryGroups, id: \.group) { section in
                Menu(store.groupName(section.group)) {
                    ForEach(section.categories, id: \.index) { c in
                        let target = LimitTarget.category(index: c.index)
                        Button(c.name) { add(target) }
                            .disabled(taken(target))
                    }
                }
            }
        } label: {
            Label("Add limit", systemImage: "plus")
        }
        .tint(store.accent)
    }

    private func taken(_ target: LimitTarget) -> Bool {
        limits.contains { $0.target == target }
    }

    private func add(_ target: LimitTarget) {
        limits.append(BudgetLimit(target: target, amountCents: 0))
    }
}
