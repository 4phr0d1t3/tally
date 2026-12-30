import SwiftUI
import UserNotifications

/// A reminder the system shows as a notification: some text, repeating
/// every day, every week or every month at a time. iOS keeps them; the app
/// keeps no list of its own.
struct Reminder: Hashable, Identifiable {
    enum Repeat: Hashable {
        case daily
        /// 1 Sunday ... 7 Saturday, as in `Calendar`.
        case weekly(weekday: Int)
        case monthly(day: Int)
    }

    var id = "tally.reminder.\(UUID().uuidString)"
    var text: String
    var repeats: Repeat = .daily
    var hour = 21
    var minute = 0

    fileprivate var components: DateComponents {
        var c = DateComponents(hour: hour, minute: minute)
        switch repeats {
        case .daily: break
        case .weekly(let weekday): c.weekday = weekday
        case .monthly(let day): c.day = day
        }
        return c
    }

    fileprivate init?(_ request: UNNotificationRequest) {
        guard request.identifier.hasPrefix("tally.reminder."),
              let c = (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents
        else { return nil }
        id = request.identifier
        text = request.content.body
        hour = c.hour ?? 21
        minute = c.minute ?? 0
        if let weekday = c.weekday {
            repeats = .weekly(weekday: weekday)
        } else if let day = c.day {
            repeats = .monthly(day: day)
        }
    }

    init(text: String) {
        self.text = text
    }

    /// "Every day at 9:00 PM", "Every Monday at...", "Every month on the 1st at..."
    var summary: String {
        let time = Calendar.current.date(from: DateComponents(hour: hour, minute: minute))?
            .formatted(date: .omitted, time: .shortened) ?? ""
        switch repeats {
        case .daily:
            return String(localized: "Every day at \(time)")
        case .weekly(let weekday):
            let name = Calendar.current.weekdaySymbols[(weekday - 1) % 7]
            return String(localized: "Every \(name) at \(time)")
        case .monthly(let day):
            return String(localized: "Every month on day \(day) at \(time)")
        }
    }
}

/// The reminders iOS holds for the app.
@MainActor
enum Reminders {
    private static var center: UNUserNotificationCenter { .current() }

    static func all() async -> [Reminder] {
        await center.pendingNotificationRequests()
            .compactMap(Reminder.init)
            .sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    /// Asks for permission the first time; false if it is denied.
    static func save(_ reminder: Reminder) async -> Bool {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Tally"
        content.body = reminder.text
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.components, repeats: true)
        center.removePendingNotificationRequests(withIdentifiers: [reminder.id])
        do {
            try await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
            return true
        } catch {
            return false
        }
    }

    static func delete(_ ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}

/// Settings' list of reminders: tap one to edit it, swipe to delete it, +
/// to add one.
struct RemindersView: View {
    @Environment(Nav.self) private var nav
    @State private var list: [Reminder] = []

    var body: some View {
        List {
            ForEach(list) { r in
                Button {
                    nav.sheet = .reminder(r)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text)
                        Text(r.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(.primary)
            }
            .onDelete { offsets in
                Reminders.delete(offsets.map { list[$0].id })
                list.remove(atOffsets: offsets)
            }
        }
        .overlay {
            if list.isEmpty {
                ContentUnavailableView(
                    "No reminders",
                    systemImage: "bell",
                    description: Text("A notice to log the day's expenses, update investments..."))
            }
        }
        .navigationTitle("Reminders")
        .navigationBarBackButtonHidden(nav.rail)
        .toolbar { PlusItem(nav: nav, sheet: .reminder(nil)) }
        .task(id: nav.sheet) {
            // Again after a reminder's sheet closes.
            if nav.sheet == nil { list = await Reminders.all() }
        }
    }
}

/// A reminder's text and when it repeats.
struct ReminderForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let editing: Reminder?

    @State private var reminder = Reminder(text: "")
    @State private var kind = 0
    @State private var weekday = 2
    @State private var day = 1
    @State private var time = Date.now
    @State private var loaded = false
    @State private var denied = false
    @State private var confirmDelete = false
    /// What the form had when it opened.
    @State private var opened: [AnyHashable]?
    @FocusState private var focus: FormField?

    private var written: [AnyHashable] { [reminder.text, kind, weekday, day, time] }
    private var changed: Bool { opened != nil && opened != written }

    private static let suggestions: [String.LocalizationValue] = [
        "Log today's expenses",
        "Update the value of your investments",
        "Review your budget",
    ]

    var body: some View {
        Form {
            Section {
                TextField("Reminder", text: $reminder.text, axis: .vertical)
                    .focused($focus, equals: .name)
                Menu("Suggestions") {
                    ForEach(Self.suggestions.indices, id: \.self) { i in
                        let text = String(localized: Self.suggestions[i])
                        Button(text) { reminder.text = text }
                    }
                }
                .tint(store.accent)
            }
            Section {
                Picker("Repeat", selection: $kind) {
                    Text("Every day").tag(0)
                    Text("Every week").tag(1)
                    Text("Every month").tag(2)
                }
                .tint(.primary)
                if kind == 1 {
                    Picker("Day", selection: $weekday) {
                        ForEach(1...7, id: \.self) { d in
                            Text(Calendar.current.weekdaySymbols[d - 1].localizedCapitalized).tag(d)
                        }
                    }
                    .tint(.primary)
                }
                if kind == 2 {
                    Picker("Day of the month", selection: $day) {
                        ForEach(1...28, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                    }
                    .tint(.primary)
                }
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            }
        }
        .navigationTitle(editing == nil ? "New reminder" : "Reminder")
        .navigationBarTitleDisplayMode(.inline)
        .formControls(
            cancel: { dismiss() }, save: save,
            remove: editing == nil
                ? nil : Removal(icon: "trash", label: "Delete reminder", action: { confirmDelete = true }),
            keyboard: focus != nil, hideKeyboard: { focus = nil },
            changed: changed)
        .alert("Delete this reminder?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let editing { Reminders.delete([editing.id]) }
                dismiss()
            }
        }
        .alert("Notifications are off", isPresented: $denied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Turn on notifications for Tally in the Settings app to get reminders.")
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let r = editing {
                reminder = r
                switch r.repeats {
                case .daily: kind = 0
                case .weekly(let w): kind = 1; weekday = w
                case .monthly(let d): kind = 2; day = d
                }
            } else {
                reminder.text = String(localized: Self.suggestions[0])
            }
            time = Calendar.current.date(from: DateComponents(hour: reminder.hour, minute: reminder.minute)) ?? .now
            opened = written
        }
    }

    private func save() {
        var r = reminder
        r.text = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.text.isEmpty else { return }
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        r.hour = c.hour ?? 21
        r.minute = c.minute ?? 0
        r.repeats = kind == 1 ? .weekly(weekday: weekday) : kind == 2 ? .monthly(day: day) : .daily
        Task {
            if await Reminders.save(r) {
                dismiss()
            } else {
                denied = true
            }
        }
    }
}
