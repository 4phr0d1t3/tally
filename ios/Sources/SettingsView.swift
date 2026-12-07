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
                    NavigationLink("Categories", value: Page.categories)
                    NavigationLink("Types", value: Page.types)
                } footer: {
                    Text(verbatim: Self.version)
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .categories: CategoriesView()
                case .types: TypesView()
                }
            }
        }
    }
}

/// The categories, in a section per type, named by it.
struct CategoriesView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        List {
            ForEach(store.categoryGroups, id: \.group) { section in
                Section(store.groupName(section.group)) {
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
                }
            }
        }
        .navigationTitle("Categories")
        .navigationBarBackButtonHidden(nav.rail)
        .toolbar { PlusItem(nav: nav, sheet: .newCategory) }
    }
}

struct TypesView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        List(store.groups, id: \.index) { g in
            Button {
                nav.sheet = .editGroup(g)
            } label: {
                HStack {
                    Text(store.groupName(g.index))
                    Spacer()
                    Circle()
                        .fill(Look.color(g.color))
                        .frame(width: 22, height: 22)
                }
            }
            .tint(.primary)
        }
        .navigationTitle("Types")
        .navigationBarBackButtonHidden(nav.rail)
    }
}
