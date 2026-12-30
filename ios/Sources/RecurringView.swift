import SwiftUI
import UserNotifications

/// Settings' list of the movements that repeat, the soonest first: tap one
/// to edit it, swipe to stop it, + to add one.
struct RecurringView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var stopping: RecurringInfo?
    @State private var confirmStop = false

    var body: some View {
        List {
            ForEach(store.recurring, id: \.index) { r in
                Button {
                    nav.sheet = .recurring(r.index)
                } label: {
                    MovementRow(movement: r.movement, detail: RepeatText.detail(r), notifies: r.notify)
                }
                .tint(.primary)
                .swipeActions {
                    // Not the destructive role: the row would go before
                    // the user confirms.
                    Button("Stop") {
                        stopping = r
                        confirmStop = true
                    }
                    .tint(Look.red)
                }
            }
        }
        .overlay {
            if store.recurring.isEmpty {
                ContentUnavailableView(
                    "No recurring movements",
                    systemImage: "repeat",
                    description: Text("Rent, subscriptions, savings... Choose Repeat when adding a movement, and it's saved by itself on its day."))
            }
        }
        .navigationTitle("Recurring")
        .navigationBarBackButtonHidden(nav.rail)
        .toolbar { PlusItem(nav: nav, sheet: .newRecurring) }
        .alert("Stop repeating?", isPresented: $confirmStop, presenting: stopping) { r in
            Button("Cancel", role: .cancel) {}
            Button("Stop", role: .destructive) {
                store.run { try $0.stopRecurring(index: r.index) }
            }
        } message: { _ in
            Text("The movements it already made stay.")
        }
    }
}

/// How a repeating movement repeats, in words.
enum RepeatText {
    /// "Every month on day 7", "Every Monday", "Every 15 days"...
    static func summary(_ r: RecurringInfo) -> String {
        switch r.repeats {
        case .days(let every):
            return every <= 1 ? String(localized: "Every day") : String(localized: "Every \(Int(every)) days")
        case .weeks(let every, let weekday):
            // The calendar's list starts on Sunday; ours, on Monday.
            let name = Calendar.current.standaloneWeekdaySymbols[Int(weekday) % 7]
            return every <= 1
                ? String(localized: "Every \(name)")
                : String(localized: "Every \(Int(every)) weeks on \(name)")
        case .months(let every, let day):
            if every == 12 {
                let date = r.movement.date.date.formatted(.dateTime.day().month(.wide))
                return String(localized: "Every year on \(date)")
            }
            return every <= 1
                ? String(localized: "Every month on day \(Int(day))")
                : String(localized: "Every \(Int(every)) months on day \(Int(day))")
        }
    }

    /// The rule, and the next day it falls on, on a line of its own.
    static func detail(_ r: RecurringInfo) -> String {
        let next = r.movement.date.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return summary(r) + "\n" + String(localized: "Next: \(next)")
    }
}

/// The notifications of repeating movements: one for each of the next days
/// they fall on, at their time (iOS keeps 64, reminders included). Redone
/// whenever what they show changes.
@MainActor
enum RecurringNotices {
    private static let prefix = "tally.recurring."
    private static let limit: UInt32 = 48
    private static var center: UNUserNotificationCenter { .current() }

    /// 9:00 today: when a new one notifies, and when its movements are made.
    nonisolated static var defaultTime: Date { time(hour: 9, minute: 0) }

    nonisolated static func time(hour: UInt8, minute: UInt8) -> Date {
        Calendar.current.date(bySettingHour: Int(hour), minute: Int(minute), second: 0, of: .now) ?? .now
    }

    /// Asks for permission the first time; false if it is denied.
    static func allow() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// What a repeating movement's notifications show: when it changes,
    /// they are redone.
    nonisolated static func key(_ r: RecurringInfo) -> String {
        let m = r.movement
        return [
            "\(r.index)", "\(m.date.year)-\(m.date.month)-\(m.date.day)", "\(r.notify)",
            "\(r.hour):\(r.minute)", m.name, m.category?.name ?? "", m.amountText,
            m.from.name, m.to?.name ?? "",
        ].joined(separator: "|")
    }

    static func refresh(_ store: Store) async {
        let status = await center.notificationSettings().authorizationStatus
        let allowed = status == .authorized || status == .provisional || status == .ephemeral
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(prefix) }
        let now = Date.now
        var wanted: [String: UNNotificationRequest] = [:]
        if allowed {
            for o in store.book.upcoming(limit: limit) {
                guard let r = store.recurringInfo(o.recurring) else { continue }
                let when = DateComponents(
                    year: Int(o.date.year), month: Int(o.date.month), day: Int(o.date.day),
                    hour: Int(o.hour), minute: Int(o.minute))
                guard let date = Calendar.current.date(from: when), date > now else { continue }
                let id = "\(prefix)\(o.recurring).\(o.date.year)-\(o.date.month)-\(o.date.day)"
                let content = UNMutableNotificationContent()
                content.title = MovementRow.title(of: r.movement)
                content.body = body(of: r.movement)
                content.sound = .default
                wanted[id] = UNNotificationRequest(
                    identifier: id, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
            }
        }
        // Today's stay while it still notifies: opening the app before its
        // time already made the movement, and the notice is still due.
        let today = Day(now)
        let todays = ".\(today.year)-\(today.month)-\(today.day)"
        let notifying = Set(store.recurring.filter(\.notify).map(\.index))
        let stale = pending.filter { id in
            if wanted[id] != nil { return false }
            if allowed, id.hasSuffix(todays), let i = index(of: id), notifying.contains(i) { return false }
            return true
        }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        // The same identifier replaces what is pending: always up to date.
        for request in wanted.values {
            try? await center.add(request)
        }
    }

    /// "$350.00 · Debit card", "($100.00) · Debit card → Savings".
    private static func body(of m: Movement) -> String {
        let wallets = m.kind == .transfer ? "\(m.from.name) → \(m.to?.name ?? "")" : m.from.name
        return "\(m.amountText) · \(wallets)"
    }

    private static func index(of id: String) -> UInt16? {
        UInt16(id.dropFirst(prefix.count).prefix { $0 != "." })
    }
}
