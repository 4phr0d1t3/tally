import Combine
import SwiftUI
import UIKit

enum Tab: Hashable, CaseIterable {
    case movements, insights, budgets, wallets, settings

    var title: LocalizedStringKey {
        switch self {
        case .movements: "Movements"
        case .wallets: "Wallets"
        case .budgets: "Budgets"
        case .insights: "Insights"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .movements: "list.bullet"
        case .wallets: "wallet.bifold"
        case .budgets: "target"
        case .insights: "chart.bar.xaxis"
        case .settings: "gearshape"
        }
    }

    /// The Duo open and sideways shows two pages at once (`Nav.wide`): the
    /// one on the left names the pair, and the other goes with it.
    var front: Tab {
        switch self {
        case .insights: .movements
        case .wallets: .budgets
        default: self
        }
    }

    /// The page to its right there; Settings splits by itself.
    var partner: Tab? {
        switch self {
        case .movements: .insights
        case .budgets: .wallets
        default: nil
        }
    }
}

/// Pages pushed inside Settings.
enum Page: Hashable {
    case defaults, categories, appColor, reminders, recurring, colors, data
}

/// The forms, shown as sheets.
enum Sheet: Identifiable, Hashable {
    case newMovement, editMovement(UInt64)
    /// A movement that repeats: a new one (repeating every month to start
    /// with), or one to edit by its index.
    case newRecurring, recurring(UInt16)
    case newWallet, editWallet(WalletInfo)
    case newCategory, editCategory(CategoryInfo)
    case editGroup(GroupInfo)
    case filters
    /// A category's amount in the budget, and its movements there.
    case plan(PlanTarget), budgetMovements(BudgetLine)
    /// A day's movements, from the Insights calendar.
    case dayMovements(Day)
    /// A reminder; `nil` for a new one.
    case reminder(Reminder?)
    /// The tip jar.
    case tips
    /// One of the user's colors; `nil` adds one.
    case color(UInt8?)
    /// What was archived, to bring it back.
    case archivedWallets

    var id: Self { self }
}

/// Where the user is: the tab, the pages pushed, the open sheet.
@Observable
final class Nav {
    var tab: Tab = .movements
    /// Bumped after a scrolled tab is left: it is built again, so it opens
    /// at the top.
    var builds: [Tab: Int] = [:]
    /// The pages scrolled since they were built. No view shows it.
    @ObservationIgnored var scrolled: Set<Tab> = []
    var settingsPath: [Page] = []
    var sheet: Sheet?
    /// iPhone Duo: the system's bars stand on the right, and ours join them
    /// in that column.
    var rail = false
    /// Middle of that column, in screen coordinates.
    var railCenterX: CGFloat = 0
    /// Where its first button starts: under the system's indicators.
    var railTop: CGFloat = 0
    var screenHeight: CGFloat = 0
    /// Split View on the Duo's left: no column from the system, so one of
    /// our own this wide is kept clear, mirrored on the left (0 otherwise).
    var reserved: CGFloat = 0
    var railOnLeft: Bool { reserved > 0 }

    /// The Duo open, sideways and with the whole screen: two pages side by
    /// side, the left one this wide, so they part at the fold (0 otherwise).
    var leftWidth: CGFloat = 0
    var wide: Bool { leftWidth > 0 }

    /// The rail's tabs, and the one chosen: a pair counts as its left page.
    /// `tab` is still the page last used, the one left when the Duo closes.
    var railTabs: [Tab] { wide ? Tab.allCases.filter { $0.front == $0 } : Tab.allCases }
    var front: Tab { wide ? tab.front : tab }

    /// Whether the page is on screen.
    func shows(_ page: Tab) -> Bool { page == tab || (wide && page.front == tab.front) }

    /// The user touched this page of the two.
    func used(_ page: Tab) {
        if wide && tab != page && tab.front == page.front { tab = page }
    }

    /// The page of Settings on screen; side by side there is always one.
    var page: Page? { settingsPath.last ?? (wide ? .defaults : nil) }

    /// A choice pushed in Settings put its own buttons in the column.
    var columnTaken = false

    /// What **+** opens here, if anything.
    var plus: Sheet? {
        switch front {
        case .movements: .newMovement
        case .wallets: .newWallet
        // Side by side, the wallets' next to it.
        case .budgets: wide ? .newWallet : nil
        case .insights: nil
        case .settings:
            switch page {
            case .categories: .newCategory
            case .reminders: .reminder(nil)
            case .recurring: .newRecurring
            case .colors: .color(nil)
            default: nil
            }
        }
    }

    var canGoBack: Bool { tab == .settings && !settingsPath.isEmpty && !wide }

    /// Wallets: dragging rows into another order.
    var reordering = false

    /// Settings, Categories: the search the rail opens, and its text.
    var categorySearching = false
    /// Insights: arranging the cards.
    var insightsEditing = false
    var categoryQuery = ""
    var onCategories: Bool { tab == .settings && page == .categories }

    func back() {
        if !settingsPath.isEmpty { settingsPath.removeLast() }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.horizontalSizeClass) private var across
    @Environment(\.verticalSizeClass) private var down
    @State private var nav = Nav()
    @State private var railWidth: CGFloat = 0
    /// Builds again the pages left behind, once the user stays on one.
    @State private var tidying: Task<Void, Never>?
    /// The column's width the last time the system gave one: what Split
    /// View on the left keeps clear.
    @AppStorage("railWidth") private var learnedRailWidth: Double = 0
    private static let statusShift: CGFloat = 6.5
    /// How far left of the column's middle the system centers its status;
    /// none where there is no status to line up with.
    private var shift: CGFloat { nav.reserved > 0 ? 0 : Self.statusShift }

    var body: some View {
        Group {
            if nav.rail {
                // Every page stays built, and only the current one shows, as
                // in Apple's TabView: switching costs nothing (building a page
                // on release made the rail's animation stutter). A scrolled one
                // left behind is built again, hidden, to open at the top.
                ZStack {
                    ForEach(nav.railTabs, id: \.self) { tab in
                        let shown = tab == nav.front
                        RailPage(tab: tab)
                            .opacity(shown ? 1 : 0)
                            // At once: a fade showed both pages half
                            // transparent, which looked like the app dimming.
                            .animation(nil, value: nav.front)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                }
                .safeAreaPadding(.leading, nav.reserved)
                .overlay {
                    // Placed in screen coordinates, centered under the
                    // system's time and indicators, which sit a little left
                    // of the column's middle (measured on the device; iOS
                    // does not report it).
                    GeometryReader { screen in
                        Rail(top: nav.railTop)
                            .frame(width: railWidth, height: screen.size.height)
                            .position(
                                x: nav.railOnLeft ? railWidth / 2 : screen.size.width - railWidth / 2 - shift,
                                y: screen.size.height / 2)
                    }
                    .ignoresSafeArea()
                }
            } else {
                TabLayout()
            }
        }
        .environment(nav)
        .onChange(of: nav.tab) { left, _ in
            // Only once the user stays on a page: building the ones left
            // behind while switching quickly made the rail stutter. Only
            // the scrolled ones, one at a time, and none on screen.
            if #unavailable(iOS 18) { nav.scrolled.insert(left) }
            tidying?.cancel()
            tidying = Task {
                try? await Task.sleep(for: .seconds(1))
                for page in Tab.allCases where nav.scrolled.contains(page) {
                    if Task.isCancelled { return }
                    if nav.shows(page) { continue }
                    nav.scrolled.remove(page)
                    nav.builds[page, default: 0] += 1
                    try? await Task.sleep(for: .milliseconds(150))
                }
                if Task.isCancelled { return }
                if !nav.shows(.settings) && !nav.settingsPath.isEmpty { nav.settingsPath = [] }
            }
        }
        // Read here, where a change of color redraws the screen.
        .tint(store.accent)
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { measure(g.safeAreaInsets, size: g.size) }
                    .onChange(of: g.safeAreaInsets) { _, new in measure(new, size: g.size) }
                    .onChange(of: g.size) { _, new in measure(g.safeAreaInsets, size: new) }
                    .onChange(of: across) { measure(g.safeAreaInsets, size: g.size) }
                    .onChange(of: down) { measure(g.safeAreaInsets, size: g.size) }
            }
        }
        .sheet(item: $nav.sheet) { sheet in
            SheetView(sheet: sheet)
                .safeAreaPadding(.leading, nav.reserved)
                .environment(nav)
                .tint(store.accent)
        }
    }

    /// Where the system's time and indicators end in the column, from the
    /// top of the screen: the lower of what iOS reports for its status bar
    /// and the bottom measured on the device (unfolded, the column has no
    /// Dynamic Island above them). Unfolded, iOS reports a bar that ends
    /// above the wifi, so its value alone is not enough.
    private static func statusBottom(screenWidth: CGFloat) -> CGFloat {
        // Unfolded screenshots are at about 2x, folded ones at 3x.
        let measured: CGFloat = screenWidth >= 600 ? 112 : 157
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        if let frame = scene?.statusBarManager?.statusBarFrame,
           frame.height > 0, frame.width > 0, frame.width < screenWidth / 3 {
            return max(frame.maxY, measured)
        }
        return measured
    }

    /// The rail goes where the safe area is wider on the right than on the
    /// left: the Dynamic Island standing on the right side.
    ///
    /// In Split View on the left of the Duo the system gives no column (its
    /// status is on the other app's side): the app keeps one as wide as the
    /// last it had, and the same layout as on the right.
    ///
    /// Folded and sideways the screen is too short for the rail (its buttons
    /// went over the system's indicators and its tabs past the edge): there,
    /// Apple's own bars, which iOS also stands in the column.
    private func measure(_ insets: EdgeInsets, size: CGSize) {
        let window = size.width + insets.leading + insets.trailing
        let height = size.height + insets.top + insets.bottom
        // Turning or folding, iOS can still report the screen before: one of
        // another height is not this window's, even in Split View.
        let reported = Self.scene?.screen.bounds.size
        let screenWidth = reported.map { abs($0.height - height) < 2 ? $0.width : window } ?? window
        let systemColumn = insets.trailing > insets.leading + 8 && height >= Self.railHeight
        let leftSplit = !systemColumn && learnedRailWidth > 0 && height >= Self.railHeight
            && window < screenWidth - 1 && Self.windowEndsBeforeScreen()
        if systemColumn { learnedRailWidth = Double(insets.trailing) }
        railWidth = systemColumn ? insets.trailing : leftSplit ? CGFloat(learnedRailWidth) : 0
        nav.reserved = leftSplit ? railWidth : 0
        nav.rail = systemColumn || leftSplit
        nav.railCenterX = leftSplit ? railWidth / 2 : window - railWidth / 2 - shift
        // As on the right: the whole screen's width tells folded from not.
        nav.railTop = Self.statusBottom(screenWidth: screenWidth) + 14
        nav.screenHeight = height
        // Two pages side by side: only the Duo open (its inner display is
        // regular both ways; no other iPhone is), sideways, and not in
        // Split View. They part at the middle of the screen, the fold.
        let open = across == .regular && down == .regular
        let whole = window >= screenWidth - 1
        let sideways = window > height
        nav.leftWidth = systemColumn && open && whole && sideways ? window / 2 - insets.leading : 0
    }

    private static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
    }

    /// The least a screen measures, top to bottom, for the rail: the Duo
    /// folded is about 678 points upright and 466 sideways, and open and
    /// sideways about 669.
    private static let railHeight: CGFloat = 560

    /// The app's window stops short of the screen's right edge: Split View,
    /// with the app on the left.
    private static func windowEndsBeforeScreen() -> Bool {
        guard let scene, let window = scene.windows.first else { return false }
        let frame = window.convert(window.bounds, to: scene.screen.coordinateSpace)
        return frame.maxX < scene.screen.bounds.width - 1
    }
}

/// Apple's tab bar, at the bottom.
struct TabLayout: View {
    @Environment(Nav.self) private var nav

    var body: some View {
        @Bindable var nav = nav
        TabView(selection: $nav.tab) {
            ForEach(Tab.allCases, id: \.self) { tab in
                TabPage(tab: tab)
                    .id(nav.builds[tab, default: 0])
                    .tabItem { Label(tab.title, systemImage: tab.icon) }
                    .tag(tab)
            }
        }
    }
}

/// A page of the rail; on the Duo open and sideways, with its pair.
struct RailPage: View {
    @Environment(Nav.self) private var nav
    let tab: Tab

    var body: some View {
        if nav.wide, let partner = tab.partner {
            SideBySide {
                page(tab)
            } right: {
                page(partner)
            }
        } else {
            page(tab)
        }
    }

    private func page(_ tab: Tab) -> some View {
        TabPage(tab: tab).id(nav.builds[tab, default: 0])
    }
}

/// Two pages that part at the fold, each scrolling on its own.
struct SideBySide<Left: View, Right: View>: View {
    @Environment(Nav.self) private var nav
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        HStack(spacing: 0) {
            left
                .frame(width: nav.leftWidth)
                .environment(\.besideAnother, true)
            right
        }
        .background(Color(.systemGroupedBackground), ignoresSafeAreaEdges: .all)
    }
}

private struct BesideAnotherKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The left one of two pages: its right edge is the fold, not the
    /// Duo's column.
    var besideAnother: Bool {
        get { self[BesideAnotherKey.self] }
        set { self[BesideAnotherKey.self] = newValue }
    }
}

extension View {
    /// Side by side, a tap or a scroll here makes this page the one in use:
    /// the one that stays when the Duo closes or turns.
    func marksUse(of tab: Tab) -> some View {
        modifier(MarksUse(tab: tab))
    }
}

private struct MarksUse: ViewModifier {
    @Environment(Nav.self) private var nav
    let tab: Tab

    func body(content: Content) -> some View {
        let tapped = content
            .simultaneousGesture(
                TapGesture().onEnded { nav.used(tab) },
                including: nav.wide ? .all : .subviews)
        if #available(iOS 18, *) {
            tapped.onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    nav.used(tab)
                    nav.scrolled.insert(tab)
                }
            }
        } else {
            tapped
        }
    }
}

struct TabPage: View {
    let tab: Tab

    var body: some View {
        switch tab {
        case .movements: MovementsView()
        case .wallets: WalletsView()
        case .budgets: BudgetsView()
        case .insights: InsightsView()
        case .settings: SettingsView()
        }
    }
}

/// The right column on iPhone Duo: **+** and back when they apply, right
/// under the system's indicators, and the tabs at the bottom. Sizes match
/// the system's own buttons in that column. With two pages side by side, it
/// has the buttons of both.
struct Rail: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// Where the first button starts, from the top of the screen.
    let top: CGFloat
    private static let bottom: CGFloat = 38
    @State private var buttonsHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 12) {
            // A choice pushed in Settings has its own here, back included.
            if !(nav.tab == .settings && nav.columnTaken && nav.sheet == nil) {
                VStack(spacing: 12) { buttons }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
            }
            Spacer(minLength: 0)
            RailTabs(room: nav.screenHeight - top - buttonsHeight - 24 - Self.bottom)
        }
        // From the screen's edges.
        .padding(.top, top)
        .padding(.bottom, Self.bottom)
        .animation(.default, value: nav.plus)
        .animation(.default, value: nav.canGoBack)
    }

    @ViewBuilder private var buttons: some View {
        if let sheet = nav.plus {
            RoundButton(systemImage: "plus", label: "Add") {
                nav.used(sheet == .newWallet ? .wallets : nav.front)
                nav.sheet = sheet
            }
        }
        if nav.tab == .settings && (nav.wide || nav.settingsPath.isEmpty) {
            RoundButton(systemImage: "heart.fill", label: "Support Tally", tint: Look.pink) { nav.sheet = .tips }
        }
        if nav.shows(.movements) {
            MovementSearchButton().marksUse(of: .movements)
            MovementFilterButton().marksUse(of: .movements)
        }
        if nav.onCategories {
            CategorySearchButton()
        }
        if nav.canGoBack {
            RoundButton(systemImage: "chevron.left", label: "Back") { nav.back() }
        }
        if nav.shows(.wallets) {
            ReorderButton(round: true).marksUse(of: .wallets)
            if !store.archivedWallets.isEmpty {
                ArchivedButton(sheet: .archivedWallets, round: true).marksUse(of: .wallets)
            }
        }
        if nav.shows(.budgets) {
            EditBudgetButton().marksUse(of: .budgets)
        }
        if nav.shows(.insights) {
            InsightsLayoutButton(round: true).marksUse(of: .insights)
        }
    }
}

/// The tabs, as icons. A tap picks one. Holding the thumb on them lifts the
/// bar and a glass lens follows the finger, picking where it is let go;
/// held still for most of a second, each name shows under its icon.
///
/// The selection is a circle with the same margin on every side, so the
/// bar's round ends are concentric with it.
struct RailTabs: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    /// How tall it can get with the names showing, without pushing the
    /// buttons above it.
    let room: CGFloat
    @State private var pressing = false
    @State private var hovered: Tab?
    @State private var showLabels = false
    @State private var hold: Task<Void, Never>?
    /// One tick per haptic: the touch, then each tab the finger moves to.
    @State private var ticks = 0

    /// The selection circle; the bar is this plus the margin on each side:
    /// as wide as the system's buttons in this column.
    private let item: CGFloat = 42
    private let margin: CGFloat = 3
    private let gap: CGFloat = 8
    private var tabs: [Tab] { nav.railTabs }
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.75)

    private var itemHeight: CGFloat {
        guard showLabels else { return item }
        let count = CGFloat(tabs.count)
        return max(item, min(58, (room - margin * 2 - gap * (count - 1)) / count))
    }
    private var pitch: CGFloat { itemHeight + gap }

    var body: some View {
        let current = hovered ?? nav.front
        let y = CGFloat(tabs.firstIndex(of: current) ?? 0) * pitch
        ZStack(alignment: .top) {
            if !pressing {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: item, height: itemHeight)
                    .offset(y: y)
                    .transition(.opacity)
            }
            VStack(spacing: gap) {
                ForEach(tabs, id: \.self) { tab in
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .symbolVariant(tab == nav.front ? .fill : .none)
                            .font(.title3)
                        if showLabels {
                            Text(tab.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .top)))
                        }
                    }
                    .foregroundStyle(tab == current ? store.accent : Color.primary)
                    .frame(width: item, height: itemHeight)
                }
            }
            if pressing {
                // Past the selection by the same amount on every side.
                Lens()
                    .frame(width: item + 12, height: itemHeight + 12)
                    .offset(y: y - 6)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(margin)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !pressing {
                        ticks += 1
                        withAnimation(spring) { pressing = true }
                        hold = Task {
                            try? await Task.sleep(for: .milliseconds(800))
                            if !Task.isCancelled && pressing {
                                withAnimation(spring) { showLabels = true }
                            }
                        }
                    }
                    let under = tab(at: drag.location.y)
                    if under != hovered {
                        if hovered != nil { ticks += 1 }
                        withAnimation(spring) { hovered = under }
                    }
                }
                .onEnded { drag in
                    hold?.cancel()
                    // Let go far to the left: changed their mind.
                    let picked = drag.location.x > -item ? tab(at: drag.location.y) : nav.front
                    // The page switches at once; the rail springs back.
                    var now = Transaction()
                    now.disablesAnimations = true
                    withTransaction(now) { pick(picked) }
                    withAnimation(spring) {
                        pressing = false
                        hovered = nil
                        showLabels = false
                    }
                })
        // Not interactive: the press is handled here, and the system's own
        // bounce fought with it on release.
        .glass(Capsule(), interactive: false)
        .scaleEffect(pressing ? 1.06 : 1)
        .sensoryFeedback(.selection, trigger: ticks)
        .accessibilityElement(children: .ignore)
        .accessibilityRepresentation {
            VStack {
                ForEach(tabs, id: \.self) { tab in
                    Button {
                        pick(tab)
                    } label: {
                        Text(tab.title)
                        if nav.wide, let partner = tab.partner { Text(partner.title) }
                    }
                    .accessibilityAddTraits(tab == nav.front ? .isSelected : [])
                }
            }
        }
    }

    /// Not the one already chosen: of its two pages, the one in use stays.
    private func pick(_ tab: Tab) {
        if tab != nav.front { nav.tab = tab }
    }

    private func tab(at y: CGFloat) -> Tab {
        let i = Int(((y - margin + gap / 2) / pitch).rounded(.down))
        return tabs[min(max(i, 0), tabs.count - 1)]
    }
}

/// The selection while the thumb is down: clear glass over the icons.
struct Lens: View {
    var body: some View {
        if #available(iOS 26, *) {
            Color.clear.glassEffect(.clear, in: Capsule())
        } else {
            Capsule().fill(.ultraThinMaterial)
        }
    }
}

/// Opens and closes the search through every movement; blue while open.
struct MovementSearchButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        RoundButton(
            systemImage: "magnifyingglass", label: "Search",
            tint: store.searching ? store.accent : nil
        ) {
            if store.searching {
                closeMovementSearch(store)
            } else {
                withAnimation { store.startSearch() }
            }
        }
        .accessibilityAddTraits(store.searching ? .isSelected : [])
    }
}

/// Opens the filters; in the app's color while some are on.
struct MovementFilterButton: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        RoundButton(
            systemImage: "line.3.horizontal.decrease", label: "Filters",
            tint: store.filter.isEmpty ? nil : store.accent
        ) {
            nav.sheet = .filters
        }
    }
}

/// Opens and closes the search in Settings' categories; closing also puts
/// the keyboard away and clears the text.
struct CategorySearchButton: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        RoundButton(
            systemImage: "magnifyingglass", label: "Search",
            tint: nav.categorySearching ? store.accent : nil
        ) {
            if nav.categorySearching {
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            withAnimation {
                nav.categorySearching.toggle()
                if !nav.categorySearching { nav.categoryQuery = "" }
            }
        }
        .accessibilityAddTraits(nav.categorySearching ? .isSelected : [])
    }
}

/// Turns the budget's edit mode on and off; in the app's color while on.
struct EditBudgetButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        RoundButton(
            systemImage: "pencil", label: "Edit budget",
            tint: store.budgetEditing ? store.accent : nil
        ) {
            withAnimation { store.budgetEditing.toggle() }
        }
        .accessibilityAddTraits(store.budgetEditing ? .isSelected : [])
    }
}

/// Turns dragging wallets into another order on and off; blue while on.
/// Round in the rail; in a navigation bar, which has a glass of its own, a
/// plain button (filled while on).
struct ReorderButton: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    var round = false

    var body: some View {
        Group {
            if round {
                RoundButton(
                    systemImage: "arrow.up.arrow.down", label: "Reorder",
                    tint: nav.reordering ? store.accent : nil, action: toggle)
            } else {
                Button(
                    "Reorder",
                    systemImage: nav.reordering ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down",
                    action: toggle)
            }
        }
        .accessibilityAddTraits(nav.reordering ? .isSelected : [])
    }

    private func toggle() {
        withAnimation { nav.reordering.toggle() }
    }
}

/// Opens what was archived in a sheet, to bring it back.
struct ArchivedButton: View {
    @Environment(Nav.self) private var nav
    let sheet: Sheet
    var round = false

    var body: some View {
        if round {
            RoundButton(systemImage: "archivebox", label: "Archived") { nav.sheet = sheet }
        } else {
            Button("Archived", systemImage: "archivebox") { nav.sheet = sheet }
        }
    }
}

/// A round glass button, as big as the system's own in the Duo's column.
struct RoundButton: View {
    static let size: CGFloat = 48

    let systemImage: String
    let label: LocalizedStringKey
    /// Filled with this color and a white icon: green saves, red removes.
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(name: systemImage, size: Self.size)
                .foregroundStyle(tint == nil ? Color.primary : Color.white)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle(), tint: tint)
        .accessibilityLabel(Text(label))
    }
}

/// **+** in the navigation bar, when the rail is not there to hold it.
struct PlusItem: ToolbarContent {
    let nav: Nav
    let sheet: Sheet

    var body: some ToolbarContent {
        if !nav.rail {
            ToolbarItem(placement: .primaryAction) {
                Button("Add", systemImage: "plus") { nav.sheet = sheet }
            }
        }
    }
}

extension View {
    /// Liquid Glass on iOS 26, a blurred material before it.
    @ViewBuilder
    func glass<S: Shape>(_ shape: S, interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else if let tint {
            background(tint, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

extension EnvironmentValues {
    /// Whether the buttons can go in the Duo's column from here: not in a
    /// sheet that stops short of it.
    var reachesColumn: Bool {
        get { self[ReachesColumnKey.self] }
        set { self[ReachesColumnKey.self] = newValue }
    }
}

private struct ReachesColumnKey: EnvironmentKey {
    static let defaultValue = true
}

/// What a sheet shows, with its own navigation. Folded, a sheet is as wide
/// as the Duo's screen, and its buttons go in the column; open, iOS centers
/// it, away from the column, and they go in its navigation bar.
struct SheetStack<Content: View>: View {
    @Environment(Nav.self) private var nav
    @ViewBuilder let content: Content
    /// The sheet's right edge, once known.
    @State private var edge: CGFloat?

    private var reaches: Bool {
        guard let edge, !nav.railOnLeft else { return true }
        return edge >= nav.railCenterX + RoundButton.size / 2
    }

    var body: some View {
        NavigationStack { content }
            .environment(\.reachesColumn, reaches)
            .onGeometryChange(for: CGFloat.self) { g in
                g.frame(in: .global).maxX + g.safeAreaInsets.trailing
            } action: { edge = $0 }
    }
}

/// A form in a sheet.
struct SheetView: View {
    let sheet: Sheet

    var body: some View {
        SheetStack {
            switch sheet {
            case .newMovement: MovementForm(editing: nil)
            case .editMovement(let index): MovementForm(editing: index)
            case .newRecurring: MovementForm(editing: nil, repeating: true)
            case .recurring(let index): MovementForm(editing: nil, schedule: index)
            case .newWallet: WalletForm(editing: nil)
            case .editWallet(let wallet): WalletForm(editing: wallet)
            case .newCategory: CategoryForm(editing: nil)
            case .editCategory(let category): CategoryForm(editing: category)
            case .editGroup(let group): GroupForm(group: group)
            case .filters: FiltersView()
            case .plan(let target): PlanForm(target: target)
            case .budgetMovements(let line): BudgetMovements(line: line)
            case .dayMovements(let day): DayMovements(day: day)
            case .reminder(let reminder): ReminderForm(editing: reminder)
            case .tips: TipsView()
            case .color(let index): ColorSheet(index: index)
            case .archivedWallets: ArchivedWallets()
            }
        }
    }
}
