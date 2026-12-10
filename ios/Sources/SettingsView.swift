import SwiftUI
import UIKit

/// Currency, categories and types.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// TestFlight only: made-up data for trying the app and screenshots.
    @AppStorage(Store.sampleKey) private var sample = false
    @State private var testBuild = false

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
                .tint(.primary)
                Picker("Week starts on", selection: Binding(get: { store.weekStart }, set: { store.setWeekStart($0) })) {
                    // The system's names for the days, in the user's language.
                    Text(Self.day(2)).tag(WeekStart.monday)
                    Text(Self.day(1)).tag(WeekStart.sunday)
                    Text(Self.day(7)).tag(WeekStart.saturday)
                }
                .tint(.primary)
                NavigationLink(value: Page.appColor) {
                    LabeledContent("App color") {
                        Circle()
                            .fill(store.accent)
                            .frame(width: 22, height: 22)
                    }
                }
                Section {
                    CategoryField(
                        title: "Expense", iconAfterName: true,
                        selection: Binding(
                            get: { store.defaultExpense },
                            set: { store.setDefaultCategory(.expense, $0) }))
                    .fullSeparator()
                    CategoryField(
                        title: "Income", iconAfterName: true,
                        selection: Binding(
                            get: { store.defaultIncome },
                            set: { store.setDefaultCategory(.income, $0) }))
                } header: {
                    Text("Default category")
                } footer: {
                    Text("New movements start with it.")
                }
                if testBuild || sample {
                    Section {
                        Toggle("Sample data", isOn: $sample)
                            .tint(store.accent)
                    } footer: {
                        Text("Made-up movements and a budget, to try the app or take screenshots. Your own data stays as it is; turn this off to go back to it.")
                    }
                }
                Section {
                    // Types are edited from their header in Categories.
                    NavigationLink("Categories", value: Page.categories)
                    NavigationLink("Reminders", value: Page.reminders)
                } footer: {
                    Text(verbatim: Self.version)
                }
            }
            .task { testBuild = await isTestBuild() }
            .navigationTitle("Settings")
            .toolbar {
                if !nav.rail {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Support Tally", systemImage: "heart.fill") { nav.sheet = .tips }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.circle)
                            .tint(Look.pink)
                    }
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .categories: CategoriesView()
                case .appColor: AccentPage()
                case .reminders: RemindersView()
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
    @FocusState private var searchFocused: Bool

    /// On the Duo the rail opens the search, the same capsule as everywhere.
    private var query: String { nav.rail ? nav.categoryQuery : search }

    var body: some View {
        let search = query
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
        .modifier(CategoriesSearch(search: $search, focused: $searchFocused))
        .navigationTitle("Categories")
        .navigationBarBackButtonHidden(nav.rail)
        .onDisappear {
            nav.categorySearching = false
            nav.categoryQuery = ""
        }
    }
}

/// Categories' search: on the Duo, the capsule over the list that the
/// rail's magnifier opens; elsewhere, the system's field with + to its right.
private struct CategoriesSearch: ViewModifier {
    @Environment(Nav.self) private var nav
    @Binding var search: String
    var focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if nav.rail {
            @Bindable var nav = nav
            content
                .topBar {
                    if nav.categorySearching {
                        SearchCapsule(prompt: "Search", text: $nav.categoryQuery, focus: focused)
                            .listEdges()
                            .padding(.vertical, 8)
                    }
                }
                .onChange(of: nav.categorySearching) { _, on in focused.wrappedValue = on }
        } else {
            content.searchThenAdd(text: $search, add: { nav.sheet = .newCategory })
        }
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
    @Environment(\.dismiss) private var dismiss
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
                // Ours, in the column under +: the system's would go first.
                .navigationBarBackButtonHidden(true)
                .topBar {
                    if searching {
                        SearchCapsule(prompt: "Search", text: $text, focus: $focused)
                            .listEdges()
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

    /// Under the system's indicators: +, search (in the app's color while
    /// open) and back.
    private var column: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            VStack(spacing: 12) {
                if let add {
                    RoundButton(systemImage: "plus", label: "Add", action: add)
                }
                RoundButton(
                    systemImage: "magnifyingglass", label: "Search",
                    tint: searching ? store.accent : nil
                ) {
                    if searching {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    withAnimation { searching.toggle() }
                }
                RoundButton(systemImage: "chevron.left", label: "Back") { dismiss() }
            }
            .offset(
                x: nav.railCenterX - frame.minX - RoundButton.size / 2,
                y: nav.railTop - frame.minY)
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
                        .fill(i == 0 ? Color(uiColor: .systemBlue) : Look.palette[i - 1])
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

/// The app's color: one of the palette, or the user's own from the
/// system's color picker (grid, spectrum, sliders, hex).
struct AccentPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        Form {
            Section {
                AccentGrid()
            }
            Section {
                ColorPicker(
                    "Your own color",
                    selection: Binding(get: { store.accent }, set: { store.setAccent($0) }),
                    supportsOpacity: false)
            }
        }
        .navigationTitle("App color")
        .navigationBarBackButtonHidden(nav.rail)
    }
}

extension View {
    /// The app's color on a system control that keeps the color it was
    /// drawn with (pickers): redrawn whenever the color changes.
    func systemTint(_ store: Store) -> some View {
        tint(store.accent).id(store.accentKey)
    }
}
