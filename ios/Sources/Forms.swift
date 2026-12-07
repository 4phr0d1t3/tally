import SwiftUI

// MARK: Movement

struct MovementForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let editing: UInt64?

    @State private var kind = MoveKind.expense
    @State private var cents: Int64 = 0
    @State private var name = ""
    @State private var category: UInt16 = 0
    @State private var from: UInt16 = 0
    @State private var to: UInt16 = 0
    @State private var date = Date.now
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool

    var body: some View {
        Form {
            Section {
                Picker("Kind", selection: $kind) {
                    Text("Expense").tag(MoveKind.expense)
                    Text("Income").tag(MoveKind.income)
                    Text("Transfer").tag(MoveKind.transfer)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                MoneyField(cents: $cents, focus: $amountFocused)
                TextField("Description", text: $name)
            }
            Section {
                if kind == .transfer {
                    WalletPicker(title: "From", selection: $from)
                    WalletPicker(title: "To", selection: $to)
                } else {
                    Picker("Category", selection: $category) {
                        ForEach(store.categories, id: \.index) { c in
                            Label {
                                Text(c.name)
                            } icon: {
                                Badge(icon: c.icon, color: store.groupColor(c.group), size: 28)
                            }
                            .tag(c.index)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    WalletPicker(title: "Wallet", selection: $from)
                }
                DatePicker("Date", selection: $date, displayedComponents: .date)
            }
            if editing != nil {
                Section {
                    Button("Delete movement", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(editing == nil ? "New movement" : "Movement")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            FormToolbar(cancel: { dismiss() }, save: save)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { amountFocused = false }
            }
        }
        .confirmationDialog("Delete this movement?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        }
        .errorAlert($error)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        from = store.wallets.first?.index ?? 0
        to = store.wallets.dropFirst().first?.index ?? from
        if let index = editing, let m = try? store.book.movementInput(index: index) {
            kind = m.kind
            cents = m.amountCents
            name = m.name
            category = m.category ?? 0
            from = m.from
            to = m.to ?? to
            date = m.date.date
        } else {
            amountFocused = true
        }
    }

    private func save() {
        let input = MovementInput(
            kind: kind, amountCents: cents, name: name,
            category: kind == .transfer ? nil : category,
            from: from, to: kind == .transfer ? to : nil,
            date: Day(date))
        error = store.run { book in
            if let index = editing {
                try book.updateMovement(index: index, input: input)
            } else {
                _ = try book.addMovement(input: input)
            }
        }
        if error == nil { dismiss() }
    }

    private func delete() {
        guard let index = editing else { return }
        error = store.run { try $0.deleteMovement(index: index) }
        if error == nil { dismiss() }
    }
}

// MARK: Wallet

struct WalletForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let editing: WalletInfo?

    @State private var name = ""
    @State private var icon: UInt8 = 1
    @State private var color: UInt8 = 6
    @State private var cents: Int64 = 0
    @State private var debt = false
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmArchive = false
    @FocusState private var amountFocused: Bool

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Badge(icon: icon, color: Look.color(color), size: 44)
                    TextField("Name", text: $name).font(.title3)
                }
            }
            if editing == nil {
                Section {
                    MoneyField(cents: $cents, focus: $amountFocused)
                    Toggle("It's a debt", isOn: $debt)
                } header: {
                    Text("Starting balance")
                } footer: {
                    Text("A credit card or a loan starts as a debt.")
                }
            }
            Section("Icon") { IconGrid(selection: $icon, color: Look.color(color)) }
            Section("Color") { ColorGrid(selection: $color) }
            if editing != nil {
                Section {
                    Button("Archive wallet", role: .destructive) { confirmArchive = true }
                } footer: {
                    Text("Its movements stay; it only leaves the lists.")
                }
            }
        }
        .navigationTitle(editing == nil ? "New wallet" : "Wallet")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            FormToolbar(cancel: { dismiss() }, save: save)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { amountFocused = false }
            }
        }
        .confirmationDialog("Archive this wallet?", isPresented: $confirmArchive, titleVisibility: .visible) {
            Button("Archive", role: .destructive, action: archive)
        }
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let w = editing {
                name = w.name
                icon = w.icon
                color = w.color
            }
        }
    }

    private func save() {
        error = store.run { book in
            if let w = editing {
                try book.updateWallet(index: w.index, name: name, icon: icon, color: color)
            } else {
                _ = try book.addWallet(name: name, icon: icon, color: color, startingCents: debt ? -cents : cents)
            }
        }
        if error == nil { dismiss() }
    }

    private func archive() {
        guard let w = editing else { return }
        error = store.run { try $0.archiveWallet(index: w.index) }
        if error == nil { dismiss() }
    }
}

// MARK: Category

struct CategoryForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let editing: CategoryInfo?

    @State private var name = ""
    @State private var group: UInt8 = 0
    @State private var icon: UInt8 = 0
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmArchive = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Badge(icon: icon, color: store.groupColor(group), size: 44)
                    TextField("Name", text: $name).font(.title3)
                }
                Picker("Type", selection: $group) {
                    ForEach(store.groups, id: \.index) { g in
                        Text(store.groupName(g.index)).tag(g.index)
                    }
                }
            }
            Section("Icon") { IconGrid(selection: $icon, color: store.groupColor(group)) }
            if let c = editing, !c.locked {
                Section {
                    Button("Archive category", role: .destructive) { confirmArchive = true }
                } footer: {
                    Text("Its movements stay; it only leaves the lists.")
                }
            }
        }
        .navigationTitle(editing == nil ? "New category" : "Category")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { FormToolbar(cancel: { dismiss() }, save: save) }
        .confirmationDialog("Archive this category?", isPresented: $confirmArchive, titleVisibility: .visible) {
            Button("Archive", role: .destructive, action: archive)
        }
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let c = editing {
                name = c.name
                group = c.group
                icon = c.icon
            }
        }
    }

    private func save() {
        error = store.run { book in
            if let c = editing {
                try book.updateCategory(index: c.index, name: name, group: group, icon: icon)
            } else {
                _ = try book.addCategory(name: name, group: group, icon: icon)
            }
        }
        if error == nil { dismiss() }
    }

    private func archive() {
        guard let c = editing else { return }
        error = store.run { try $0.archiveCategory(index: c.index) }
        if error == nil { dismiss() }
    }
}

// MARK: Type

/// A category group: the user's name for it and its color.
struct GroupForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let group: GroupInfo

    @State private var name = ""
    @State private var color: UInt8 = 0
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text(Look.groupName(group.index)))
            } footer: {
                Text("Leave it empty for the default name.")
            }
            Section("Color") { ColorGrid(selection: $color) }
        }
        .navigationTitle("Type")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { FormToolbar(cancel: { dismiss() }, save: save) }
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = group.name
            color = group.color
        }
    }

    private func save() {
        error = store.run { try $0.updateGroup(index: group.index, name: name, color: color) }
        if error == nil { dismiss() }
    }
}

// MARK: Pieces

/// Cancel on the left; save, in green, on the right.
struct FormToolbar: ToolbarContent {
    let cancel: () -> Void
    let save: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", systemImage: "xmark", action: cancel)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save", systemImage: "checkmark", action: save)
                .tint(.green)
        }
    }
}

/// An amount typed as in a cash register: digits fill from the right.
struct MoneyField: View {
    @Environment(Store.self) private var store
    @Binding var cents: Int64
    var focus: FocusState<Bool>.Binding

    var body: some View {
        let currency = store.currency
        HStack(spacing: 4) {
            if !currency.prefix.isEmpty {
                Text(currency.prefix.trimmingCharacters(in: .whitespaces))
                    .foregroundStyle(.secondary)
            }
            TextField(
                store.book.formatNumber(cents: 0),
                text: Binding(
                    get: { cents == 0 ? "" : store.book.formatNumber(cents: cents) },
                    set: { cents = typedCents(text: $0) }))
                .keyboardType(.numberPad)
                .focused(focus)
            if !currency.suffix.isEmpty {
                Text(currency.suffix.trimmingCharacters(in: .whitespaces))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.title2.weight(.semibold))
        .monospacedDigit()
    }
}

struct WalletPicker: View {
    @Environment(Store.self) private var store
    let title: LocalizedStringKey
    @Binding var selection: UInt16

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(store.wallets, id: \.index) { w in
                Text(w.name).tag(w.index)
            }
        }
    }
}

struct IconGrid: View {
    @Binding var selection: UInt8
    let color: Color

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 10) {
            // The last icon is the transfers' own.
            ForEach(0..<(Look.icons.count - 1), id: \.self) { i in
                let icon = UInt8(i)
                let selected = selection == icon
                Button {
                    selection = icon
                } label: {
                    Image(systemName: Look.icons[i])
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(selected ? Color.white : color)
                        .frame(width: 44, height: 44)
                        .background(selected ? color : color.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}

struct ColorGrid: View {
    @Binding var selection: UInt8

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 10) {
            ForEach(0..<Look.palette.count, id: \.self) { i in
                let index = UInt8(i)
                Button {
                    selection = index
                } label: {
                    Circle()
                        .fill(Look.palette[i])
                        .frame(width: 44, height: 44)
                        .overlay {
                            if selection == index {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}

extension View {
    func errorAlert(_ error: Binding<String?>) -> some View {
        alert(
            "Can't save",
            isPresented: Binding(
                get: { error.wrappedValue != nil },
                set: { if !$0 { error.wrappedValue = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}

extension BookError {
    var message: String {
        switch self {
        case .Io(let message): String(localized: "Could not save: \(message)")
        case .InvalidAmount: String(localized: "Enter an amount.")
        case .SameWallet: String(localized: "Pick two different wallets.")
        case .EmptyName: String(localized: "Enter a name.")
        case .NotFound: String(localized: "It no longer exists.")
        case .LastWallet: String(localized: "You need at least one wallet.")
        case .LockedCategory: String(localized: "This category can't be archived.")
        }
    }
}
