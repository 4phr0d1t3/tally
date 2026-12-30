import SwiftUI
import UIKit

/// How things look. The files store icons and colors as numbers: positions
/// in these lists. Never reorder them; only append.
enum Look {
    /// SF Symbols, by the icon number stored in wallets and categories.
    static let icons = [
        "shippingbox.fill",            // 0 box
        "wallet.bifold.fill",          // 1 wallet
        "creditcard.fill",             // 2 card
        "building.columns.fill",       // 3 bank
        "banknote.fill",               // 4 cash
        "house.fill",                  // 5 house
        "heart.fill",                  // 6 heart
        "chart.line.uptrend.xyaxis",   // 7 chart
        "centsign.circle.fill",        // 8 coins
        "cart.fill",                   // 9 cart
        "fork.knife",                  // 10 food
        "cup.and.saucer.fill",         // 11 coffee
        "car.fill",                    // 12 car
        "tram.fill",                   // 13 train
        "parkingsign",                 // 14 parking
        "film.fill",                   // 15 cinema
        "figure.bowling",              // 16 bowling
        "8.circle.fill",               // 17 billiards
        "music.note",                  // 18 music
        "play.tv.fill",                // 19 play
        "pills.fill",                  // 20 pill
        "cross.case.fill",             // 21 cross
        "dumbbell.fill",               // 22 dumbbell
        "tshirt.fill",                 // 23 shirt
        "iphone",                      // 24 phone
        "bolt.fill",                   // 25 bolt
        "drop.fill",                   // 26 drop
        "flame.fill",                  // 27 flame
        "wifi",                        // 28 wifi
        "dollarsign",                  // 29 dollar
        "percent",                     // 30 percent
        "wrench.and.screwdriver.fill", // 31 wrench
        "gift.fill",                   // 32 gift
        "airplane",                    // 33 plane
        "book.fill",                   // 34 book
        "arrow.left.arrow.right",      // 35 transfer
        "bag.fill",                     // 36
        "handbag.fill",                 // 37
        "gamecontroller.fill",          // 38
        "tv.fill",                      // 39
        "laptopcomputer",               // 40
        "headphones",                   // 41
        "camera.fill",                  // 42
        "graduationcap.fill",           // 43
        "pencil",                       // 44
        "paintbrush.fill",              // 45
        "scissors",                     // 46
        "hammer.fill",                  // 47
        "bus.fill",                     // 48
        "bicycle",                      // 49
        "fuelpump.fill",                // 50
        "ferry.fill",                   // 51
        "bed.double.fill",              // 52
        "suitcase.fill",                // 53
        "stethoscope",                  // 54
        "pawprint.fill",                // 55
        "leaf.fill",                    // 56
        "lightbulb.fill",               // 57
        "washer.fill",                  // 58
        "sofa.fill",                    // 59
        "figure.and.child.holdinghands", // 60
        "person.2.fill",                // 61
        "wineglass.fill",               // 62
        "birthday.cake.fill",           // 63
        "takeoutbag.and.cup.and.straw.fill", // 64
        "carrot.fill",                  // 65
        "fish.fill",                    // 66
        "figure.run",                   // 67
        "soccerball",                   // 68
        "ticket.fill",                  // 69
        "theatermasks.fill",            // 70
        "popcorn.fill",                 // 71
        "storefront.fill",              // 72
        "briefcase.fill",               // 73
        "doc.text.fill",                // 74
        "chart.pie.fill",               // 75
        "lock.fill",                    // 76
        "key.fill",                     // 77
        "shield.fill",                  // 78
        "phone.fill",                   // 79
        "envelope.fill",                // 80
        "globe",                        // 81
        "cloud.fill",                   // 82
        "star.fill",                    // 83
        "mug.fill",                     // 84
        "shower.fill",                  // 85
        "eyeglasses",                   // 86
        "basket.fill",                 // 87
        "tag.fill",                    // 88
        "giftcard.fill",               // 89
        "building.2.fill",             // 90
        "tent.fill",                   // 91
        "beach.umbrella.fill",         // 92
        "sun.max.fill",                // 93
        "umbrella.fill",               // 94
        "car.side.fill",               // 95
        "bus.doubledecker.fill",       // 96
        "sailboat.fill",               // 97
        "scooter",                     // 98
        "figure.walk",                 // 99
        "figure.yoga",                 // 100
        "figure.pool.swim",            // 101
        "tennisball.fill",             // 102
        "basketball.fill",             // 103
        "football.fill",               // 104
        "bandage.fill",                // 105
        "syringe.fill",                // 106
        "brain.head.profile",          // 107
        "teddybear.fill",              // 108
        "stroller.fill",               // 109
        "balloon.fill",                // 110
        "party.popper.fill",           // 111
        "music.mic",                   // 112
        "guitars.fill",                // 113
        "paintpalette.fill",           // 114
        "book.closed.fill",            // 115
        "newspaper.fill",              // 116
        "desktopcomputer",             // 117
        "applewatch",                  // 118
        "wrench.adjustable.fill",      // 119
        "refrigerator.fill",           // 120
        "trash.fill",                  // 121
        "tree.fill",                   // 122
        "ev.charger.fill",             // 123
        "cup.and.heat.waves.fill",     // 124
        "comb.fill",                   // 125
        "shoe.fill",                   // 126
        "hanger",                      // 127
        "backpack.fill",               // 128
        "pencil.and.ruler.fill",       // 129
        "chart.bar.fill",              // 130
        "arrow.triangle.2.circlepath", // 131
        "globe.americas.fill",         // 132
        "map.fill",                    // 133
        "antenna.radiowaves.left.and.right", // 134
        "play.rectangle.fill",         // 135
        "cross.fill",                  // 136
        "dog.fill",                    // 137
        "cat.fill",                    // 138
        "bird.fill",                   // 139
        "dollarsign.circle.fill",      // 140
        "eurosign.circle.fill",        // 141
        "sterlingsign.circle.fill",    // 142
        "yensign.circle.fill",         // 143
        "wonsign.circle.fill",         // 144
        "bitcoinsign.circle.fill",     // 145
        "arrow.down.circle.fill",      // 146 money in
        "arrow.up.circle.fill",        // 147 money out
        "dollarsign.arrow.circlepath", // 148 refund
        "arrow.uturn.backward.circle.fill", // 149 return
        "trophy.fill",                 // 150 bonus, prize
        "wallet.pass.fill",            // 151 vouchers
        "hand.raised.fill",            // 152 donations
        "bathtub.fill",                // 153
        "lamp.desk.fill",              // 154
        "medical.thermometer.fill",    // 155
        "cross.vial.fill",             // 156 lab tests
        "eye.fill",                    // 157 optician
        "heart.text.square.fill",      // 158 health insurance
        "box.truck.fill",              // 159 moving, shipping
        "road.lanes",                  // 160 tolls
        "airplane.departure",          // 161
        "sparkles",                    // 162 beauty
        "icloud.fill",                 // 163 storage
        "calendar",                    // 164 installments
        "exclamationmark.triangle.fill", // 165 fines
        "person.fill",                 // 166 paying someone
        "printer.fill",                // 167
        "puzzlepiece.fill",            // 168 hobbies
        "plusminus",                   // 169 balance adjustments
    ]
    static let transferIcon: UInt8 = 35
    static let adjustmentIcon: UInt8 = 169

    /// The colors a new user starts with (0xRRGGBB). Rust keeps the user's
    /// own list from them; wallets and types store a position in it, so
    /// these stay in this order.
    static let defaultColors: [UInt32] = [
        0x636366, 0xE05A5A, 0xF0A04B, 0xE5B93C, 0x4FC785,
        0x42BDB3, 0x5E9FF0, 0x7B7FF0, 0xA98CF0, 0xE88CC4,
        0x8E8E93, 0xAC8E68, 0x4CB8E8, 0x9CC244,
    ]

    /// The tip jar's: the system's pink reads as red, more so under glass.
    static let pink = Color(hex: 0xFF6EB4)

    /// Green and red to write with and to fill buttons: darker in light
    /// mode, where the system's are too pale to read on white (2.2 and 3.6
    /// to 1; the least is 4.5). In dark mode, the system's.
    static let green = Color(light: 0x1E7B34, dark: .systemGreen)
    static let red = Color(light: 0xD70015, dark: .systemRed)
    /// The same for yellow: close to the limit.
    static let amber = Color(light: 0x8A5A00, dark: .systemYellow)

    static func symbol(_ icon: UInt8) -> String {
        icons.indices.contains(Int(icon)) ? icons[Int(icon)] : icons[0]
    }

    /// A balance's color: green above zero (blue for savings), red below.
    static func moneyColor(_ cents: Int64, savings: Bool = false) -> Color {
        cents > 0 ? (savings ? .blue : green) : cents < 0 ? red : .primary
    }

    /// Default names of the category groups, in the order of Rust's `Group`.
    static func groupName(_ index: UInt8) -> String {
        switch index {
        case 1: String(localized: "Housing")
        case 2: String(localized: "Food")
        case 3: String(localized: "Transportation")
        case 4: String(localized: "Entertainment")
        case 5: String(localized: "Health")
        case 6: String(localized: "Shopping")
        case 7: String(localized: "Services")
        case 8: String(localized: "Education")
        case 9: String(localized: "Travel")
        case 10: String(localized: "Income")
        case 11: String(localized: "Savings")
        default: String(localized: "Other")
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    /// One color for light mode and another for dark mode.
    init(light: UInt32, dark: UIColor) {
        let pale = UIColor(Color(hex: light))
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark.resolvedColor(with: $0) : pale })
    }

    /// What reads over this color: white, or black where white would not
    /// reach 4.5 to 1. The system's blue keeps white, as in Apple's buttons.
    var ink: Color {
        let back = UIColor(self)
        return Color(uiColor: UIColor { traits in
            let shown = back.resolvedColor(with: traits)
            let blue = UIColor.systemBlue.resolvedColor(with: traits)
            return shown == blue || 1.05 / (shown.luminance + 0.05) >= 4.5 ? .white : .black
        })
    }

    /// Its name for VoiceOver, in the iPhone's language.
    var spoken: String { UIColor(self).accessibilityName }
}

extension UIColor {
    /// How bright it is, from 0 to 1, as WCAG measures contrast.
    fileprivate var luminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ v: CGFloat) -> CGFloat {
            let v = min(max(v, 0), 1)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}

/// Reduce Motion, from the iPhone's settings: `RootView` keeps it up to date.
enum Motion {
    static var reduced = false

    /// None with Reduce Motion: things change place at once.
    static func calm(_ animation: Animation?) -> Animation? { reduced ? nil : animation }
}

/// `withAnimation`, unless Reduce Motion is on.
func animate<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.calm(animation), body)
}

/// An icon on a colored circle, white or black, whichever reads better.
///
/// `filled: false` is the same icon in its color on a pale circle, for
/// pickers.
struct Badge: View {
    let icon: UInt8
    let color: Color
    /// In lists; the icon keeps its share of the circle at any size.
    var size: CGFloat = 40
    var filled = true

    var body: some View {
        Glyph(name: Look.symbol(icon), size: size)
            .foregroundStyle(filled ? color.ink : color)
            .frame(width: size, height: size)
            .background(filled ? color : color.opacity(0.18), in: Circle())
    }
}

/// An SF Symbol fitted in a square that is a fixed part of its circle, so
/// every icon looks the same size in every circle of the app (badges,
/// pickers, buttons), whatever the symbol's shape.
struct Glyph: View {
    static let ratio: CGFloat = 0.46

    let name: String
    let size: CGFloat

    var body: some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .frame(width: size * Self.ratio, height: size * Self.ratio)
    }
}

extension Defaults {
    /// What the first launch creates, in the user's language.
    static func local() -> Defaults {
        func c(_ name: String.LocalizationValue, _ group: UInt8, _ icon: UInt8) -> DefaultCategory {
            DefaultCategory(name: String(localized: name), group: group, icon: icon)
        }
        return Defaults(
            walletName: String(localized: "Cash"),
            walletIcon: 4,
            walletColor: 4,
            categories: [
                c("Other", 0, 0),
                c("Rent", 1, 5),
                c("Maintenance", 1, 31),
                c("Groceries", 2, 9),
                c("Restaurants", 2, 10),
                c("Coffee", 2, 11),
                c("Uber", 3, 12),
                c("Metro", 3, 13),
                c("Fuel", 3, 27),
                c("Parking", 3, 14),
                c("Cinema", 4, 15),
                c("Bowling", 4, 16),
                c("Billiards", 4, 17),
                c("Concerts", 4, 18),
                c("Streaming", 4, 19),
                c("Pharmacy", 5, 20),
                c("Doctor", 5, 21),
                c("Gym", 5, 22),
                c("Clothing", 6, 23),
                c("Electronics", 6, 24),
                c("Electricity", 7, 25),
                c("Water", 7, 26),
                c("Gas", 7, 27),
                c("Internet", 7, 28),
                c("Phone", 7, 24),
                c("Salary", 10, 29),
                c("Interest", 10, 30),
                c("Savings", 11, 8),
                c("Investments", 11, 7),
            ],
            // Rust's Vec<u8> arrives in Swift as Data. One per group.
            groupColors: Data([10, 11, 6, 2, 9, 1, 8, 3, 5, 12, 13, 4]),
            startingBalanceName: String(localized: "Starting balance"),
            colors: Look.defaultColors,
            adjustmentName: String(localized: "Adjustment"),
            adjustmentIcon: Look.adjustmentIcon)
    }
}
