import SwiftUI

/// Currency, categories and types.
struct SettingsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        NavigationStack {
            Form {
                Picker("Currency", selection: Binding(get: { store.currencyIndex }, set: { store.setCurrency($0) })) {
                    ForEach(store.currencies.indices, id: \.self) { i in
                        let c = store.currencies[i]
                        Text("\(c.code)  \((c.prefix + c.suffix).trimmingCharacters(in: .whitespaces))")
                            .tag(UInt8(i))
                    }
                }
                Section {
                    NavigationLink("Categories") { CategoriesView() }
                    NavigationLink("Types") { TypesView() }
                }
            }
            .navigationTitle("Settings")
        }
    }
}

struct CategoriesView: View {
    @Environment(Store.self) private var store

    var body: some View {
        List(store.categories, id: \.index) { c in
            HStack(spacing: 12) {
                Badge(icon: c.icon, color: Look.color(store.groupColorIndex(c.group)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name)
                    Text(store.groupName(c.group))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Categories")
    }
}

struct TypesView: View {
    @Environment(Store.self) private var store

    var body: some View {
        List(store.groups, id: \.index) { g in
            HStack {
                Text(store.groupName(g.index))
                Spacer()
                Circle()
                    .fill(Look.color(g.color))
                    .frame(width: 22, height: 22)
            }
        }
        .navigationTitle("Types")
    }
}
