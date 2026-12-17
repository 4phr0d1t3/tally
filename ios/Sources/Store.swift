import Observation
import SwiftUI
import UIKit

/// The user's data as the screens see it. Rust (`Book`) keeps the files and
/// does the math; this keeps what is on screen and reloads it after changes.
@Observable
final class Store {
    let book: Book

    private(set) var period: Period = .month
    private(set) var anchor: Day
    private(set) var days: [DayGroup] = []

    /// Searching every movement instead of showing a period.
    private(set) var searching = false
    private(set) var query = ""
    /// Every movement, while searching.
    private var everything: [DayGroup] = []
    /// Which movements the list keeps.
    private(set) var filter = MovementFilter()

    /// What the movements list shows: the period, or while searching every
    /// movement that matches (all of them while the search is empty), and
    /// only those the filter keeps; each day with the total of those.
    private(set) var shownDays: [DayGroup] = []
    private(set) var wallets: [WalletInfo] = []
    private(set) var categories: [CategoryInfo] = []
    private(set) var groups: [GroupInfo] = []
    /// The user's colors, in order.
    private(set) var colors: [ColorInfo] = []
    private(set) var balanceText = ""
    /// Every wallet added up, and split into money, debt and savings.
    private(set) var totals: Totals?
    private(set) var currencyIndex: UInt8 = 0
    /// The app's color for what is chosen or on: 0 the system's, `n` the
    /// palette's `n - 1`.
    private(set) var accentIndex: UInt8 = 0
    /// The user's own accent (`accentIndex` 255), red, green and blue
    /// (Rust's Vec<u8> arrives as Data).
    private(set) var accentRGB = Data([0, 0, 0])
    var accent: Color {
        switch accentIndex {
        // The system's blue itself: `.accentColor` follows the tint, which
        // is this very color.
        case 0: Color(uiColor: .systemBlue)
        case Self.ownAccent where accentRGB.count == 3:
            Color(red: Double(accentRGB[0]) / 255, green: Double(accentRGB[1]) / 255, blue: Double(accentRGB[2]) / 255)
        default: color(accentIndex - 1)
        }
    }
    static let ownAccent: UInt8 = 255
    /// Changes whenever the accent does.
    var accentKey: Int {
        accentRGB.reduce(Int(accentIndex)) { $0 << 8 | Int($1) }
    }
    /// The categories new expenses and new income start with.
    private(set) var defaultExpense: UInt16 = 0
    private(set) var defaultIncome: UInt16 = 0
    /// The wallets new expenses and income start with.
    private(set) var defaultExpenseWallet: UInt16 = 0
    private(set) var defaultIncomeWallet: UInt16 = 0
    /// What was archived, to bring it back.
    private(set) var archivedWallets: [WalletInfo] = []
    private(set) var archivedCategories: [CategoryInfo] = []
    /// The wallets new transfers leave and reach.
    private(set) var defaultTransferWallet: UInt16 = 0
    private(set) var defaultTransferTo: UInt16 = 0
    /// Asks for Face ID, Touch ID or the passcode when the app opens.
    private(set) var locked = false
    /// Balance adjustments start out of the budget.
    private(set) var adjustmentsOutOfBudget = false
    /// The movements that repeat, soonest first.
    private(set) var recurring: [RecurringInfo] = []
    let currencies: [CurrencyInfo]

    /// The budget around a month, and whether its edit mode is on.
    private(set) var budgetAnchor: Day
    private(set) var budgetView: BudgetView?
    var budgetEditing = false

    /// Insights for the movements' period.
    private(set) var insights: Insights?
    private(set) var insightsCountOutOfBudget = true
    /// The repeating movements still to come this month.
    private(set) var coming: Coming?
    /// The planned expenses of the month shown, when the period is a month,
    /// for the spending pace.
    private(set) var plannedSpending: Int64?

    /// Opens the data in Application Support/Tally, creating it on first
    /// launch in the user's language.
    init() throws {
        let base = URL.applicationSupportDirectory
        // TestFlight builds before 1.0 could show made-up data, kept in a
        // folder of its own: gone now, with its switch.
        try? FileManager.default.removeItem(at: base.appending(path: "TallySample", directoryHint: .isDirectory))
        UserDefaults.standard.removeObject(forKey: "sampleData")
        let dir = base.appending(path: "Tally", directoryHint: .isDirectory)
        book = try Book.open(dir: dir.path(percentEncoded: false), defaults: Defaults.local())
        let today = book.today()
        anchor = today
        budgetAnchor = today
        currencies = book.currencies()
        _ = try? book.catchUp()
        reload()
    }

    func reload() {
        days = book.days(period: period, anchor: anchor)
        wallets = book.wallets()
        archivedWallets = book.archivedWallets()
        categories = book.categories()
        archivedCategories = book.archivedCategories()
        groups = book.groups()
        colors = book.colors()
        balanceText = book.balanceText()
        totals = book.totals()
        currencyIndex = book.currencyIndex()
        accentIndex = book.accent()
        accentRGB = book.accentRgb()
        defaultExpense = book.defaultCategory(kind: .expense) ?? 0
        defaultIncome = book.defaultCategory(kind: .income) ?? 0
        defaultExpenseWallet = book.defaultWallet(kind: .expense)
        defaultIncomeWallet = book.defaultWallet(kind: .income)
        defaultTransferWallet = book.defaultWallet(kind: .transfer)
        defaultTransferTo = transferTo(from: defaultTransferWallet)
        locked = book.locked()
        adjustmentsOutOfBudget = book.adjustmentsOutOfBudget()
        let repeating = book.recurring()
        let changed = repeating.map(RecurringNotices.key) != recurring.map(RecurringNotices.key)
        recurring = repeating
        if changed {
            // Their notifications follow what they show: added, edited,
            // stopped, moved on, restored.
            Task { @MainActor in await RecurringNotices.refresh(self) }
        }
        if searching {
            everything = book.days(period: .all, anchor: anchor)
        }
        refreshShown()
        refreshBudget()
        insightsCountOutOfBudget = book.insightsCountOutOfBudget()
        refreshInsights()
    }

    // MARK: Budget

    /// A month before or after.
    func shiftBudget(_ delta: Int32) {
        budgetAnchor = book.shiftPeriod(period: .month, anchor: budgetAnchor, delta: delta)
        refreshBudget()
    }

    /// Back to this month.
    func budgetToday() {
        budgetAnchor = book.today()
        refreshBudget()
    }

    private func refreshBudget() {
        budgetView = book.budget(anchor: budgetAnchor)
    }

    // MARK: Insights

    func setInsightsCountOutOfBudget(_ count: Bool) {
        try? book.setInsightsCountOutOfBudget(count: count)
        insightsCountOutOfBudget = count
        refreshInsights()
    }

    private func refreshInsights() {
        insights = book.insights(period: period, anchor: anchor)
        coming = book.coming()
        plannedSpending = period == .month ? book.budget(anchor: anchor).expenses.planned.cents : nil
    }

    // MARK: Search and filter

    func startSearch() {
        everything = book.days(period: .all, anchor: anchor)
        query = ""
        searching = true
        refreshShown()
    }

    func endSearch() {
        searching = false
        query = ""
        everything = []
        refreshShown()
    }

    func setQuery(_ text: String) {
        query = text
        refreshShown()
    }

    func setFilter(_ new: MovementFilter) {
        filter = new
        refreshShown()
    }

    private func refreshShown() {
        let q = query.trimmingCharacters(in: .whitespaces)
        // "350" finds $350.50 and "1,200" finds $1,200.00: digits only.
        let digits = q.filter(\.isNumber)
        let source = searching ? everything : days
        if (!searching || q.isEmpty) && filter.isEmpty {
            shownDays = source
            return
        }
        shownDays = source.compactMap { day in
            let kept = day.movements.filter { m in
                filter.keeps(m) && (!searching || q.isEmpty || matches(m, q, digits))
            }
            guard !kept.isEmpty else { return nil }
            if kept.count == day.movements.count { return day }
            let total = kept.filter { !$0.startingBalance }.reduce(Int64(0)) { sum, m in
                switch m.kind {
                case .income: sum + m.amountCents
                case .expense: sum - m.amountCents
                case .transfer: sum
                }
            }
            let text = book.formatMoney(cents: abs(total))
            return DayGroup(
                date: day.date, totalCents: total,
                totalText: total > 0 ? "+" + text : text, movements: kept)
        }
    }

    private func matches(_ m: Movement, _ q: String, _ digits: String) -> Bool {
        if m.name.localizedStandardContains(q) { return true }
        if let c = m.category, c.name.localizedStandardContains(q) { return true }
        if m.from.name.localizedStandardContains(q) { return true }
        if let to = m.to, to.name.localizedStandardContains(q) { return true }
        if !digits.isEmpty, m.amountText.filter(\.isNumber).contains(digits) { return true }
        return false
    }

    // MARK: Period

    func setPeriod(_ new: Period) {
        period = new
        anchor = book.today()
        days = book.days(period: period, anchor: anchor)
        refreshShown()
        refreshInsights()
    }

    func shift(_ delta: Int32) {
        guard canShift else { return }
        anchor = book.shiftPeriod(period: period, anchor: anchor, delta: delta)
        days = book.days(period: period, anchor: anchor)
        refreshShown()
        refreshInsights()
    }

    var canShift: Bool { period != .all }

    /// "December 2026", "Dec 1 – 7", "Last 30 days"...
    var periodTitle: String { title(of: period, around: anchor) }

    /// The name of `period` around `anchor`.
    func title(of period: Period, around anchor: Day) -> String {
        switch period {
        case .all:
            return String(localized: "All")
        case .lastDays(let n):
            return String(localized: "Last \(Int(n)) days")
        default:
            guard let range = book.periodRange(period: period, anchor: anchor), range.count == 2 else {
                return ""
            }
            let first = range[0].date
            let last = range[1].date
            switch period {
            case .day:
                return first.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            case .week:
                return (first..<last).formatted(.interval.day().month(.abbreviated))
            case .year:
                return first.formatted(.dateTime.year())
            default:
                return first.formatted(.dateTime.month(.wide).year())
            }
        }
    }

    // MARK: Settings

    func setCurrency(_ index: UInt8) {
        try? book.setCurrency(index: index)
        reload()
    }

    func setDefaultCategory(_ kind: MoveKind, _ category: UInt16) {
        run { try $0.setDefaultCategory(kind: kind, category: category) }
    }

    func setAccent(_ index: UInt8) {
        try? book.setAccent(accent: index)
        reload()
    }

    /// Makes `color` the app's own accent.
    func setAccent(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }
        try? book.setAccentRgb(red: byte(r), green: byte(g), blue: byte(b))
        reload()
    }

    func setDefaultWallet(_ kind: MoveKind, _ wallet: UInt16) {
        run { try $0.setDefaultWallet(kind: kind, wallet: wallet) }
    }

    func setDefaultTransferTo(_ wallet: UInt16) {
        run { try $0.setDefaultTransferTo(wallet: wallet) }
    }

    /// The wallet a new transfer from `from` reaches: the one picked for
    /// transfers, or else the first other.
    func transferTo(from: UInt16) -> UInt16 {
        if let w = book.defaultTransferTo(), w != from { return w }
        return wallets.first(where: { $0.index != from })?.index ?? from
    }

    func setLocked(_ on: Bool) {
        run { try $0.setLocked(locked: on) }
    }

    func setAdjustmentsOutOfBudget(_ out: Bool) {
        run { try $0.setAdjustmentsOutOfBudget(out: out) }
    }

    // MARK: Recurring

    /// Makes the repeating movements that fell due since the app was last
    /// open, each on its own day. On launch and whenever the app comes back.
    func catchUp() {
        let made = (try? book.catchUp()) ?? 0
        if made > 0 { reload() }
    }

    func recurringInfo(_ index: UInt16) -> RecurringInfo? {
        recurring.first { $0.index == index }
    }

    /// Replaces all the data with a backup's; the error message if it
    /// failed (and then nothing changed).
    func restore(_ data: Data) -> String? {
        let error = run { try $0.restore(data: data) }
        if error == nil {
            // What the filter kept may not exist in the backup.
            setFilter(MovementFilter())
            // Its repeating movements, up to today.
            catchUp()
        }
        return error
    }

    /// Puts the wallets in their new order after a drag in the list.
    func moveWallets(from source: IndexSet, to destination: Int) {
        var order = wallets.map(\.index)
        order.move(fromOffsets: source, toOffset: destination)
        run { try $0.reorderWallets(order: order) }
    }

    /// The user's name for a group, or its default one, translated.
    func groupName(_ index: UInt8) -> String {
        let custom = groups.first { $0.index == index }?.name ?? ""
        return custom.isEmpty ? Look.groupName(index) : custom
    }

    /// The categories split by type, in the order `categories` has them
    /// (by type, "Other" last).
    var categoryGroups: [CategorySection] { categoryGroups(matching: "") }

    /// As `categoryGroups`, only the categories whose name, or their type's,
    /// has `search` in it (ignoring case and accents).
    func categoryGroups(matching search: String) -> [CategorySection] {
        let search = search.trimmingCharacters(in: .whitespaces)
        var sections: [CategorySection] = []
        for c in categories {
            if !search.isEmpty,
               !c.name.localizedStandardContains(search),
               !groupName(c.group).localizedStandardContains(search) {
                continue
            }
            if sections.last?.group == c.group {
                sections[sections.count - 1].categories.append(c)
            } else {
                sections.append(CategorySection(group: c.group, categories: [c]))
            }
        }
        return sections
    }

    func category(_ index: UInt16) -> CategoryInfo? {
        categories.first { $0.index == index }
    }

    func groupColor(_ index: UInt8) -> Color {
        color(groups.first { $0.index == index }?.color ?? 0)
    }

    /// The user's color at `index`; gray if it is gone.
    func color(_ index: UInt8) -> Color {
        colors.first { $0.index == index }.map { Color(hex: $0.rgb) } ?? Color(.systemGray)
    }

    /// `index` if it is one of the user's colors, else their first.
    func existingColor(_ index: UInt8) -> UInt8 {
        colors.contains { $0.index == index } ? index : colors.first?.index ?? 0
    }

    var currency: CurrencyInfo {
        currencies.indices.contains(Int(currencyIndex)) ? currencies[Int(currencyIndex)] : currencies[0]
    }

    // MARK: Changes

    /// Runs a change on the book and reloads; the error message if it failed.
    @discardableResult
    func run(_ change: (Book) throws -> Void) -> String? {
        defer { reload() }
        do {
            try change(book)
            return nil
        } catch let error as BookError {
            return error.message
        } catch {
            return error.localizedDescription
        }
    }
}

/// Which movements the list keeps. An empty set keeps them all; sets
/// combine (a movement must pass each one that is not empty).
struct MovementFilter: Equatable {
    var kinds: Set<MoveKind> = []
    /// Category types.
    var groups: Set<UInt8> = []
    var categories: Set<UInt16> = []
    /// A transfer passes if it leaves or reaches one of them.
    var wallets: Set<UInt16> = []

    var isEmpty: Bool { kinds.isEmpty && groups.isEmpty && categories.isEmpty && wallets.isEmpty }

    func keeps(_ m: Movement) -> Bool {
        if !kinds.isEmpty && !kinds.contains(m.kind) { return false }
        if !groups.isEmpty && !(m.category.map { groups.contains($0.group) } ?? false) { return false }
        if !categories.isEmpty && !(m.category.map { categories.contains($0.index) } ?? false) { return false }
        if !wallets.isEmpty && !wallets.contains(m.from.index) && !(m.to.map { wallets.contains($0.index) } ?? false) {
            return false
        }
        return true
    }
}

/// The categories of one type.
struct CategorySection {
    let group: UInt8
    var categories: [CategoryInfo]
}

extension Day {
    init(_ date: Date) {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        self.init(year: Int32(c.year ?? 1970), month: UInt32(c.month ?? 1), day: UInt32(c.day ?? 1))
    }

    /// Midnight of this day, in local time.
    var date: Date {
        let parts = DateComponents(year: Int(year), month: Int(month), day: Int(day))
        return Calendar.current.date(from: parts) ?? .now
    }
}
