import SwiftUI

/// Currency, categories and types.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    /// "Tally 0.1.0 (42)": the build number is the workflow's run.
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Tally \(short) (\(build))"
    }()

    /// The name of a weekday, 1 being Sunday as in `Calendar`.
    private static func day(_ weekday: Int) -> String {
        Calendar.current.standaloneWeekdaySymbols[weekday - 1].localizedCapitalized
    }

    var body: some View {
        @Bindable var nav = nav
        NavigationStack(path: $nav.settingsPath) {
            Form {
                Picker("Currency", selection: Binding(get: { store.currencyIndex }, set: { store.setCurrency($0) })) {
                    ForEach(store.currencies.indices, id: \.self) { i in
                        let c = store.currencies[i]
                        Text(verbatim: "\(c.code)  \((c.prefix + c.suffix).trimmingCharacters(in: .whitespaces))")
                            .tag(UInt8(i))
                    }
                }
                Picker("Week starts on", selection: Binding(get: { store.weekStart }, set: { store.setWeekStart($0) })) {
                    // The system's names for the days, in the user's language.
                    Text(Self.day(2)).tag(WeekStart.monday)
                    Text(Self.day(1)).tag(WeekStart.sunday)
                    Text(Self.day(7)).tag(WeekStart.saturday)
                }
                Section("App color") {
                    AccentGrid()
                }
                Section {
                    CategoryField(
                        title: "Expense",
                        selection: Binding(
                            get: { store.defaultExpense },
                            set: { store.setDefaultCategory(.expense, $0) }))
                    .fullSeparator()
                    CategoryField(
                        title: "Income",
                        selection: Binding(
                            get: { store.defaultIncome },
                            set: { store.setDefaultCategory(.income, $0) }))
                } header: {
                    Text("Default category")
                } footer: {
                    Text("New movements start with it.")
                }
                Section {
                    // Types are edited from their header in Categories.
                    NavigationLink("Categories", value: Page.categories)
                } footer: {
                    Text(verbatim: Self.version)
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .categories: CategoriesView()
                }
            }
        }
    }
}

/// The categories, in a section per type, named by it.
struct CategoriesView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    @State private var search = ""

    var body: some View {
        let sections = store.categoryGroups(matching: search)
        List {
            ForEach(sections, id: \.group) { section in
                Section {
                    ForEach(section.categories, id: \.index) { c in
                        Button {
                            nav.sheet = .editCategory(c)
                        } label: {
                            HStack(spacing: 12) {
                                Badge(icon: c.icon, color: store.groupColor(c.group))
                                Text(c.name)
                            }
                        }
                        .tint(.primary)
                    }
                } header: {
                    TypeHeader(group: section.group)
                }
            }
        }
        .overlay {
            if sections.isEmpty && !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        // On the Duo, + is in the rail.
        .searchThenAdd(text: $search, overList: nav.rail, add: nav.rail ? nil : { nav.sheet = .newCategory })
        .navigationTitle("Categories")
        .navigationBarBackButtonHidden(nav.rail)
    }
}

/// A type's name and color over its categories; a tap edits the type.
struct TypeHeader: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let group: UInt8

    var body: some View {
        Button {
            if let info = store.groups.first(where: { $0.index == group }) {
                nav.sheet = .editGroup(info)
            }
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(store.groupColor(group))
                    .frame(width: 10, height: 10)
                Text(store.groupName(group))
                Spacer()
                Image(systemName: "pencil")
                    .foregroundStyle(store.groupColor(group))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Edit type"))
    }
}

extension View {
    /// Search and **+** (if `add`) as buttons of the navigation bar, **+**
    /// on the right. On iPhone Duo they are round buttons of our own in the
    /// right column, under back (the system's search there opened into a
    /// panel over the list), and search opens a field over the list.
    /// `overList` keeps the field over the list instead, always (pages of
    /// the main screen on the Duo, whose + is in the rail).
    func searchThenAdd(text: Binding<String>, overList: Bool = false, add: (() -> Void)?) -> some View {
        modifier(SearchThenAdd(text: text, overList: overList, add: add))
    }
}

private struct SearchThenAdd: ViewModifier {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Binding var text: String
    let overList: Bool
    let add: (() -> Void)?
    @State private var searching = false
    @FocusState private var focused: Bool
    /// Off while another page is pushed over this one: the column is placed
    /// in screen coordinates.
    @State private var onTop = true

    func body(content: Content) -> some View {
        if nav.rail && !overList {
            content
                .topBar {
                    if searching {
                        SearchCapsule(prompt: "Search", text: $text, focus: $focused)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                    }
                }
                .overlay {
                    if onTop { column }
                }
                .onAppear { onTop = true }
                .onDisappear { onTop = false }
                .onChange(of: searching) { _, on in
                    focused = on
                    if !on { text = "" }
                }
        } else if overList {
            content
                .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always))
                .toolbar {
                    if let add {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Add", systemImage: "plus", action: add)
                        }
                    }
                }
        } else if #available(iOS 26, *) {
            content
                .searchable(text: $text)
                .toolbar {
                    DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
                    if let add {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Add", systemImage: "plus", action: add)
                        }
                    }
                }
        } else {
            content
                .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always))
                .toolbar {
                    if let add {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Add", systemImage: "plus", action: add)
                        }
                    }
                }
        }
    }

    /// Under the system's back button: search (blue while open) and +.
    private var column: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            VStack(spacing: 12) {
                RoundButton(
                    systemImage: "magnifyingglass", label: "Search",
                    tint: searching ? store.accent : nil
                ) {
                    withAnimation { searching.toggle() }
                }
                if let add {
                    RoundButton(systemImage: "plus", label: "Add", action: add)
                }
            }
            .offset(
                x: nav.railCenterX - frame.minX - RoundButton.size / 2,
                y: nav.railTop + RoundButton.size + 12 - frame.minY)
        }
    }
}

/// The app's color for what is chosen or on: the system's, then the
/// palette.
struct AccentGrid: View {
    @Environment(Store.self) private var store

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: IconGrid.size), spacing: 14)], spacing: 14) {
            ForEach(0...Look.palette.count, id: \.self) { i in
                let index = UInt8(i)
                Button {
                    store.setAccent(index)
                } label: {
                    Circle()
                        .fill(i == 0 ? Color.accentColor : Look.palette[i - 1])
                        .frame(width: IconGrid.size, height: IconGrid.size)
                        .overlay {
                            if store.accentIndex == index {
                                Glyph(name: "checkmark", size: IconGrid.size)
                                    .foregroundStyle(.white)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
    }
}
