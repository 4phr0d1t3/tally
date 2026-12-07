import SwiftUI
import UIKit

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
                IconSwitch(kind: $kind)
                if kind == .transfer {
                    WalletField(title: "From", selection: $from)
                        .fullSeparator()
                    WalletField(title: "To", selection: $to)
                        .fullSeparator()
                } else {
                    CategoryField(
                        title: "Category",
                        selection: Binding(
                            get: { category },
                            set: { category = $0; categoryPicked = true }))
                    .fullSeparator()
                    WalletField(title: "Wallet", selection: $from)
                        .fullSeparator()
                }
                DatePicker("Date", selection: $date, displayedComponents: .date)
            }
            if editing != nil && !nav.rail {
                Section {
                    Button("Delete movement", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(editing == nil ? "New movement" : "Movement")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .formControls(
            cancel: { dismiss() }, save: save, remove: editing == nil ? nil : Removal(icon: "trash", label: "Delete movement", action: { confirmDelete = true }),
            keyboard: focus != nil, hideKeyboard: { focus = nil })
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
    /// Told the index of a wallet just created.
    var onCreate: ((UInt16) -> Void)?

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
                IconSwitch(selection: $savings, options: [
                    .init(value: false, icon: "cart.fill", color: .blue, label: "Spending"),
                    .init(value: true, icon: "banknote.fill", color: .green, label: "Savings"),
                ])
            }
            if editing == nil {
                Section {
                    IconSwitch(selection: $debt, options: [
                        .init(value: false, icon: "plus", color: .green, label: "In your favor"),
                        .init(value: true, icon: "minus", color: .red, label: "Debt"),
                    ])
                    MoneyField(cents: $cents, focus: $focus)
                } header: {
                    Text("Starting balance")
                } footer: {
                    Text("A credit card or a loan starts as a debt.")
                }
            }
            Section("Icon") { IconGrid(selection: $icon, color: Look.color(color)) }
            Section("Color") { ColorGrid(selection: $color) }
            if editing != nil && !nav.rail {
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
        .formControls(
            cancel: { dismiss() }, save: save, remove: editing == nil ? nil : Removal(icon: "archivebox", label: "Archive wallet", action: { confirmArchive = true }),
            keyboard: focus != nil, hideKeyboard: { focus = nil })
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
        var created: UInt16?
        error = store.run { book in
            if let w = editing {
                try book.updateWallet(index: w.index, name: name, icon: icon, color: color, savings: savings)
            } else {
                created = try book.addWallet(
                    name: name, icon: icon, color: color, savings: savings,
                    startingCents: debt ? -cents : cents)
            }
        }
        guard error == nil else { return }
        if let created { onCreate?(created) }
        dismiss()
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
    /// Told the index of a category just created.
    var onCreate: ((UInt16) -> Void)?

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
            if let c = editing, !c.locked, !nav.rail {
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
        .formControls(
            cancel: { dismiss() }, save: save, remove: (editing?.locked ?? true) ? nil : Removal(icon: "archivebox", label: "Archive category", action: { confirmArchive = true }),
            keyboard: focus != nil, hideKeyboard: { focus = nil })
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
        var created: UInt16?
        error = store.run { book in
            if let c = editing {
                try book.updateCategory(index: c.index, name: name, group: group, icon: icon)
            } else {
                created = try book.addCategory(name: name, group: group, icon: icon)
            }
        }
        guard error == nil else { return }
        if let created { onCreate?(created) }
        dismiss()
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
        .formControls(
            cancel: { dismiss() }, save: save, remove: nil,
            keyboard: focus != nil, hideKeyboard: { focus = nil })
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
/// put it away next to them. Not on iPhone Duo: see `FormControls`.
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
        .fullSeparator()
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

/// A choice between a few options shown as icons in their colors; the
/// chosen one fills with its color. Only the switch animates: its capsule
/// slides by itself while the form changes at once (both moving together
/// stuttered).
struct IconSwitch<Value: Hashable>: View {
    struct Option {
        let value: Value
        let icon: String
        let color: Color
        let label: LocalizedStringKey
    }

    @Binding var selection: Value
    let options: [Option]
    /// What the capsule shows; it follows `selection` with an animation.
    @State private var shown: Value?

    var body: some View {
        let current = shown ?? selection
        let index = options.firstIndex { $0.value == current } ?? 0
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let on = current == option.value
                Button {
                    withAnimation(.snappy(duration: 0.25)) { shown = option.value }
                    var now = Transaction()
                    now.disablesAnimations = true
                    withTransaction(now) { selection = option.value }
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
                let width = g.size.width / CGFloat(max(options.count, 1))
                Capsule()
                    .fill(options[index].color)
                    .frame(width: width)
                    .offset(x: width * CGFloat(index))
            }
        }
        .padding(3)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .padding(.vertical, 4)
        .fullSeparator()
        .onChange(of: selection) { _, new in shown = new }
    }
}

extension IconSwitch where Value == MoveKind {
    /// Income, expense or transfer: up and green, down and red, right and
    /// blue.
    init(kind: Binding<MoveKind>) {
        self.init(selection: kind, options: [
            Option(value: .income, icon: "arrow.up", color: .green, label: "Income"),
            Option(value: .expense, icon: "arrow.down", color: .red, label: "Expense"),
            Option(value: .transfer, icon: "arrow.right", color: .blue, label: "Transfer"),
        ])
    }
}

extension View {
    /// The line under this row starts where the row does, as under the
    /// rows that are only text (a row with an icon starts it at its text).
    func fullSeparator() -> some View {
        alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
    }
}

/// Removing what a form edits: delete a movement, archive a wallet...
struct Removal {
    let icon: String
    let label: LocalizedStringKey
    let action: () -> Void
}

extension View {
    func formControls(
        cancel: @escaping () -> Void, save: @escaping () -> Void, remove: Removal?,
        keyboard: Bool, hideKeyboard: @escaping () -> Void
    ) -> some View {
        modifier(FormControls(
            cancel: cancel, save: save, remove: remove, focused: keyboard, hideKeyboard: hideKeyboard))
    }
}

/// A form's buttons. On iPhone Duo they make a column like the main
/// screen's: save (green) and cancel under the system's indicators; at the
/// bottom, where the tabs are, the red button that removes, and above it,
/// while the keyboard is up, the one that puts it away. Elsewhere: the
/// navigation bar, and the form's own remove button.
struct FormControls: ViewModifier {
    @Environment(Nav.self) private var nav
    let cancel: () -> Void
    let save: () -> Void
    let remove: Removal?
    let focused: Bool
    let hideKeyboard: () -> Void
    @State private var keyboard = false
    /// Off while a page is pushed over the form: the column is placed in
    /// screen coordinates, so it would stay over that page.
    @State private var onTop = true

    func body(content: Content) -> some View {
        content
            .onAppear { onTop = true }
            .onDisappear { onTop = false }
            .toolbar {
                if !nav.rail {
                    FormToolbar(cancel: cancel, save: save, hideKeyboard: focused ? hideKeyboard : nil)
                }
            }
            .overlay {
                if nav.rail && onTop { column }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation { keyboard = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation { keyboard = false }
            }
    }

    /// Placed in screen coordinates; the height stops at the keyboard.
    private var column: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            let x = nav.railCenterX - frame.minX - RoundButton.size / 2
            // Same gap to the bottom as the tabs, or right above the keyboard.
            let bottom = keyboard ? 12 : max(12, 38 - (nav.screenHeight - frame.maxY))
            VStack(spacing: 12) {
                RoundButton(systemImage: "checkmark", label: "Save", tint: .green, action: save)
                RoundButton(systemImage: "xmark", label: "Cancel", action: cancel)
            }
            .offset(x: x, y: nav.railTop - frame.minY)
            VStack(spacing: 12) {
                if keyboard {
                    RoundButton(systemImage: "keyboard.chevron.compact.down", label: "Hide keyboard") {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .transition(.opacity)
                }
                if let remove {
                    RoundButton(systemImage: remove.icon, label: remove.label, tint: .red, action: remove.action)
                }
            }
            .frame(width: RoundButton.size, height: max(0, g.size.height - bottom), alignment: .bottom)
            .offset(x: x)
        }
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
///
/// It always offers to create a category; one created there is picked.
struct CategoryChoice: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    @Environment(Nav.self) private var nav
    @Binding var selection: UInt16
    @State private var search = ""
    @State private var creating = false

    var body: some View {
        let sections = store.categoryGroups(matching: search)
        List {
            Section {
                Button {
                    creating = true
                } label: {
                    Label("New category", systemImage: "plus")
                }
            }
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
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $creating) {
            NavigationStack {
                CategoryForm(editing: nil) { index in
                    selection = index
                    dismiss()
                }
            }
            .environment(store)
            .environment(nav)
        }
    }
}

/// A row that shows a wallet and opens `WalletChoice` to pick another, as
/// `CategoryField` does for categories.
struct WalletField: View {
    @Environment(Store.self) private var store
    let title: LocalizedStringKey
    @Binding var selection: UInt16

    var body: some View {
        NavigationLink {
            WalletChoice(title: title, selection: $selection)
        } label: {
            LabeledContent(title) {
                if let w = store.wallets.first(where: { $0.index == selection }) {
                    HStack(spacing: 8) {
                        Badge(icon: w.icon, color: Look.color(w.color), size: 28)
                        Text(w.name)
                    }
                }
            }
        }
    }
}

/// The wallets, for spending and savings apart, with a search field and a
/// way to create one, which is then picked. A tap picks one and goes back.
struct WalletChoice: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    @Binding var selection: UInt16
    @State private var search = ""
    @State private var creating = false

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let found = store.wallets.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
        List {
            Section {
                Button {
                    creating = true
                } label: {
                    Label("New wallet", systemImage: "plus")
                }
            }
            section("Spending", found.filter { !$0.savings })
            section("Savings", found.filter(\.savings))
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $creating) {
            NavigationStack {
                WalletForm(editing: nil) { index in
                    selection = index
                    dismiss()
                }
            }
            .environment(store)
            .environment(nav)
        }
    }

    @ViewBuilder
    private func section(_ name: LocalizedStringKey, _ wallets: [WalletInfo]) -> some View {
        if !wallets.isEmpty {
            Section(name) {
                ForEach(wallets, id: \.index) { w in
                    Button {
                        selection = w.index
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Badge(icon: w.icon, color: Look.color(w.color))
                            Text(w.name)
                            Spacer()
                            Text(w.balanceText)
                                .foregroundStyle(Look.moneyColor(w.balanceCents))
                                .monospacedDigit()
                            if w.index == selection {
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
