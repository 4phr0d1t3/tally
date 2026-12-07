import SwiftUI

/// The movements of a period, by day, newest first. Tap one to edit it.
///
/// The magnifier swaps the period for a search through every movement.
/// With the Duo's rail, the controls are a bar of round buttons; without
/// it, they go in the system's navigation bar, which shares the status
/// bar's row on wide screens.
struct MovementsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.shownDays, id: \.date) { day in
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
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if store.searching {
                    if !store.query.isEmpty && store.results.isEmpty {
                        ContentUnavailableView.search(text: store.query)
                    }
                } else if store.days.isEmpty {
                    ContentUnavailableView(
                        "No movements",
                        systemImage: "list.bullet",
                        description: Text("Movements you add show up here."))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(nav.rail ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !nav.rail && !store.searching {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Previous", systemImage: "chevron.left") { store.shift(-1) }
                            .disabled(!store.canShift)
                    }
                    ToolbarItem(placement: .principal) {
                        PeriodMenu(glass: false)
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Next", systemImage: "chevron.right") { store.shift(1) }
                            .disabled(!store.canShift)
                        Button("Search", systemImage: "magnifyingglass") { store.startSearch() }
                        Button("Add", systemImage: "plus") { nav.sheet = .newMovement }
                    }
                }
                if !nav.rail && store.searching {
                    ToolbarItem(placement: .principal) {
                        SearchField(focus: $searchFocused)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Close search", systemImage: "xmark") { store.endSearch() }
                    }
                }
            }
            .topBar {
                if nav.rail { PeriodBar(searchFocus: $searchFocused) }
            }
            .onChange(of: store.searching) { _, on in searchFocused = on }
        }
    }
}

/// The Duo's bar: previous, the period and next, as round buttons; while
/// searching, the search field (search opens and closes from the rail).
struct PeriodBar: View {
    @Environment(Store.self) private var store
    var searchFocus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 12) {
            if store.searching {
                SearchField(focus: searchFocus)
            } else {
                RoundButton(systemImage: "chevron.left", label: "Previous") { store.shift(-1) }
                    .disabled(!store.canShift)
                    .opacity(store.canShift ? 1 : 0.4)
                Spacer(minLength: 0)
                PeriodMenu(glass: true)
                Spacer(minLength: 0)
                RoundButton(systemImage: "chevron.right", label: "Next") { store.shift(1) }
                    .disabled(!store.canShift)
                    .opacity(store.canShift ? 1 : 0.4)
            }
        }
        .padding(.horizontal, 16)
        // Room under the screen's top edge.
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

/// The period's name; a tap picks another.
struct PeriodMenu: View {
    @Environment(Store.self) private var store
    /// In a capsule of its own (the system's bar draws its own).
    let glass: Bool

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
            .padding(.horizontal, glass ? 16 : 4)
            .frame(height: glass ? RoundButton.size : nil)
            .modifier(GlassIf(on: glass))
        }
    }
}

private struct GlassIf: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.glass(Capsule()) } else { content }
    }
}

/// What to look for among every movement: amount, name, category or
/// wallet.
struct SearchField: View {
    @Environment(Store.self) private var store
    var focus: FocusState<Bool>.Binding

    var body: some View {
        SearchCapsule(
            prompt: "Search movements",
            text: Binding(get: { store.query }, set: { store.setQuery($0) }),
            focus: focus)
    }
}

/// A search field in a glass capsule, as tall as the round buttons.
struct SearchCapsule: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .focused(focus)
                .submitLabel(.search)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: RoundButton.size)
        .glass(Capsule())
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
