import SwiftUI

/// The movements of a period, by day, newest first. Tap one to edit it.
struct MovementsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.days, id: \.date) { day in
                    Section {
                        ForEach(day.movements, id: \.index) { m in
                            Button {
                                nav.sheet = .editMovement(m.index)
                            } label: {
                                MovementRow(movement: m)
                            }
                            .tint(.primary)
                        }
                    } header: {
                        DayHeader(day: day)
                    }
                }
            }
            .overlay {
                if store.days.isEmpty {
                    ContentUnavailableView(
                        "No movements",
                        systemImage: "list.bullet",
                        description: Text("Movements you add show up here."))
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .topBar { PeriodBar() }
        }
    }
}

/// Previous, the period's name (tap to pick another), next; and **+** when
/// the Duo's rail is not there to hold it. Round buttons like every other.
struct PeriodBar: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    private static let choices: [(LocalizedStringKey, Period)] = [
        ("Day", .day),
        ("Week", .week),
        ("Month", .month),
        ("Year", .year),
        ("Last 7 days", .lastDays(days: 7)),
        ("Last 30 days", .lastDays(days: 30)),
        ("All", .all),
    ]

    var body: some View {
        HStack(spacing: 12) {
            RoundButton(systemImage: "chevron.left", label: "Previous") { store.shift(-1) }
                .disabled(!store.canShift)
                .opacity(store.canShift ? 1 : 0.4)
            Spacer(minLength: 0)
            Menu {
                Picker("Period", selection: Binding(get: { store.period }, set: { store.setPeriod($0) })) {
                    ForEach(Self.choices.indices, id: \.self) { i in
                        Text(Self.choices[i].0).tag(Self.choices[i].1)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(store.periodTitle).font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(height: RoundButton.size)
                .glass(Capsule())
            }
            Spacer(minLength: 0)
            RoundButton(systemImage: "chevron.right", label: "Next") { store.shift(1) }
                .disabled(!store.canShift)
                .opacity(store.canShift ? 1 : 0.4)
            if !nav.rail {
                RoundButton(systemImage: "plus", label: "Add") { nav.sheet = .newMovement }
            }
        }
        .padding(.horizontal, 16)
        // Room under the screen's top edge.
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

extension View {
    /// A bar over the top of a scrolling page. On iOS 26 the content fades
    /// under it as under the system's bars.
    @ViewBuilder
    func topBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        let content = bar()
        if #available(iOS 26, *) {
            safeAreaBar(edge: .top) { content }
        } else {
            safeAreaInset(edge: .top) { content.background(.bar) }
        }
    }
}

struct DayHeader: View {
    let day: DayGroup

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(day.totalText)
                .foregroundStyle(day.totalCents > 0 ? Color.green : Color.secondary)
        }
    }

    /// "Today", "Yesterday" or "Monday, Nov 24".
    private var title: String {
        let date = day.date.date
        if Calendar.current.isDateInToday(date) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}

struct MovementRow: View {
    @Environment(Store.self) private var store
    let movement: Movement

    var body: some View {
        HStack(spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(movement.amountText)
                .foregroundStyle(amountColor)
                .monospacedDigit()
        }
    }

    @ViewBuilder private var badge: some View {
        if movement.kind == .transfer {
            Badge(icon: Look.transferIcon, color: Color(.systemGray))
        } else if let c = movement.category {
            Badge(icon: c.icon, color: store.groupColor(c.group))
        } else {
            Badge(icon: movement.from.icon, color: Look.color(movement.from.color))
        }
    }

    private var title: String {
        if !movement.name.isEmpty { return movement.name }
        if movement.kind == .transfer { return String(localized: "Transfer") }
        return movement.category?.name ?? ""
    }

    private var subtitle: String {
        if movement.kind == .transfer {
            return "\(movement.from.name) → \(movement.to?.name ?? "")"
        }
        if !movement.name.isEmpty, let c = movement.category {
            return "\(c.name) · \(movement.from.name)"
        }
        return movement.from.name
    }

    private var amountColor: Color {
        switch movement.kind {
        case .income: .green
        case .transfer: .secondary
        case .expense: .primary
        }
    }
}
