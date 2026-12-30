import SwiftUI
import UIKit

/// The text fields of a form, to know which one has the keyboard.
enum FormField: Hashable {
    case amount, name
    /// A budget's limit, by position.
    case limit(Int)
}

// MARK: Movement

/// A movement, new or to edit; or a movement that repeats (`schedule`).
/// A new one can repeat: then it is saved as a repeating movement, which
/// makes its movements by itself on their days.
struct MovementForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(Nav.self) private var nav
    let editing: UInt64?
    /// A repeating movement to edit, by its index.
    var schedule: UInt16?
    /// A new one that starts out repeating every month.
    var repeating = false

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

    // Repeating.
    @State private var repeats = RepeatChoice.never
    @State private var everyDays = 2
    /// 1 Monday ... 7 Sunday.
    @State private var weekday = 1
    @State private var monthDay = 1
    /// Picked by hand: the date no longer moves them.
    @State private var weekdayPicked = false
    @State private var monthDayPicked = false
    @State private var ends = false
    @State private var until = Date.now
    @State private var notify = false
    @State private var notifyTime = RecurringNotices.defaultTime
    @State private var confirmStop = false
    /// A repeating movement just made: whether to notify each time.
    @State private var askNotify = false
    @State private var made: UInt16?
    /// Notifications are off in the system's Settings.
    @State private var denied = false
    /// The repeating movement that made the one being edited.
    @State private var madeBy: UInt16?
    /// A transfer's deleted wallets: they stay, and can't be changed.
    @State private var deletedFrom: String?
    @State private var deletedTo: String?
    /// Its name and amount before any change, to say which one is deleted.
    @State private var savedName = ""
    @State private var savedAmount = ""
    /// What the form had when it opened.
    @State private var opened: [AnyHashable]?

    /// What would be lost by closing: of a new one, only what was typed.
    private var written: [AnyHashable] {
        let typed: [AnyHashable] = [cents, name]
        guard editing != nil || schedule != nil else { return typed }
        let what: [AnyHashable] = [kind, category, from, to, Day(date), outOfBudget]
        let when: [AnyHashable] = [repeats, everyDays, weekday, monthDay, ends, Day(until), notify, notifyTime]
        return typed + what + when
    }
    private var changed: Bool { opened != nil && opened != written }
    private var deleteTitle: LocalizedStringKey { "Delete \(savedName), \(savedAmount)?" }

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
                    .disabled(deletedFrom != nil || deletedTo != nil)
                if kind == .transfer {
                    if let deletedFrom {
                        LabeledContent("From", value: deletedFrom)
                    } else {
                        WalletField(title: "From", selection: pickedWallet)
                            .fullSeparator()
                    }
                    if let deletedTo {
                        LabeledContent("To", value: deletedTo)
                    } else {
                        WalletField(title: "To", selection: $to)
                            .fullSeparator()
                    }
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
                DatePill(title: schedule == nil ? "Date" : "Next date", date: $date)
                Toggle("Out of the budget", isOn: $outOfBudget)
                    .tint(store.accent)
            }
            if editing == nil {
                repeatSection
            }
            if let madeBy, let r = store.recurringInfo(madeBy) {
                Section {
                    NavigationLink {
                        MovementForm(editing: nil, schedule: madeBy)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Repeats")
                                Text(RepeatText.summary(r))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "repeat")
                        }
                    }
                } footer: {
                    Text("Changing this one leaves the others as they are.")
                }
            }
            if editing != nil && !nav.rail {
                Section {
                    Button("Delete movement", role: .destructive) { confirmDelete = true }
                }
            }
            if schedule != nil && !nav.rail {
                Section {
                    Button("Stop repeating", role: .destructive) { confirmStop = true }
                } footer: {
                    Text("The movements it already made stay.")
                }
            }
        }
        .navigationTitle(editing != nil ? "Movement" : schedule != nil ? "Recurring movement" : "New movement")
        .navigationBarTitleDisplayMode(.inline)
        // Pushed from a movement it made: Cancel goes back.
        .navigationBarBackButtonHidden(schedule != nil)
        .scrollDismissesKeyboard(.interactively)
        .formControls(
            cancel: { dismiss() }, save: save, remove: removal,
            keyboard: focus != nil, hideKeyboard: { focus = nil },
            changed: changed)
        .alert(deleteTitle, isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: delete)
        }
        .alert("Stop repeating?", isPresented: $confirmStop) {
            Button("Cancel", role: .cancel) {}
            Button("Stop", role: .destructive, action: stop)
        } message: {
            Text("The movements it already made stay.")
        }
        .alert("Notify you each time?", isPresented: $askNotify, presenting: made) { index in
            Button("Not now", role: .cancel) { dismiss() }
            Button("Notify me") { turnOnNotify(index) }
        } message: { _ in
            Text("On the day of each one, at \(RecurringNotices.defaultTime.formatted(date: .omitted, time: .shortened)). You can change it in Settings, Recurring.")
        }
        .alert("Notifications are off", isPresented: $denied) {
            Button("OK", role: .cancel) { dismiss() }
        } message: {
            Text("Turn on notifications for Tally in the Settings app to get them.")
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
            if editing == nil && schedule == nil && !categoryPicked, let c = store.book.defaultCategory(kind: new) {
                category = c
            }
            if editing == nil && schedule == nil && !walletPicked {
                from = store.book.defaultWallet(kind: new)
                if new == .transfer { to = store.transferTo(from: from) }
            }
            refreshQuick()
        }
        .onChange(of: date) { _, new in
            if !weekdayPicked { weekday = Self.weekday(of: new) }
            if !monthDayPicked { monthDay = Calendar.current.component(.day, from: new) }
        }
    }

    /// How it repeats: never (a single movement), or a rule with its day,
    /// when it ends and, for one already repeating, its notification.
    private var repeatSection: some View {
        Section {
            Picker("Repeat", selection: $repeats) {
                ForEach(RepeatChoice.allCases.filter { $0 != .never || schedule == nil }, id: \.self) { c in
                    Text(c.title).tag(c)
                }
            }
            .tint(.primary)
            switch repeats {
            case .everyFewDays:
                Stepper(value: $everyDays, in: 2...255) {
                    Text("Every \(everyDays) days")
                }
            case .weekly:
                WeekdayChoice(selection: Binding(get: { weekday }, set: { weekday = $0; weekdayPicked = true }))
            case .monthly:
                Picker("Day of the month", selection: Binding(get: { monthDay }, set: { monthDay = $0; monthDayPicked = true })) {
                    ForEach(1...31, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
                .tint(.primary)
            default:
                EmptyView()
            }
            if repeats != .never {
                Toggle("Ends", isOn: $ends)
                    .tint(store.accent)
                if ends {
                    DatePicker("End date", selection: $until, in: date..., displayedComponents: .date)
                }
            }
            if schedule != nil {
                Toggle("Notify me", isOn: $notify)
                    .tint(store.accent)
                if notify {
                    DatePicker("Time", selection: $notifyTime, displayedComponents: .hourAndMinute)
                }
            }
        } footer: {
            if repeats == .monthly && monthDay > 28 {
                Text("In months without that day, on their last one.")
            } else if repeats != .never && schedule == nil {
                Text("Each one is saved by itself on its day, when you open Tally.")
            }
        }
    }

    private var removal: Removal? {
        if editing != nil {
            return Removal(icon: "trash", label: "Delete movement", action: { confirmDelete = true })
        }
        if schedule != nil {
            return Removal(icon: "stop.fill", label: "Stop repeating", action: { confirmStop = true })
        }
        return nil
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

    /// 1 Monday ... 7 Sunday.
    private static func weekday(of date: Date) -> Int {
        (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1
    }

    private func refreshQuick() {
        quickCategories = store.book.frequentCategories(kind: kind, limit: Self.quickCount)
        quickWallets = store.book.frequentWallets(kind: kind, limit: Self.quickCount)
    }

    private func fill(_ m: MovementInput) {
        kind = m.kind
        cents = m.amountCents
        name = m.name
        category = m.category ?? 0
        from = m.from
        to = m.to ?? to
        date = m.date.date
        outOfBudget = m.outOfBudget
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        from = store.book.defaultWallet(kind: kind)
        to = store.transferTo(from: from)
        if let index = editing, let m = try? store.book.movementInput(index: index) {
            fill(m)
            let named = m.kind == .transfer ? String(localized: "Transfer") : m.category.flatMap { store.category($0)?.name }
            savedName = m.name.isEmpty ? named ?? String(localized: "Movement") : m.name
            savedAmount = store.book.formatMoney(cents: m.amountCents)
            madeBy = store.book.madeBy(index: index)
            if m.kind == .transfer {
                let deleted = { (w: UInt16) in store.book.walletInfo(index: w).flatMap { $0.deleted ? $0.name : nil } }
                deletedFrom = deleted(m.from)
                deletedTo = m.to.flatMap(deleted)
            }
        } else if let schedule, let r = try? store.book.recurringInput(index: schedule) {
            fill(r.movement)
            weekdayPicked = true
            monthDayPicked = true
            switch r.repeats {
            case .days(let every):
                repeats = every > 1 ? .everyFewDays : .daily
                everyDays = max(2, Int(every))
            case .weeks(_, let w):
                repeats = .weekly
                weekday = Int(w)
            case .months(let every, let day):
                repeats = every == 12 ? .yearly : .monthly
                monthDay = Int(day)
            }
            ends = r.until != nil
            until = r.until?.date ?? date
            notify = r.notify
            notifyTime = RecurringNotices.time(hour: r.hour, minute: r.minute)
        } else {
            category = store.book.defaultCategory(kind: kind) ?? 0
            if repeating { repeats = .monthly }
            focus = .amount
        }
        if !weekdayPicked { weekday = Self.weekday(of: date) }
        if !monthDayPicked { monthDay = Calendar.current.component(.day, from: date) }
        refreshQuick()
        opened = written
    }

    private var repeatValue: Repeat {
        switch repeats {
        case .never, .daily: .days(every: 1)
        case .everyFewDays: .days(every: UInt8(clamping: everyDays))
        case .weekly: .weeks(every: 1, weekday: UInt8(clamping: weekday))
        case .monthly: .months(every: 1, day: UInt8(clamping: monthDay))
        case .yearly: .months(every: 12, day: UInt8(clamping: Calendar.current.component(.day, from: date)))
        }
    }

    private func save() {
        let input = MovementInput(
            kind: kind, amountCents: cents, name: name,
            category: kind == .transfer ? nil : category,
            from: from, to: kind == .transfer ? to : nil,
            date: Day(date), outOfBudget: outOfBudget)
        if schedule != nil || (editing == nil && repeats != .never) {
            saveRepeating(input)
            return
        }
        error = store.run { book in
            if let index = editing {
                try book.updateMovement(index: index, input: input)
            } else {
                _ = try book.addMovement(input: input)
            }
        }
        if error == nil { dismiss() }
    }

    /// A new one asks whether to notify each time; one already repeating
    /// asks the system for notifications if they are on.
    private func saveRepeating(_ movement: MovementInput) {
        let time = Calendar.current.dateComponents([.hour, .minute], from: notifyTime)
        let input = RecurringInput(
            movement: movement, repeats: repeatValue,
            until: ends ? Day(max(until, date)) : nil,
            notify: schedule != nil && notify,
            hour: UInt8(clamping: time.hour ?? 9), minute: UInt8(clamping: time.minute ?? 0))
        if let schedule {
            error = store.run { try $0.updateRecurring(index: schedule, input: input) }
            guard error == nil else { return }
            guard input.notify else { return dismiss() }
            Task {
                if await RecurringNotices.allow() {
                    await RecurringNotices.refresh(store)
                    dismiss()
                } else {
                    denied = true
                }
            }
        } else {
            var index: UInt16?
            error = store.run { index = try $0.addRecurring(input: input) }
            guard error == nil else { return }
            made = index
            askNotify = true
        }
    }

    private func turnOnNotify(_ index: UInt16) {
        Task {
            guard await RecurringNotices.allow() else {
                denied = true
                return
            }
            let time = Calendar.current.dateComponents([.hour, .minute], from: RecurringNotices.defaultTime)
            store.run {
                try $0.setRecurringNotify(
                    index: index, notify: true,
                    hour: UInt8(clamping: time.hour ?? 9), minute: UInt8(clamping: time.minute ?? 0))
            }
            dismiss()
        }
    }

    private func delete() {
        guard let index = editing else { return }
        error = store.run { try $0.deleteMovement(index: index) }
        if error == nil { dismiss() }
    }

    private func stop() {
        guard let schedule else { return }
        error = store.run { try $0.stopRecurring(index: schedule) }
        if error == nil { dismiss() }
    }
}

/// What the Repeat row offers.
enum RepeatChoice: Hashable, CaseIterable {
    case never, daily, everyFewDays, weekly, monthly, yearly

    var title: LocalizedStringKey {
        switch self {
        case .never: "Never"
        case .daily: "Every day"
        case .everyFewDays: "Every few days"
        case .weekly: "Every week"
        case .monthly: "Every month"
        case .yearly: "Every year"
        }
    }
}

/// A day between arrows that go one day back or forward (to plan ahead
/// too); a tap on the day opens the calendar.
struct DatePill: View {
    let title: LocalizedStringKey
    @Binding var date: Date

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 0) {
                arrow("chevron.left", "Previous", -1)
                DatePicker(title, selection: $date, displayedComponents: .date)
                    .labelsHidden()
                arrow("chevron.right", "Next", 1)
            }
        }
    }

    private func arrow(_ icon: String, _ label: LocalizedStringKey, _ days: Int) -> some View {
        Button {
            if let moved = Calendar.current.date(byAdding: .day, value: days, to: date) { date = moved }
        } label: {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .frame(width: 30, height: 36)
                .contentShape(Rectangle())
        }
        // Each arrow on its own, not the whole row.
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(label))
    }
}

/// The days of the week, Monday first, as round buttons: one is chosen.
struct WeekdayChoice: View {
    @Environment(Store.self) private var store
    /// 1 Monday ... 7 Sunday.
    @Binding var selection: Int

    var body: some View {
        // The calendar's lists start on Sunday.
        let letters = Calendar.current.veryShortStandaloneWeekdaySymbols
        let names = Calendar.current.standaloneWeekdaySymbols
        // Seven fit the narrowest row (the Duo folded, with its column).
        HStack(spacing: 0) {
            ForEach(1...7, id: \.self) { d in
                let on = selection == d
                Button {
                    selection = d
                } label: {
                    Text(letters[d % 7])
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(on ? store.accent.ink : Color.primary)
                        .frame(width: 34, height: 34)
                        .background(on ? store.accent : Color(.tertiarySystemFill), in: Circle())
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(names[d % 7]))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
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
    /// What the form had when it opened.
    @State private var opened: [AnyHashable]?
    @FocusState private var focus: FormField?

    private var written: [AnyHashable] { [name, icon, color, savings, cents, debt] }
    private var changed: Bool { opened != nil && opened != written }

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
                    .init(value: false, icon: "cart.fill", color: Look.green, label: "Spending"),
                    .init(value: true, icon: "lock.fill", color: .blue, label: "Savings"),
                ])
            }
            // New: what it starts with. Editing: what it holds now; a
            // change is saved as an adjustment for the difference.
            Section {
                MoneyField(cents: $cents, focus: $focus)
                IconSwitch(selection: $debt, options: [
                    .init(value: false, icon: "plus", color: Look.green, label: "In your favor"),
                    .init(value: true, icon: "minus", color: Look.red, label: "Debt"),
                ])
            } header: {
                Text(editing == nil ? "Starting balance" : "Balance")
            } footer: {
                if editing == nil {
                    Text("+ if the wallet has money; − if you owe it, like a credit card or a loan.")
                } else {
                    Text("If it changed (interest, an investment's value...), change it here: the difference is saved as an adjustment, income if it went up, an expense if it went down.")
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
            keyboard: focus != nil, hideKeyboard: { focus = nil },
            changed: changed)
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
                let held = balance(of: w)
                cents = abs(held)
                debt = held < 0
            } else {
                color = store.existingColor(color)
            }
            opened = written
        }
    }

    /// What the wallet holds now (the sheet keeps the wallet as it was when
    /// it opened).
    private func balance(of w: WalletInfo) -> Int64 {
        store.wallets.first { $0.index == w.index }?.balanceCents ?? w.balanceCents
    }

    private func save() {
        var created: UInt16?
        error = store.run { book in
            if let w = editing {
                try book.updateWallet(index: w.index, name: name, icon: icon, color: color, savings: savings)
                let target = debt ? -cents : cents
                if target != balance(of: w) {
                    _ = try book.adjustWallet(index: w.index, targetCents: target)
                }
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
    /// Where its movements go, then deleting it, in a sheet of its own.
    @State private var deleting = false
    /// What the form had when it opened.
    @State private var opened: [AnyHashable]?
    @FocusState private var focus: FormField?

    private var written: [AnyHashable] { [name, group, icon, newType, typeColor] }
    private var changed: Bool { opened != nil && opened != written }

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
                    Button("Delete category", role: .destructive) { deleting = true }
                } footer: {
                    Text("Its movements move to the category you choose. This can't be undone.")
                }
            }
            }
        }
        .navigationTitle(editing == nil ? (newType ? "New type" : "New category") : "Category")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .formControls(
            cancel: { dismiss() }, save: save, remove: (editing?.locked ?? true) ? nil : Removal(icon: "trash", label: "Delete category", action: { deleting = true }),
            keyboard: focus != nil, hideKeyboard: { focus = nil },
            changed: changed)
        .sheet(isPresented: $deleting) {
            if let c = editing {
                NavigationStack {
                    DeleteCategory(category: c, done: { dismiss() })
                }
                .environment(store)
                .environment(nav)
                .tint(store.accent)
            }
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
            opened = written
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

}

/// Deleting a category: first the one its movements move to ("Other" to
/// start with), then, once confirmed, for good.
struct DeleteCategory: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let category: CategoryInfo
    /// Closes the category's form as well.
    let done: () -> Void

    @State private var into: UInt16 = 0
    @State private var confirm = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Badge(icon: category.icon, color: store.groupColor(category.group))
                    Text(category.name)
                }
                LabeledContent("Movements") {
                    Text(verbatim: "\(store.book.categoryMovements(index: category.index))")
                }
                // The app's own choice, as in the movement form, without
                // the category being deleted.
                CategoryField(
                    title: "Move movements to", iconAfterName: true,
                    selection: $into, excluding: category.index)
            } footer: {
                Text("Its movements move to the category you choose. This can't be undone.")
            }
        }
        .navigationTitle("Delete category")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Delete", systemImage: "trash", role: .destructive) { confirm = true }
                    .tint(Look.red)
            }
        }
        .alert("Delete this category?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                error = store.run { try $0.deleteCategory(index: category.index, into: into) }
                if error == nil { done() }
            }
        } message: {
            Text("This can't be undone.")
        }
        .errorAlert($error)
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
    /// What the form had when it opened.
    @State private var opened: [AnyHashable]?
    @FocusState private var focus: FormField?

    private var written: [AnyHashable] { [name, color] }
    private var changed: Bool { opened != nil && opened != written }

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
            keyboard: focus != nil, hideKeyboard: { focus = nil },
            changed: changed)
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = group.name
            color = group.color
            opened = written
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
                .tint(Look.green)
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
    /// The chosen one also shows its name, and takes the room it needs.
    var named = false
    let options: [Option]
    @Namespace private var space
    /// What the capsule shows; it follows `selection` with an animation.
    @State private var shown: Value?

    var body: some View {
        let current = shown ?? selection
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let on = current == option.value
                Button {
                    animate(.snappy(duration: 0.25)) { shown = option.value }
                    var now = Transaction()
                    now.disablesAnimations = true
                    withTransaction(now) { selection = option.value }
                } label: {
                    HStack(spacing: 6) {
                        Glyph(name: option.icon, size: 36)
                        if named && on {
                            Text(option.label)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize()
                                // Larger, it would push the others out.
                                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        }
                    }
                    .padding(.horizontal, named && on ? 14 : 0)
                    .foregroundStyle(on ? option.color.ink : option.color)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    // One capsule for all: it slides to the chosen one.
                    .background {
                        if on { Capsule().fill(option.color).matchedGeometryEffect(id: "chosen", in: space) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(option.label))
                .accessibilityAddTraits(on ? .isSelected : [])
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
    /// blue. The chosen one says its name.
    init(kind: Binding<MoveKind>) {
        self.init(selection: kind, named: true, options: [
            Option(value: .income, icon: "arrow.up", color: Look.green, label: "Income"),
            Option(value: .expense, icon: "arrow.down", color: Look.red, label: "Expense"),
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
        keyboard: Bool, hideKeyboard: @escaping () -> Void, changed: Bool = false
    ) -> some View {
        modifier(FormControls(
            cancel: cancel, save: save, remove: remove, focused: keyboard, hideKeyboard: hideKeyboard,
            changed: changed))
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
    /// Something would be lost by closing: swiping the sheet down does not
    /// close it, and Cancel asks first.
    let changed: Bool
    @State private var asking = false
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
                    FormToolbar(cancel: close, save: save, hideKeyboard: focused ? hideKeyboard : nil)
                }
            }
            .overlay {
                if nav.rail && onTop { column }
            }
            .interactiveDismissDisabled(changed)
            .alert("Discard changes?", isPresented: $asking) {
                Button("Keep editing", role: .cancel) {}
                Button("Discard", role: .destructive, action: cancel)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                animate { keyboard = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                animate { keyboard = false }
            }
    }

    private func close() {
        if changed { asking = true } else { cancel() }
    }

    /// Placed in screen coordinates. The red button keeps its corner, where
    /// the tabs are (under the keyboard while it is up); the keyboard's
    /// button sits right above the keyboard, as tall as the view goes.
    private var column: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            let x = nav.railCenterX - frame.minX - RoundButton.size / 2
            VStack(spacing: 12) {
                RoundButton(systemImage: "checkmark", label: "Save", tint: Look.green, action: save)
                RoundButton(systemImage: "xmark", label: "Cancel", action: close)
            }
            .offset(x: x, y: nav.railTop - frame.minY)
            if let remove {
                RoundButton(systemImage: remove.icon, label: remove.label, tint: Look.red, action: remove.action)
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
    /// A category left out of the choice: the one being deleted.
    var excluding: UInt16?

    var body: some View {
        NavigationLink {
            CategoryChoice(title: title, selection: $selection, excluding: excluding)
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
    var excluding: UInt16?
    @State private var search = ""
    @State private var creating = false

    var body: some View {
        // Without the excluded one, and without a type left empty by it.
        let sections = store.categoryGroups(matching: search).compactMap { section in
            var section = section
            section.categories.removeAll { $0.index == excluding }
            return section.categories.isEmpty ? nil : section
        }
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
                .accessibilityLabel(Text(verbatim: Color(hex: c.rgb).spoken))
                .accessibilityAddTraits(selection == index ? .isSelected : [])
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
                        .foregroundStyle(Color(hex: rgb).ink)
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
        case .LockedCategory: String(localized: "This category can't be deleted.")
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
        (.income, "arrow.up", Look.green, "Income"),
        (.expense, "arrow.down", Look.red, "Expense"),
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
                        .foregroundStyle(used >= max ? Look.red : Color.secondary)
                        .allowsHitTesting(false)
                }
            }
    }
}
