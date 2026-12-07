import SwiftUI

/// The text fields of a form, to know which one has the keyboard.
enum FormField: Hashable {
    case amount, name
}

// MARK: Movement

struct MovementForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(Nav.self) private var nav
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
    /// Picked by hand: changing the kind no longer swaps it for that kind's
    /// default.
    @State private var categoryPicked = false
    @FocusState private var focus: FormField?

    var body: some View {
        Form {
            Section {
                MoneyField(cents: $cents, focus: $focus, large: true)
                TextField("Description", text: $name)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
            }
            Section {
                KindSwitch(kind: $kind)
                    .fullSeparator()
                if kind == .transfer {
                    WalletPicker(title: "From", selection: $from)
                    WalletPicker(title: "To", selection: $to)
                } else {
                    CategoryField(
                        title: "Category",
                        selection: Binding(
                            get: { category },
                            set: { category = $0; categoryPicked = true }))
                    .fullSeparator()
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
            FormToolbar(cancel: { dismiss() }, save: save, hideKeyboard: focus == nil || nav.rail ? nil : { focus = nil })
        }
        .confirmationDialog("Delete this movement?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        }
        .errorAlert($error)
        .onAppear(perform: load)
        .onChange(of: kind) { _, new in
            if editing == nil && !categoryPicked, let c = store.book.defaultCategory(kind: new) {
                category = c
            }
        }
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
            category = store.book.defaultCategory(kind: kind) ?? 0
            focus = .amount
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
    @Environment(Nav.self) private var nav
    let editing: WalletInfo?

    @State private var name = ""
    @State private var icon: UInt8 = 1
    @State private var color: UInt8 = 6
    @State private var savings = false
    @State private var cents: Int64 = 0
    @State private var debt = false
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmArchive = false
    @FocusState private var focus: FormField?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Badge(icon: icon, color: Look.color(color), size: 44)
                    TextField("Name", text: $name)
                        .font(.title3)
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
                }
                Picker("Wallet type", selection: $savings) {
                    Text("Spending").tag(false)
                    Text("Savings").tag(true)
                }
            }
            if editing == nil {
                Section {
                    MoneyField(cents: $cents, focus: $focus)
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
            FormToolbar(cancel: { dismiss() }, save: save, hideKeyboard: focus == nil || nav.rail ? nil : { focus = nil })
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
                savings = w.savings
            }
        }
    }

    private func save() {
        error = store.run { book in
            if let w = editing {
                try book.updateWallet(index: w.index, name: name, icon: icon, color: color, savings: savings)
            } else {
                _ = try book.addWallet(
                    name: name, icon: icon, color: color, savings: savings,
                    startingCents: debt ? -cents : cents)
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
    @Environment(Nav.self) private var nav
    let editing: CategoryInfo?

    @State private var name = ""
    @State private var group: UInt8 = 0
    @State private var icon: UInt8 = 0
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmArchive = false
    @FocusState private var focus: FormField?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Badge(icon: icon, color: store.groupColor(group), size: 44)
                    TextField("Name", text: $name)
                        .font(.title3)
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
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
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            FormToolbar(cancel: { dismiss() }, save: save, hideKeyboard: focus == nil || nav.rail ? nil : { focus = nil })
        }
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
    @Environment(Nav.self) private var nav
    let group: GroupInfo

    @State private var name = ""
    @State private var color: UInt8 = 0
    @State private var loaded = false
    @State private var error: String?
    @FocusState private var focus: FormField?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text(Look.groupName(group.index)))
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
            } footer: {
                Text("Leave it empty for the default name.")
            }
            Section("Color") { ColorGrid(selection: $color) }
        }
        .navigationTitle("Type")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            FormToolbar(cancel: { dismiss() }, save: save, hideKeyboard: focus == nil || nav.rail ? nil : { focus = nil })
        }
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

/// Cancel; save, in green; and while a field has the keyboard, a button to
/// put it away next to them (on iPhone Duo it goes in the right column
/// instead, see `SheetView`).
struct FormToolbar: ToolbarContent {
    let cancel: () -> Void
    let save: () -> Void
    var hideKeyboard: (() -> Void)?

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", systemImage: "xmark", action: cancel)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save", systemImage: "checkmark", action: save)
                .tint(.green)
        }
        if let hideKeyboard {
            ToolbarItem(placement: .primaryAction) {
                Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down", action: hideKeyboard)
            }
        }
    }
}

/// An amount typed as in a cash register: each digit enters on the right
/// and the rest move left (0.00, 0.01, 0.12, 1.23... 123,456.78).
///
/// The field keeps its own text and rewrites it after every keystroke:
/// SwiftUI does not redraw a field that is being edited when its text is
/// only computed from `cents`.
struct MoneyField: View {
    @Environment(Store.self) private var store
    @Binding var cents: Int64
    var focus: FocusState<FormField?>.Binding
    /// The amount a form is about: big, symbol in the same color.
    var large = false
    @State private var text = ""

    var body: some View {
        let currency = store.currency
        // On the right, as every number in the app; the symbol stays next
        // to it. The whole row puts the keyboard on the field.
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            if !currency.prefix.isEmpty {
                Text(currency.prefix.trimmingCharacters(in: .whitespaces))
                    .foregroundStyle(large ? .primary : .secondary)
            }
            TextField(store.book.formatNumber(cents: 0), text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .fixedSize()
                .focused(focus, equals: .amount)
            if !currency.suffix.isEmpty {
                Text(currency.suffix.trimmingCharacters(in: .whitespaces))
                    .foregroundStyle(large ? .primary : .secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = .amount }
        .font(large ? .largeTitle.bold() : .title2.weight(.semibold))
        .padding(.vertical, large ? 6 : 0)
        .monospacedDigit()
        .onAppear { text = shown(cents) }
        .onChange(of: text) { _, typed in
            let value = typedCents(text: typed)
            if value != cents { cents = value }
            let tidy = shown(value)
            if tidy != typed { text = tidy }
        }
        .onChange(of: cents) { _, value in
            let tidy = shown(value)
            if tidy != text { text = tidy }
        }
    }

    /// Empty for zero, so the placeholder shows.
    private func shown(_ value: Int64) -> String {
        value == 0 ? "" : store.book.formatNumber(cents: value)
    }
}

/// Income, expense or transfer, as arrows in their colors: up and green,
/// down and red, right and blue.
///
/// Only the switch animates: its capsule slides by itself, and the form
/// changes its rows at once (both moving together stuttered).
struct KindSwitch: View {
    @Binding var kind: MoveKind
    /// What the capsule shows; it follows `kind` with an animation.
    @State private var shown: MoveKind?

    private struct Option {
        let kind: MoveKind
        let icon: String
        let color: Color
        let label: LocalizedStringKey
    }

    private static let options = [
        Option(kind: .income, icon: "arrow.up", color: .green, label: "Income"),
        Option(kind: .expense, icon: "arrow.down", color: .red, label: "Expense"),
        Option(kind: .transfer, icon: "arrow.right", color: .blue, label: "Transfer"),
    ]

    var body: some View {
        let current = shown ?? kind
        let index = Self.options.firstIndex { $0.kind == current } ?? 0
        let color = Self.options[index].color
        HStack(spacing: 0) {
            ForEach(Self.options.indices, id: \.self) { i in
                let option = Self.options[i]
                let on = current == option.kind
                Button {
                    withAnimation(.snappy(duration: 0.25)) { shown = option.kind }
                    var now = Transaction()
                    now.disablesAnimations = true
                    withTransaction(now) { kind = option.kind }
                } label: {
                    Glyph(name: option.icon, size: 36)
                        .foregroundStyle(on ? Color.white : option.color)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(option.label))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(alignment: .leading) {
            GeometryReader { g in
                let width = g.size.width / CGFloat(Self.options.count)
                Capsule()
                    .fill(color)
                    .frame(width: width)
                    .offset(x: width * CGFloat(index))
            }
        }
        .padding(3)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .padding(.vertical, 4)
        .onChange(of: kind) { _, new in shown = new }
    }
}

extension View {
    /// The line under this row starts where the row does, as under the
    /// rows that are only text (a row with an icon starts it at its text).
    func fullSeparator() -> some View {
        alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
    }
}

/// A row that shows a category and opens `CategoryChoice` to pick another.
struct CategoryField: View {
    @Environment(Store.self) private var store
    let title: LocalizedStringKey
    @Binding var selection: UInt16

    var body: some View {
        NavigationLink {
            CategoryChoice(title: title, selection: $selection)
        } label: {
            LabeledContent(title) {
                if let c = store.categories.first(where: { $0.index == selection }) {
                    HStack(spacing: 8) {
                        Badge(icon: c.icon, color: store.groupColor(c.group), size: 28)
                        Text(c.name)
                    }
                }
            }
        }
    }
}

/// The categories by type, with a search field; a tap picks one and goes
/// back.
struct CategoryChoice: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    @Binding var selection: UInt16
    @State private var search = ""

    var body: some View {
        let sections = store.categoryGroups(matching: search)
        List {
            ForEach(sections, id: \.group) { section in
                Section(store.groupName(section.group)) {
                    ForEach(section.categories, id: \.index) { c in
                        Button {
                            selection = c.index
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Badge(icon: c.icon, color: store.groupColor(c.group))
                                Text(c.name)
                                Spacer()
                                if c.index == selection {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
        }
        .overlay {
            if sections.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .searchable(text: $search)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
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
    static let size: CGFloat = 44

    @Binding var selection: UInt8
    let color: Color

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.size), spacing: 14)], spacing: 14) {
            // The last icon is the transfers' own.
            ForEach(0..<(Look.icons.count - 1), id: \.self) { i in
                let icon = UInt8(i)
                Button {
                    selection = icon
                } label: {
                    Badge(icon: icon, color: color, size: Self.size, filled: selection == icon)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
    }
}

struct ColorGrid: View {
    @Binding var selection: UInt8

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: IconGrid.size), spacing: 14)], spacing: 14) {
            ForEach(0..<Look.palette.count, id: \.self) { i in
                let index = UInt8(i)
                Button {
                    selection = index
                } label: {
                    Circle()
                        .fill(Look.palette[i])
                        .frame(width: IconGrid.size, height: IconGrid.size)
                        .overlay {
                            if selection == index {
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
