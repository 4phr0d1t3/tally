import SwiftUI

@main
struct TallyApp: App {
    var body: some Scene {
        WindowGroup {
            BridgeCheck()
        }
    }
}

/// Temporary first screen: proves that Rust answers from inside the app,
/// with a book in a throwaway folder so no real data is created yet.
struct BridgeCheck: View {
    @State private var lines: [String] = []

    var body: some View {
        List(lines, id: \.self) { Text($0) }
            .task { lines = Self.check() }
    }

    static func check() -> [String] {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bridge-check", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        let defaults = Defaults(
            walletName: "Cash", walletIcon: 4, walletColor: 4,
            categories: [DefaultCategory(name: "Other", group: 0, icon: 0)],
            // Rust's Vec<u8> arrives in Swift as Data.
            groupColors: Data([10, 11, 6, 2, 9, 1, 8, 3, 5, 12, 13, 4]),
            startingBalanceName: "Starting balance")
        do {
            let book = try Book.open(dir: dir.path, defaults: defaults)
            _ = try book.addWallet(name: "Bank", icon: 3, color: 1, startingCents: 123_456)
            let today = book.today()
            return [
                "Rust OK",
                "Today: \(today.year)-\(today.month)-\(today.day)",
                "Balance: \(book.balanceText())",
                "Wallets: \(book.wallets().map { $0.name }.joined(separator: ", "))",
                "Typed 12345: \(book.formatMoney(cents: typedCents(text: "12345")))",
            ]
        } catch {
            return ["Rust error: \(error)"]
        }
    }
}
