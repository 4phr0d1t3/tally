import Observation
import SwiftUI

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
    private(set) var results: [DayGroup] = []
    /// Every movement, while searching.
    private var everything: [DayGroup] = []

    /// What the movements list shows.
    var shownDays: [DayGroup] { searching ? results : days }
    private(set) var wallets: [WalletInfo] = []
    private(set) var categories: [CategoryInfo] = []
    private(set) var groups: [GroupInfo] = []
    private(set) var balanceText = ""
    /// Every wallet added up, and split into money, debt and savings.
    private(set) var totals: Totals?
    private(set) var currencyIndex: UInt8 = 0
    private(set) var weekStart: WeekStart = .monday
    /// The app's color for what is chosen or on: 0 the system's, `n` the
    /// palette's `n - 1`.
    private(set) var accentIndex: UInt8 = 0
    var accent: Color { accentIndex == 0 ? .accentColor : Look.color(accentIndex - 1) }
    /// The categories new expenses and new income start with.
    private(set) var defaultExpense: UInt16 = 0
    private(set) var defaultIncome: UInt16 = 0
    let currencies: [CurrencyInfo]

    /// Opens the data in Application Support/Tally, creating it on first
    /// launch in the user's language.
    init() throws {
        let dir = URL.applicationSupportDirectory.appending(path: "Tally", directoryHint: .isDirectory)
        book = try Book.open(dir: dir.path(percentEncoded: false), defaults: Defaults.local())
        anchor = book.today()
        currencies = book.currencies()
        reload()
    }

    func reload() {
        days = book.days(period: period, anchor: anchor)
        wallets = book.wallets()
        categories = book.categories()
        groups = book.groups()
        balanceText = book.balanceText()
        totals = book.totals()
        currencyIndex = book.currencyIndex()
        weekStart = book.weekStart()
        accentIndex = book.accent()
        defaultExpense = book.defaultCategory(kind: .expense) ?? 0
        defaultIncome = book.defaultCategory(kind: .income) ?? 0
        if searching {
            everything = book.days(period: .all, anchor: anchor)
            refreshSearch()
        }
    }

    // MARK: Search

    func startSearch() {
        everything = book.days(period: .all, anchor: anchor)
        query = ""
        results = []
        searching = true
    }

    func endSearch() {
        searching = false
        query = ""
        results = []
        everything = []
    }

    func setQuery(_ text: String) {
        query = text
        refreshSearch()
    }

    /// The days with movements that match, each with the total of those.
    private func refreshSearch() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            results = []
            return
        }
        // "350" finds $350.50 and "1,200" finds $1,200.00: digits only.
        let digits = q.filter(\.isNumber)
        results = everything.compactMap { day in
            let found = day.movements.filter { matches($0, q, digits) }
            guard !found.isEmpty else { return nil }
            let total = found.reduce(Int64(0)) { sum, m in
                switch m.kind {
                case .income: sum + m.amountCents
                case .expense: sum - m.amountCents
                case .transfer: sum
                }
            }
            let text = book.formatMoney(cents: abs(total))
            return DayGroup(
                date: day.date, totalCents: total,
                totalText: total > 0 ? "+" + text : text, movements: found)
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
    }

    func shift(_ delta: Int32) {
        anchor = book.shiftPeriod(period: period, anchor: anchor, delta: delta)
        days = book.days(period: period, anchor: anchor)
    }

    var canShift: Bool { period != .all }

    /// "December 2026", "Dec 1 – 7", "Last 30 days"...
    var periodTitle: String {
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

    func setWeekStart(_ start: WeekStart) {
        try? book.setWeekStart(start: start)
        reload()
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

    func groupColor(_ index: UInt8) -> Color {
        Look.color(groups.first { $0.index == index }?.color ?? 0)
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
