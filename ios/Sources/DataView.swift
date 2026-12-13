import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A Tally backup (`.tally`), declared in Info.plist.
    static let tallyBackup = UTType(exportedAs: "io.github.4phr0d1t3.tally.backup")
}

/// Backing up, restoring and exporting, with the system's own dialogs: save
/// to Files or iCloud Drive, and pick from them.
struct DataPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var export: ExportFile?
    @State private var picking = false
    /// A backup read and checked for size, waiting for the user to confirm.
    @State private var restoring: Data?
    @State private var restored = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button("Back up", systemImage: "externaldrive") { backUp() }
                Button("Restore a backup", systemImage: "clock.arrow.circlepath") { picking = true }
                    // Its own view: two file dialogs on one view clash.
                    .fileImporter(isPresented: $picking, allowedContentTypes: [.tallyBackup]) { picked($0) }
            } footer: {
                Text("A backup is one file with all your data. Keep it in Files or iCloud Drive; restoring one replaces everything in the app.")
            }
            Section {
                Button("Export movements (CSV)", systemImage: "tablecells") { exportCSV() }
            } footer: {
                Text("Every movement, for Numbers or Excel.")
            }
        }
        .navigationTitle("Backup and export")
        .navigationBarBackButtonHidden(nav.rail)
        .fileExporter(
            isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } }),
            document: export,
            contentType: export?.type ?? .data,
            defaultFilename: export?.name
        ) { result in
            if case .failure(let e) = result { error = e.localizedDescription }
        }
        .alert(
            "Restore this backup?",
            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Restore", role: .destructive) {
                if let data = restoring {
                    error = store.restore(data)
                    restored = error == nil
                }
            }
        } message: {
            Text("Everything in the app is replaced by what the backup has. This can't be undone.")
        }
        .alert("Backup restored", isPresented: $restored) {
            Button("OK", role: .cancel) {}
        }
        .errorAlert($error)
    }

    private func backUp() {
        do {
            let data = try store.book.backup()
            // "2026-12-13.tally": the extension comes from the type.
            export = ExportFile(data: data, type: .tallyBackup, name: Self.today(store))
        } catch let e as BookError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func picked(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            // Files outside the app are lent for as long as this lasts.
            let lent = url.startAccessingSecurityScopedResource()
            defer { if lent { url.stopAccessingSecurityScopedResource() } }
            do {
                restoring = try Data(contentsOf: url)
            } catch {
                self.error = error.localizedDescription
            }
        case .failure(let e):
            error = e.localizedDescription
        }
    }

    private func exportCSV() {
        let text = MovementsCSV(store: store).text
        export = ExportFile(data: Data(text.utf8), type: .commaSeparatedText, name: Self.today(store))
    }

    /// "2026-12-12", for file names.
    private static func today(_ store: Store) -> String {
        MovementsCSV.iso(store.book.today())
    }
}

/// What a file dialog saves: its bytes, type and name. The dialog only
/// writes the types listed here, and takes the file's extension from them:
/// with just `.data` the files came out with none.
struct ExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.tallyBackup, .commaSeparatedText] }
    static var writableContentTypes: [UTType] { [.tallyBackup, .commaSeparatedText] }
    let data: Data
    var type: UTType = .data
    var name = ""

    init(data: Data, type: UTType, name: String) {
        self.data = data
        self.type = type
        self.name = name
    }

    init(configuration: ReadConfiguration) {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Every movement, oldest first, as a spreadsheet: date, kind, name,
/// amount (expenses negative, with a point for cents), category, type and
/// wallets, in the user's language.
struct MovementsCSV {
    let store: Store

    var text: String {
        var lines = [
            row([
                String(localized: "Date"), String(localized: "Kind"), String(localized: "Name"),
                String(localized: "Amount"), String(localized: "Category"), String(localized: "Type"),
                String(localized: "Wallet"), String(localized: "To wallet"),
            ])
        ]
        let days = store.book.days(period: .all, anchor: store.book.today())
        for day in days.reversed() {
            for m in day.movements.reversed() {
                let kind = switch m.kind {
                case .expense: String(localized: "Expense")
                case .income: String(localized: "Income")
                case .transfer: String(localized: "Transfer")
                }
                lines.append(row([
                    Self.iso(m.date), kind, m.name,
                    Self.amount(m.kind == .expense ? -m.amountCents : m.amountCents),
                    m.category?.name ?? "", m.category.map { store.groupName($0.group) } ?? "",
                    m.from.name, m.to?.name ?? "",
                ]))
            }
        }
        // The mark tells Excel it is UTF-8, so accents read right.
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    private func row(_ fields: [String]) -> String {
        fields.map { f in
            f.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
                ? "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                : f
        }.joined(separator: ",")
    }

    /// "-1234.50": cents with integers only.
    static func amount(_ cents: Int64) -> String {
        let a = cents.magnitude
        let fraction = a % 100
        return (cents < 0 ? "-" : "") + "\(a / 100)." + (fraction < 10 ? "0" : "") + "\(fraction)"
    }

    /// "2026-12-12".
    static func iso(_ d: Day) -> String {
        func two(_ n: UInt32) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "\(d.year)-\(two(d.month))-\(two(d.day))"
    }
}
