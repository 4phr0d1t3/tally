import AppIntents

/// "Add movement" in the Shortcuts app: an expense or income with the
/// default wallet and category, without opening Tally. The Wallet
/// automation (trigger "Transaction") can hand it the amount and merchant.
struct AddMovementIntent: AppIntent {
    static let title: LocalizedStringResource = "Add movement"
    static let description = IntentDescription(
        "Adds an expense or income to Tally, with your default wallet and category.")
    static let openAppWhenRun = false

    @Parameter(title: "Kind", default: .expense)
    var kind: IntentKind

    /// Text, so no amount goes through a floating-point number: "350",
    /// "$1,250.50" and "1.250,50 €" all work.
    @Parameter(title: "Amount")
    var amount: String

    @Parameter(title: "Name")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$kind) of \(\.$amount)") {
            \.$name
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let cents = parseCents(text: amount), cents > 0 else {
            throw IntentFailure.amount
        }
        let store = try Shared.opened.get()
        let book = store.book
        let kind: MoveKind = kind == .income ? .income : .expense
        let input = MovementInput(
            kind: kind,
            amountCents: cents,
            name: cutText(text: (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines), max: UInt32(Limits.movementName)),
            category: book.defaultCategory(kind: kind),
            from: book.defaultWallet(kind: kind),
            to: nil,
            date: book.today(),
            outOfBudget: false)
        if let message = store.run({ _ = try $0.addMovement(input: input) }) {
            throw IntentFailure.message(message)
        }
        return .result(dialog: "Added \(book.formatMoney(cents: cents))")
    }
}

enum IntentKind: String, AppEnum {
    case expense, income

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind"
    static let caseDisplayRepresentations: [IntentKind: DisplayRepresentation] = [
        .expense: "Expense",
        .income: "Income",
    ]
}

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case amount
    case message(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .amount: "Enter an amount."
        case .message(let text): "\(text)"
        }
    }
}
