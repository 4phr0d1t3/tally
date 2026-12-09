import StoreKit
import SwiftUI

/// A tip for Tally, with in-app purchases: it unlocks nothing.
struct TipsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var thanked = false

    /// Consumables in App Store Connect, smallest first, with their icons.
    static let tips: [(id: String, icon: String)] = [
        ("io.github.4phr0d1t3.tally.tip.small", "cup.and.saucer.fill"),
        ("io.github.4phr0d1t3.tally.tip.medium", "takeoutbag.and.cup.and.straw.fill"),
        ("io.github.4phr0d1t3.tally.tip.large", "fork.knife"),
        ("io.github.4phr0d1t3.tally.tip.huge", "gift.fill"),
    ]

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .background(Color.pink, in: Circle())
                    Text("Support Tally")
                        .font(.title2.bold())
                    Text("Tally is made by one person, with care. No ads, no accounts, and your money never leaves your iPhone. If it helps you, a tip keeps it growing.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(Self.tips, id: \.id) { tip in
                    ProductView(id: tip.id) {
                        Image(systemName: tip.icon)
                            .font(.title2)
                            .foregroundStyle(.pink)
                    }
                }
            } footer: {
                Text("A one-time tip. It unlocks nothing: all of Tally is free for everyone.")
            }
        }
        .onInAppPurchaseCompletion { _, result in
            if case .success(.success(.verified(let transaction))) = result {
                await transaction.finish()
                thanked = true
            }
        }
        .sensoryFeedback(.success, trigger: thanked) { _, new in new }
        .alert("Thank you!", isPresented: $thanked) {
            Button("OK") { dismiss() }
        } message: {
            Text("Your support means a lot. ❤️")
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
        }
    }
}

/// Finishes the tips StoreKit hands over later (an Ask to Buy approved, a
/// purchase interrupted), so they are not offered again on every launch.
func finishPendingTips() async {
    for await update in Transaction.updates {
        if case .verified(let transaction) = update {
            await transaction.finish()
        }
    }
}
