import SwiftUI
import UIKit

/// The text fields of a form, to know which one has the keyboard.
enum FormField: Hashable {
    case amount, name
    /// A budget's limit, by position.
    case limit(Int)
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
    @State private var outOfBudget = false
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmDelete = false
    /// Picked by hand: changing the kind no longer swaps it for that kind's
    /// default.
    @State private var categoryPicked = false
    /// The same for the wallet.
    @State private var walletPicked = false
    /// The kind's most used categories and wallets, kept while the form is
    /// open so they don't move under the finger.
    @State private var quickCategories: [UInt16] = []
    @State private var quickWallets: [UInt16] = []
    @State private var moreCategories = false
    @State private var moreWallets = false
    @FocusState private var focus: FormField?
    private static let quickCount: UInt32 = 5

    var body: some View {
        Form {
            Section {
                MoneyField(cents: $cents, focus: $focus, large: true)
                TextField("Description", text: $name)
                    .limit($name, bytes: Limits.movementName)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
            }
            Section {
                IconSwitch(kind: $kind)
                if kind == .transfer {
                    WalletField(title: "From", selection: pickedWallet)
                        .fullSeparator()
                    WalletField(title: "To", selection: $to)
                        .fullSeparator()
                } else {
                    // The most used, one tap each; the rest behind More.
                    QuickChoices(
                        title: "Category", items: categoryItems, selection: pickedCategory,
                        more: { moreCategories = true })
                    .fullSeparator()
                    QuickChoices(
                        title: "Wallet", items: walletItems, selection: pickedWallet,
                        more: { moreWallets = true })
                    .fullSeparator()
                }
                DatePicker("Date", selection: $date, displayedComponents: .date)
                Toggle("Out of the budget", isOn: $outOfBudget)
                    .tint(store.accent)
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
        .alert("Delete this movement?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: delete)
        }
        .errorAlert($error)
        .navigationDestination(isPresented: $moreCategories) {
            CategoryChoice(title: "Category", selection: pickedCategory)
        }
        .navigationDestination(isPresented: $moreWallets) {
            WalletChoice(title: "Wallet", selection: pickedWallet)
        }
        .onAppear(perform: load)
        .onChange(of: kind) { _, new in
            if editing == nil && !categoryPicked, let c = store.book.defaultCategory(kind: new) {
                category = c
            }
            if editing == nil && !walletPicked {
                from = store.book.defaultWallet(kind: new)
            }
            refreshQuick()
        }
    }

    private var pickedCategory: Binding<UInt16> {
        Binding(get: { category }, set: { category = $0; categoryPicked = true })
    }

    private var pickedWallet: Binding<UInt16> {
        Binding(get: { from }, set: { from = $0; walletPicked = true })
    }

    private var categoryItems: [QuickItem] {
        Self.shown(quickCategories, category).compactMap { i in
            store.category(i).map {
                QuickItem(id: $0.index, icon: $0.icon, color: store.groupColor($0.group), name: $0.name)
            }
        }
    }

    private var walletItems: [QuickItem] {
        Self.shown(quickWallets, from).compactMap { i in
            store.wallets.first { $0.index == i }.map {
                QuickItem(id: $0.index, icon: $0.icon, color: store.color($0.color), name: $0.name)
            }
        }
    }

    /// The chosen one always shows: first, if it is not among the most used.
    private static func shown(_ quick: [UInt16], _ chosen: UInt16) -> [UInt16] {
        quick.contains(chosen) ? quick : Array(([chosen] + quick).prefix(Int(quickCount)))
    }

    private func refreshQuick() {
        quickCategories = store.book.frequentCategories(kind: kind, limit: Self.quickCount)
        quickWallets = store.book.frequentWallets(kind: kind, limit: Self.quickCount)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        from = store.book.defaultWallet(kind: kind)
        to = store.wallets.first(where: { $0.index != from })?.index ?? from
        if let index = editing, let m = try? store.book.movementInput(index: index) {
            kind = m.kind
            cents = m.amountCents
            name = m.name
            category = m.category ?? 0
            from = m.from
            to = m.to ?? to
            date = m.date.date
            outOfBudget = m.outOfBudget
        } else {
            category = store.book.defaultCategory(kind: kind) ?? 0
            focus = .amount
        }
        refreshQuick()
    }

    private func save() {
        let input = MovementInput(
            kind: kind, amountCents: cents, name: name,
            category: kind == .transfer ? nil : category,
            from: from, to: kind == .transfer ? to : nil,
            date: Day(date), outOfBudget: outOfBudget)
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
                    Badge(icon: icon, color: store.color(color), size: 54)
                    TextField("Name", text: $name)
                        .limit($name, bytes: Limits.itemName)
                        .font(.title3)
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
                }
                IconSwitch(selection: $savings, options: [
                    .init(value: false, icon: "cart.fill", color: .green, label: "Spending"),
                    .init(value: true, icon: "lock.fill", color: .blue, label: "Savings"),
                ])
            }
            if editing == nil {
                Section {
                    MoneyField(cents: $cents, focus: $focus)
                    IconSwitch(selection: $debt, options: [
                        .init(value: false, icon: "plus", color: .green, label: "In your favor"),
                        .init(value: true, icon: "minus", color: .red, label: "Debt"),
                    ])
                } header: {
                    Text("Starting balance")
                } footer: {
                    Text("+ if the wallet has money; − if you owe it, like a credit card or a loan.")
                }
            }
            Section("Icon") { IconGrid(selection: $icon, color: store.color(color)) }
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
        .alert("Archive this wallet?", isPresented: $confirmArchive) {
            Button("Cancel", role: .cancel) {}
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
            } else {
                color = store.existingColor(color)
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
    /// A new type rather than a new category (only when adding).
    @State private var newType = false
    @State private var typeColor: UInt8 = 6
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmArchive = false
    @FocusState private var focus: FormField?

    var body: some View {
        Form {
            if editing == nil {
                Section {
                    IconSwitch(selection: $newType, options: [
                        .init(value: false, icon: "tag.fill", color: store.accent, label: "New category"),
                        .init(value: true, icon: "square.stack.3d.up.fill", color: store.accent, label: "New type"),
                    ])
                } footer: {
                    Text(newType ? "A type groups categories, with its own color." : "A category belongs to a type.")
                }
            }
            if newType {
                Section {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(store.color(typeColor))
                            .frame(width: 54, height: 54)
                        TextField("Name", text: $name)
                            .limit($name, bytes: Limits.itemName)
                            .font(.title3)
                            .focused($focus, equals: .name)
                            .submitLabel(.done)
                    }
                }
                Section("Color") { ColorGrid(selection: $typeColor) }
            } else {
            Section {
                HStack(spacing: 12) {
                    Badge(icon: icon, color: store.groupColor(group), size: 54)
                    TextField("Name", text: $name)
                        .limit($name, bytes: Limits.itemName)
                        .font(.title3)
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
                }
                Picker("Type", selection: $group) {
                    ForEach(store.groups, id: \.index) { g in
                        Text(store.groupName(g.index)).tag(g.index)
                    }
                }
                // The type's own color, redrawn when it changes.
                .tint(store.groupColor(group))
                .id(group)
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
        }
        .navigationTitle(editing == nil ? (newType ? "New type" : "New category") : "Category")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .formControls(
            cancel: { dismiss() }, save: save, remove: (editing?.locked ?? true) ? nil : Removal(icon: "archivebox", label: "Archive category", action: { confirmArchive = true }),
            keyboard: focus != nil, hideKeyboard: { focus = nil })
        .alert("Archive this category?", isPresented: $confirmArchive) {
            Button("Cancel", role: .cancel) {}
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
            typeColor = store.existingColor(typeColor)
        }
    }

    private func save() {
        if newType {
            error = store.run { _ = try $0.addGroup(name: name, color: typeColor) }
            if error == nil { dismiss() }
            return
        }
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
                    .limit($name, bytes: Limits.itemName)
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
    /// Which field this is, for the keyboard.
    var field: FormField = .amount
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
                .focused(focus, equals: field)
            if !currency.suffix.isEmpty {
                Text(currency.suffix.trimmingCharacters(in: .whitespaces))
                    .foregroundStyle(large ? .primary : .secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = field }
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
/// bottom, where the tabs are, the red button that removes; and while the
/// keyboard is up, right above it, the one that puts it away. Elsewhere: the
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

    /// Placed in screen coordinates. The red button keeps its corner, where
    /// the tabs are (under the keyboard while it is up); the keyboard's
    /// button sits right above the keyboard, as tall as the view goes.
    private var column: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            let x = nav.railCenterX - frame.minX - RoundButton.size / 2
            VStack(spacing: 12) {
                RoundButton(systemImage: "checkmark", label: "Save", tint: .green, action: save)
                RoundButton(systemImage: "xmark", label: "Cancel", action: cancel)
            }
            .offset(x: x, y: nav.railTop - frame.minY)
            if let remove {
                RoundButton(systemImage: remove.icon, label: remove.label, tint: .red, action: remove.action)
                    .offset(x: x, y: nav.screenHeight - 38 - RoundButton.size - frame.minY)
            }
            if keyboard {
                RoundButton(systemImage: "keyboard.chevron.compact.down", label: "Hide keyboard") {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .offset(x: x, y: g.size.height - 12 - RoundButton.size)
                .transition(.opacity)
            }
        }
    }
}

/// One of the choices `QuickChoices` offers.
struct QuickItem: Identifiable {
    let id: UInt16
    let icon: UInt8
    let color: Color
    let name: String
}

/// A row of the most used choices (categories, wallets), one tap each, and
/// More, which opens the whole list. As many as fit the width (5 down to
/// 2; the chosen one is first among them if it is not a frequent one), so
/// More never falls off on a narrow screen: the Duo folded, Split View.
struct QuickChoices: View {
    let title: LocalizedStringKey
    let items: [QuickItem]
    @Binding var selection: UInt16
    let more: () -> Void

    private static let size: CGFloat = 44
    /// Each choice's width when measuring what fits; wider screens spread
    /// them out.
    private static let column: CGFloat = 54

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
            ViewThatFits(in: .horizontal) {
                ForEach([5, 4, 3, 2], id: \.self) { n in
                    row(Array(items.prefix(n)))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func row(_ shown: [QuickItem]) -> some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(shown) { item in
                let chosen = selection == item.id
                Button {
                    selection = item.id
                } label: {
                    choice(item.name, chosen: chosen) {
                        Badge(icon: item.icon, color: item.color, size: Self.size, filled: chosen)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
            Button(action: more) {
                choice(String(localized: "More"), chosen: false) {
                    Circle()
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: Self.size, height: Self.size)
                        .overlay {
                            Image(systemName: "ellipsis")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func choice(_ name: String, chosen: Bool, @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 4) {
            icon()
            Text(name)
                .font(.caption2)
                .lineLimit(1)
                .foregroundStyle(chosen ? .primary : .secondary)
        }
        // Measured at `column` whatever the name's length (it is cut).
        .frame(minWidth: Self.column, idealWidth: Self.column, maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// A row that shows a category and opens `CategoryChoice` to pick another.
struct CategoryField: View {
    @Environment(Store.self) private var store
    let title: LocalizedStringKey
    /// The icon right of the name, so icons line up on the right edge.
    var iconAfterName = false
    @Binding var selection: UInt16

    var body: some View {
        NavigationLink {
            CategoryChoice(title: title, selection: $selection)
        } label: {
            LabeledContent(title) {
                if let c = store.categories.first(where: { $0.index == selection }) {
                    HStack(spacing: 8) {
                        if iconAfterName { Text(c.name) }
                        Badge(icon: c.icon, color: store.groupColor(c.group), size: 34)
                        if !iconAfterName { Text(c.name) }
                    }
                }
            }
        }
    }
}

/// The categories by type, with a search field; a tap picks one and goes
/// back.
///
/// Its **+** creates a category, which is then picked.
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
                                        .foregroundStyle(store.accent)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
        }
        .searchThenAdd(text: $search, add: { creating = true })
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
            .tint(store.accent)
        }
    }
}

/// A row that shows a wallet and opens `WalletChoice` to pick another, as
/// `CategoryField` does for categories.
struct WalletField: View {
    @Environment(Store.self) private var store
    let title: LocalizedStringKey
    /// The icon right of the name, as `CategoryField` does.
    var iconAfterName = false
    @Binding var selection: UInt16

    var body: some View {
        NavigationLink {
            WalletChoice(title: title, selection: $selection)
        } label: {
            LabeledContent(title) {
                if let w = store.wallets.first(where: { $0.index == selection }) {
                    HStack(spacing: 8) {
                        if iconAfterName { Text(w.name) }
                        Badge(icon: w.icon, color: store.color(w.color), size: 34)
                        if !iconAfterName { Text(w.name) }
                    }
                }
            }
        }
    }
}

/// The wallets, for spending and savings apart, with search and **+** to
/// create one, which is then picked. A tap picks one and goes back.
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
            section("Spending", found.filter { !$0.savings })
            section("Savings", found.filter(\.savings))
        }
        .searchThenAdd(text: $search, add: { creating = true })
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
            .tint(store.accent)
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
                            Badge(icon: w.icon, color: store.color(w.color))
                            Text(w.name)
                            Spacer()
                            Text(w.balanceText)
                                .foregroundStyle(Look.moneyColor(w.balanceCents, savings: w.savings))
                                .monospacedDigit()
                            if w.index == selection {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(store.accent)
                            }
                        }
                    }
                    .tint(.primary)
                }
            }
        }
    }
}

/// Every icon but the transfers' own, in three rows that scroll sideways.
struct IconGrid: View {
    static let size: CGFloat = 52

    @Binding var selection: UInt8
    let color: Color

    var body: some View {
        SwatchRows(selected: Int(selection)) {
            ForEach(Look.icons.indices.filter { $0 != Int(Look.transferIcon) }, id: \.self) { i in
                let icon = UInt8(i)
                Button {
                    selection = icon
                } label: {
                    Badge(icon: icon, color: color, size: Self.size, filled: selection == icon)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The user's colors, in three rows that scroll sideways; a tap picks one,
/// and the last one, +, creates one and picks it.
struct ColorGrid: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Binding var selection: UInt8
    @State private var adding = false

    var body: some View {
        SwatchRows(selected: selection) {
            ForEach(store.colors, id: \.index) { c in
                let index = c.index
                Button {
                    selection = index
                } label: {
                    Swatch(rgb: c.rgb, chosen: selection == index)
                }
                .buttonStyle(.plain)
            }
            AddSwatch { adding = true }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                ColorSheet(index: nil) { selection = $0 }
            }
            .environment(store)
            .environment(nav)
            .tint(store.accent)
        }
    }
}

/// Round choices (icons, colors) in three rows that scroll sideways: the
/// same height however many there are. Opens at `selected`, the id of the
/// chosen one.
struct SwatchRows<ID: Hashable, Content: View>: View {
    let selected: ID
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(IconGrid.size), spacing: 14), count: 3), spacing: 14) {
                    content
                }
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            // Edge to edge in the row, the first column where the text is.
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .onAppear {
                // Once the grid is laid out.
                DispatchQueue.main.async { proxy.scrollTo(selected, anchor: .center) }
            }
        }
        .listRowInsets(EdgeInsets())
    }
}

/// One of the user's colors, with a check if it is the chosen one.
struct Swatch: View {
    let rgb: UInt32
    var chosen = false

    var body: some View {
        Circle()
            .fill(Color(hex: rgb))
            .frame(width: IconGrid.size, height: IconGrid.size)
            .overlay {
                if chosen {
                    Glyph(name: "checkmark", size: IconGrid.size)
                        .foregroundStyle(.white)
                }
            }
    }
}

/// The last of the colors: + to create one.
struct AddSwatch: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(.tertiarySystemFill))
                .frame(width: IconGrid.size, height: IconGrid.size)
                .overlay {
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("New color"))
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
        case .ColorInUse: String(localized: "This color is in use. Change the wallets and types that use it first.")
        case .Full: String(localized: "There's no room for more.")
        case .InvalidBackup: String(localized: "This file isn't a Tally backup, or it's from a newer version of the app.")
        }
    }
}

// MARK: Filters

/// Which movements the list keeps: kinds, category types, categories and
/// wallets. Nothing chosen in a group keeps them all.
struct FiltersView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    @State private var filter = MovementFilter()
    @State private var loaded = false
    /// Narrows the types, categories and wallets listed.
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private func shows(_ name: String) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || name.localizedStandardContains(q)
    }

    private static let kinds: [(MoveKind, String, Color, LocalizedStringKey)] = [
        (.income, "arrow.up", .green, "Income"),
        (.expense, "arrow.down", .red, "Expense"),
        (.transfer, "arrow.right", .blue, "Transfer"),
    ]

    var body: some View {
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        Form {
            Section {
                SearchCapsule(prompt: "Search", text: $search, focus: $searchFocused)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            if !searching {
            Section {
                Drawer(title: "Kind", chosen: filter.kinds.count) {
                    ForEach(Self.kinds.indices, id: \.self) { i in
                        let kind = Self.kinds[i]
                        row(on: filter.kinds.contains(kind.0)) {
                            filter.kinds.formSymmetricDifference([kind.0])
                        } label: {
                            Glyph(name: kind.1, size: 40)
                                .foregroundStyle(kind.2)
                                .frame(width: 40, height: 40)
                            Text(kind.3)
                        }
                    }
                }
            }
            }
            Section {
                Drawer(title: "Types", chosen: filter.groups.count, open: searching) {
                    ForEach(store.categoryGroups.filter { shows(store.groupName($0.group)) }, id: \.group) { section in
                        row(on: filter.groups.contains(section.group)) {
                            filter.groups.formSymmetricDifference([section.group])
                        } label: {
                            Circle()
                                .fill(store.groupColor(section.group))
                                .frame(width: 14, height: 14)
                                .frame(width: 40, height: 40)
                            Text(store.groupName(section.group))
                        }
                    }
                }
            }
            Section {
                Drawer(title: "Categories", chosen: filter.categories.count, open: searching) {
                    ForEach(store.categories.filter { shows($0.name) }, id: \.index) { c in
                        row(on: filter.categories.contains(c.index)) {
                            filter.categories.formSymmetricDifference([c.index])
                        } label: {
                            Badge(icon: c.icon, color: store.groupColor(c.group))
                            Text(c.name)
                        }
                    }
                }
            }
            Section {
                Drawer(title: "Wallets", chosen: filter.wallets.count, open: searching) {
                    ForEach(store.wallets.filter { shows($0.name) }, id: \.index) { w in
                        row(on: filter.wallets.contains(w.index)) {
                            filter.wallets.formSymmetricDifference([w.index])
                        } label: {
                            Badge(icon: w.icon, color: store.color(w.color))
                            Text(w.name)
                        }
                    }
                }
            }
            if !nav.rail && !filter.isEmpty {
                Section {
                    Button("Clear filters", role: .destructive) { filter = MovementFilter() }
                }
            }
        }
        .navigationTitle("Filters")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .formControls(
            cancel: { dismiss() },
            save: {
                store.setFilter(filter)
                dismiss()
            },
            remove: filter.isEmpty
                ? nil
                : Removal(icon: "line.3.horizontal.decrease", label: "Clear filters", action: {
                    filter = MovementFilter()
                }),
            keyboard: false, hideKeyboard: {})
        .onAppear {
            guard !loaded else { return }
            loaded = true
            filter = store.filter
        }
    }

    /// A group of filters that opens and closes; open from the start when
    /// some are chosen, with how many beside its name.
    private struct Drawer<Content: View>: View {
        let title: LocalizedStringKey
        let chosen: Int
        /// Open regardless, while searching.
        var open = false
        @ViewBuilder let content: () -> Content
        @State private var opened: Bool?

        var body: some View {
            DisclosureGroup(
                isExpanded: Binding(get: { open || (opened ?? (chosen > 0)) }, set: { opened = $0 })
            ) {
                content()
            } label: {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    if chosen > 0 {
                        Text(verbatim: "\(chosen)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// A row that turns one filter on and off, with a check while on.
    private func row<Label: View>(
        on: Bool, toggle: @escaping () -> Void, @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                label()
                Spacer()
                if on {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(store.accent)
                }
            }
        }
        .tint(.primary)
    }
}

// MARK: Limits

/// Longest names, in bytes: what the files hold (from Rust).
enum Limits {
    static let movementName = Int(nameLimits().first ?? 32)
    static let itemName = Int(nameLimits().last ?? 24)
}

extension View {
    /// Keeps `text` within `bytes` (cut at a character), and shows how much
    /// is used only once it gets close: the last 8.
    func limit(_ text: Binding<String>, bytes: Int) -> some View {
        modifier(TextLimit(text: text, max: bytes))
    }
}

private struct TextLimit: ViewModifier {
    @Binding var text: String
    let max: Int

    func body(content: Content) -> some View {
        let used = text.utf8.count
        content
            .onChange(of: text) { _, new in
                if new.utf8.count > max { text = cutText(text: new, max: UInt32(max)) }
            }
            .overlay(alignment: .trailing) {
                if used >= max - 8 {
                    Text(verbatim: "\(used)/\(max)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(used >= max ? Color.red : Color.secondary)
                        .allowsHitTesting(false)
                }
            }
    }
}
