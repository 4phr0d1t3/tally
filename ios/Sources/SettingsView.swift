import SwiftUI
import UIKit

/// Settings, in groups as the iPhone's: general, movements, organization,
/// appearance, and privacy and data.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// The lock was turned on, but the iPhone has no passcode.
    @State private var noPasscode = false

    /// "Tally 0.1.0 (42)": the build number is the workflow's run.
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Tally \(short) (\(build))"
    }()

    var body: some View {
        @Bindable var nav = nav
        NavigationStack(path: $nav.settingsPath) {
            Form {
                Section("General") {
                    Picker(selection: Binding(get: { store.currencyIndex }, set: { store.setCurrency($0) })) {
                        ForEach(store.currencies.indices, id: \.self) { i in
                            let c = store.currencies[i]
                            Text(verbatim: "\(c.code)  \((c.prefix + c.suffix).trimmingCharacters(in: .whitespaces))")
                                .tag(UInt8(i))
                        }
                    } label: {
                        SettingsLabel("Currency", symbol: "banknote")
                    }
                    .tint(.primary)
                }
                Section("Movements") {
                    NavigationLink(value: Page.defaults) {
                        SettingsLabel("Defaults", symbol: "slider.horizontal.3")
                    }
                    NavigationLink(value: Page.recurring) {
                        LabeledContent {
                            if !store.recurring.isEmpty {
                                Text(verbatim: "\(store.recurring.count)")
                            }
                        } label: {
                            SettingsLabel("Recurring", symbol: "repeat")
                        }
                    }
                    NavigationLink(value: Page.reminders) {
                        SettingsLabel("Reminders", symbol: "bell")
                    }
                }
                Section("Organization") {
                    // Types are edited from their header in Categories.
                    NavigationLink(value: Page.categories) {
                        SettingsLabel("Categories and types", symbol: "tag")
                    }
                }
                Section("Appearance") {
                    NavigationLink(value: Page.appColor) {
                        LabeledContent {
                            Circle()
                                .fill(store.accent)
                                .frame(width: 22, height: 22)
                        } label: {
                            SettingsLabel("App color", symbol: "paintbrush")
                        }
                    }
                    NavigationLink(value: Page.colors) {
                        LabeledContent {
                            HStack(spacing: -6) {
                                ForEach(store.colors.prefix(5), id: \.index) { c in
                                    Circle()
                                        .fill(Color(hex: c.rgb))
                                        .frame(width: 22, height: 22)
                                        .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2))
                                }
                            }
                        } label: {
                            SettingsLabel("Colors", symbol: "paintpalette")
                        }
                    }
                }
                Section {
                    Toggle(
                        isOn: Binding(
                            get: { store.locked },
                            set: { on in
                                if on && !LockCover.available {
                                    noPasscode = true
                                } else {
                                    store.setLocked(on)
                                }
                            })
                    ) {
                        SettingsLabel(LockCover.title, symbol: "lock")
                    }
                    .tint(store.accent)
                    NavigationLink(value: Page.data) {
                        SettingsLabel("Backup and export", symbol: "externaldrive")
                    }
                } header: {
                    Text("Privacy and data")
                } footer: {
                    Text(verbatim: Self.version)
                }
            }
            .alert("Set a passcode first", isPresented: $noPasscode) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Tally uses your iPhone's Face ID, Touch ID or passcode. Turn on a passcode in the iPhone's Settings.")
            }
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
                case .defaults: DefaultsPage()
                case .categories: CategoriesView()
                case .appColor: AccentPage()
                case .colors: ColorsPage()
                case .reminders: RemindersView()
                case .recurring: RecurringView()
                case .data: DataPage()
                }
            }
        }
    }
}

/// A row's name after its icon, as in Backup and export: the outline
/// symbol in the app's color.
private struct SettingsLabel: View {
    @Environment(Store.self) private var store
    let title: LocalizedStringKey
    let symbol: String

    init(_ title: LocalizedStringKey, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(store.accent)
        }
    }
}

/// The category and wallet new movements start with, and where balance
/// adjustments start.
struct DefaultsPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// Whose defaults show: expenses', income's or transfers'.
    @State private var kind = MoveKind.expense

    var body: some View {
        Form {
            Section {
                // One kind at a time, with the icons of the movement form:
                // its category and wallet below, or a transfer's wallets.
                IconSwitch(kind: $kind)
                if kind == .transfer {
                    WalletField(
                        title: "From", iconAfterName: true,
                        selection: Binding(
                            get: { store.defaultTransferWallet },
                            set: { store.setDefaultWallet(.transfer, $0) }))
                    .fullSeparator()
                    WalletField(
                        title: "To", iconAfterName: true,
                        selection: Binding(
                            get: { store.defaultTransferTo },
                            set: { store.setDefaultTransferTo($0) }))
                } else {
                    CategoryField(
                        title: "Category", iconAfterName: true,
                        selection: Binding(
                            get: { kind == .income ? store.defaultIncome : store.defaultExpense },
                            set: { store.setDefaultCategory(kind, $0) }))
                    .fullSeparator()
                    WalletField(
                        title: "Wallet", iconAfterName: true,
                        selection: Binding(
                            get: { kind == .income ? store.defaultIncomeWallet : store.defaultExpenseWallet },
                            set: { store.setDefaultWallet(kind, $0) }))
                }
            } footer: {
                Text("New movements start with them.")
            }
            Section {
                Toggle(
                    "Balance adjustments out of the budget",
                    isOn: Binding(get: { store.adjustmentsOutOfBudget }, set: { store.setAdjustmentsOutOfBudget($0) }))
                    .tint(store.accent)
            } footer: {
                Text("A balance adjustment is the movement saved when you change a wallet's balance.")
            }
        }
        .navigationTitle("Defaults")
        .navigationBarBackButtonHidden(nav.rail)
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
        .toolbar {
            if !nav.rail && !store.archivedCategories.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { ArchivedButton(sheet: .archivedCategories) }
            }
        }
        .onDisappear {
            nav.categorySearching = false
            nav.categoryQuery = ""
        }
    }
}

/// The archived categories, faded; a tap asks, then brings one back to
/// its type. Closes itself when none are left.
struct ArchivedCategories: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var unarchiving: CategoryInfo?

    var body: some View {
        List {
            ForEach(store.archivedCategories, id: \.index) { c in
                Button {
                    unarchiving = c
                } label: {
                    HStack(spacing: 12) {
                        Badge(icon: c.icon, color: store.groupColor(c.group))
                        Text(c.name)
                    }
                    .opacity(0.6)
                }
                .tint(.primary)
            }
        }
        .confirmationDialog(
            Text(verbatim: unarchiving?.name ?? ""),
            isPresented: Binding(get: { unarchiving != nil }, set: { if !$0 { unarchiving = nil } }),
            titleVisibility: .visible, presenting: unarchiving
        ) { c in
            Button("Unarchive") {
                _ = store.run { try $0.unarchiveCategory(index: c.index) }
            }
        }
        .onChange(of: store.archivedCategories.isEmpty) { _, empty in
            if empty { dismiss() }
        }
        .navigationTitle("Archived")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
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
    /// Search under the title and **+** (if `add`) on the right of the
    /// navigation bar. On iPhone Duo they are round buttons of our own in the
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
        } else {
            // The field always under the title: on iOS 26 the search as a
            // button of the bar left these pages without their bar in sheets.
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
    @Environment(Nav.self) private var nav
    @State private var adding = false

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: IconGrid.size), spacing: 14)], spacing: 14) {
            // The system's blue, then the user's colors (stored from 1).
            swatch(Color(uiColor: .systemBlue), accent: 0)
            ForEach(store.colors, id: \.index) { c in
                swatch(Color(hex: c.rgb), accent: c.index + 1)
            }
            AddSwatch { adding = true }
        }
        .padding(.vertical, 8)
        .sheet(isPresented: $adding) {
            NavigationStack {
                ColorSheet(index: nil) { store.setAccent($0 + 1) }
            }
            .environment(store)
            .environment(nav)
            .tint(store.accent)
        }
    }

    private func swatch(_ color: Color, accent: UInt8) -> some View {
        Button {
            store.setAccent(accent)
        } label: {
            Circle()
                .fill(color)
                .frame(width: IconGrid.size, height: IconGrid.size)
                .overlay {
                    if store.accentIndex == accent {
                        Glyph(name: "checkmark", size: IconGrid.size)
                            .foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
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
