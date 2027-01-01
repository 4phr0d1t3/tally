import SwiftUI
import UIKit

/// The movements of a period, by day, newest first. Tap one to edit it;
/// swipe sideways to go to the next or the previous period.
///
/// The magnifier searches every movement, the filter button keeps only some.
/// The period is a capsule over the list. With the Duo's rail, search and
/// filters are in the rail; without it, in the system's navigation bar (its
/// middle is too narrow for the period: iOS hid all but the first arrow).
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
            .simultaneousGesture(swipe)
            .sensoryFeedback(.selection, trigger: store.anchor) { _, _ in nav.shows(.movements) }
            .overlay {
                if store.shownDays.isEmpty {
                    if store.searching && !store.query.isEmpty {
                        ContentUnavailableView.search(text: store.query)
                    } else if !store.filter.isEmpty {
                        ContentUnavailableView(
                            "No movements",
                            systemImage: "line.3.horizontal.decrease",
                            description: Text("None match the filters."))
                    } else {
                        ContentUnavailableView(
                            "No movements",
                            systemImage: "list.bullet",
                            description: Text("Movements you add show up here."))
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(nav.rail ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !nav.rail && !store.searching {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Search", systemImage: "magnifyingglass") { store.startSearch() }
                        FilterToolbarButton()
                        Button("Add", systemImage: "plus") { nav.sheet = .newMovement }
                    }
                }
                if !nav.rail && store.searching {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        FilterToolbarButton()
                        Button("Close search", systemImage: "xmark") { closeMovementSearch(store) }
                    }
                }
            }
            .topBar { PeriodBar(searchFocus: $searchFocused) }
            .marksUse(of: .movements)
            .onChange(of: store.searching) { _, on in searchFocused = on }
        }
    }

    /// Sideways and mostly flat, far enough: the next period to the left,
    /// the previous one to the right, as pages turn.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                let dx = drag.translation.width
                let dy = drag.translation.height
                guard !store.searching, store.canShift, abs(dx) > 80, abs(dx) > abs(dy) * 2 else { return }
                withAnimation(.snappy) { store.shift(dx < 0 ? 1 : -1) }
            }
    }
}

/// Closes the search, the keyboard going down with it.
@MainActor
func closeMovementSearch(_ store: Store) {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    withAnimation { store.endSearch() }
}

/// The filter button of the navigation bar; filled while filters are on.
struct FilterToolbarButton: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        Button(
            "Filters",
            systemImage: store.filter.isEmpty
                ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"
        ) {
            nav.sheet = .filters
        }
    }
}

/// The Duo's bar: the period between previous and next, in one capsule;
/// while searching, the search field (search opens and closes from the
/// rail).
struct PeriodBar: View {
    @Environment(Store.self) private var store
    var searchFocus: FocusState<Bool>.Binding

    var body: some View {
        Group {
            if store.searching {
                SearchField(focus: searchFocus)
            } else {
                PeriodCapsule()
            }
        }
        .overListPadding()
    }
}

/// Previous, the period's name (a tap picks another) and next, in one glass
/// capsule as tall as the round buttons.
struct PeriodCapsule: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous", -1)
            PeriodMenu()
                .frame(maxWidth: .infinity)
            arrow("chevron.right", "Next", 1)
        }
        .frame(height: RoundButton.size)
        .glass(Capsule())
    }

    private func arrow(_ icon: String, _ label: LocalizedStringKey, _ delta: Int32) -> some View {
        Button {
            withAnimation(.snappy) { store.shift(delta) }
        } label: {
            Glyph(name: icon, size: RoundButton.size)
                .foregroundStyle(.primary)
                .frame(width: RoundButton.size + 8, height: RoundButton.size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!store.canShift)
        .opacity(store.canShift ? 1 : 0.35)
        .accessibilityLabel(Text(label))
    }
}

/// The period's name; a tap picks another.
struct PeriodMenu: View {
    @Environment(Store.self) private var store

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
            .padding(.horizontal, 4)
        }
        // A menu's label takes the app's color otherwise; white like the
        // arrows.
        .tint(.primary)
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

/// A search field in a glass capsule, as tall as the round buttons, with a
/// button that clears it.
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
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear"))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, minHeight: RoundButton.size)
        .glass(Capsule())
    }
}

extension View {
    /// The same side margins as a list's rows: 20 points from the screen,
    /// or none where the safe area is already wider (the Duo's column), so
    /// a bar over a list lines up with it.
    func listEdges() -> some View {
        modifier(ListEdges())
    }

    /// A capsule over a page's list: room under the screen's top edge on
    /// the Duo, where the page has no navigation bar; less under the bar
    /// elsewhere.
    func overListPadding() -> some View {
        modifier(OverListPadding())
    }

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

    private var title: String { Self.title(of: day.date) }

    /// "Today", "Yesterday" or "Monday, Nov 24".
    static func title(of day: Day) -> String {
        let date = day.date
        if Calendar.current.isDateInToday(date) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}

struct MovementRow: View {
    @Environment(Store.self) private var store
    let movement: Movement
    /// In place of the category and wallet: how a repeating movement
    /// repeats, and when next.
    var detail: String?
    /// A repeating movement that notifies each time.
    var notifies = false

    var body: some View {
        HStack(spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(of: movement)).lineLimit(1)
                Text(detail ?? subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(detail == nil ? 1 : 2)
            }
            Spacer()
            if detail == nil && movement.recurring != nil {
                Image(systemName: "repeat")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Repeats"))
            }
            if notifies {
                Image(systemName: "bell.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Notify me"))
            }
            if movement.outOfBudget {
                Image(systemName: "nosign")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Out of the budget"))
            }
            Text(movement.amountText)
                .foregroundStyle(amountColor)
                .monospacedDigit()
        }
    }

    @ViewBuilder private var badge: some View {
        if movement.startingBalance {
            Badge(icon: movement.from.icon, color: store.color(movement.from.color))
        } else if movement.kind == .transfer {
            Badge(icon: Look.transferIcon, color: Color(.systemGray))
        } else if let c = movement.category {
            Badge(icon: c.icon, color: store.groupColor(c.group))
        } else {
            Badge(icon: movement.from.icon, color: store.color(movement.from.color))
        }
    }

    /// Its name; without one, its category (or "Transfer").
    static func title(of movement: Movement) -> String {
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

private struct ListEdges: ViewModifier {
    @Environment(Nav.self) private var nav
    @Environment(\.besideAnother) private var besideAnother

    func body(content: Content) -> some View {
        content
            .padding(.leading, nav.railOnLeft ? 0 : 20)
            .padding(.trailing, nav.rail && !nav.railOnLeft && !besideAnother ? 0 : 20)
    }
}

private struct OverListPadding: ViewModifier {
    @Environment(Nav.self) private var nav

    func body(content: Content) -> some View {
        content
            .listEdges()
            .padding(.top, nav.rail ? 16 : 4)
            .padding(.bottom, 8)
    }
}
