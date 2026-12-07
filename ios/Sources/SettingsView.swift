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
    /// on the right; in a sheet on iPhone Duo the system puts them in the
    /// right column, under back. `overList` puts the search field over the
    /// list instead (pages of the main screen on the Duo, whose bar buttons
    /// would not reach the rail).
    func searchThenAdd(text: Binding<String>, overList: Bool = false, add: (() -> Void)?) -> some View {
        modifier(SearchThenAdd(text: text, overList: overList, add: add))
    }
}

private struct SearchThenAdd: ViewModifier {
    @Binding var text: String
    let overList: Bool
    let add: (() -> Void)?

    func body(content: Content) -> some View {
        if overList {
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
}
