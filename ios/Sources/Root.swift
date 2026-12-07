import Combine
import SwiftUI
import UIKit

enum Tab: Hashable, CaseIterable {
    case movements, wallets, settings

    var title: LocalizedStringKey {
        switch self {
        case .movements: "Movements"
        case .wallets: "Wallets"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .movements: "list.bullet"
        case .wallets: "wallet.bifold"
        case .settings: "gearshape"
        }
    }
}

/// Pages pushed inside Settings.
enum Page: Hashable {
    case categories, types
}

/// The forms, shown as sheets.
enum Sheet: Identifiable, Hashable {
    case newMovement, editMovement(UInt64)
    case newWallet, editWallet(WalletInfo)
    case newCategory, editCategory(CategoryInfo)
    case editGroup(GroupInfo)

    var id: Self { self }
}

/// Where the user is: the tab, the pages pushed, the open sheet.
@Observable
final class Nav {
    var tab: Tab = .movements
    var settingsPath: [Page] = []
    var sheet: Sheet?
    /// iPhone Duo: the system's bars stand on the right, and ours join them
    /// in that column.
    var rail = false
    /// Middle of that column, in screen coordinates.
    var railCenterX: CGFloat = 0

    /// What **+** opens here, if anything.
    var plus: Sheet? {
        switch tab {
        case .movements: .newMovement
        case .wallets: .newWallet
        case .settings: settingsPath.last == .categories ? .newCategory : nil
        }
    }

    var canGoBack: Bool { tab == .settings && !settingsPath.isEmpty }

    func back() {
        if !settingsPath.isEmpty { settingsPath.removeLast() }
    }
}

struct RootView: View {
    @State private var nav = Nav()
    @State private var railWidth: CGFloat = 0
    private static let statusShift: CGFloat = 6.5

    var body: some View {
        Group {
            if nav.rail {
                // Every page stays built, and only the current one shows, as
                // in Apple's TabView: switching costs nothing (building a page
                // on release made the rail's animation stutter), and each tab
                // keeps its scroll and navigation.
                ZStack {
                    ForEach(Tab.allCases, id: \.self) { tab in
                        let shown = tab == nav.tab
                        TabPage(tab: tab)
                            .opacity(shown ? 1 : 0)
                            // At once: a fade showed both pages half
                            // transparent, which looked like the app dimming.
                            .animation(nil, value: nav.tab)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                }
                .overlay {
                    // Placed in screen coordinates, centered under the
                    // system's time and indicators, which sit a little left
                    // of the column's middle (measured on the device; iOS
                    // does not report it).
                    GeometryReader { screen in
                        Rail(top: Self.statusBottom(screenWidth: screen.size.width) + 14)
                            .frame(width: railWidth, height: screen.size.height)
                            .position(
                                x: screen.size.width - railWidth / 2 - Self.statusShift,
                                y: screen.size.height / 2)
                    }
                    .ignoresSafeArea()
                }
            } else {
                TabLayout()
            }
        }
        .environment(nav)
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { measure(g.safeAreaInsets, width: g.size.width) }
                    .onChange(of: g.safeAreaInsets) { _, new in measure(new, width: g.size.width) }
                    .onChange(of: g.size.width) { _, new in measure(g.safeAreaInsets, width: new) }
            }
        }
        .sheet(item: $nav.sheet) { sheet in
            SheetView(sheet: sheet).environment(nav)
        }
    }

    /// Where the system's time and indicators end in the column, from the
    /// top of the screen: the lower of what iOS reports for its status bar
    /// and the bottom measured on the device (unfolded, the column has no
    /// Dynamic Island above them). Unfolded, iOS reports a bar that ends
    /// above the wifi, so its value alone is not enough.
    private static func statusBottom(screenWidth: CGFloat) -> CGFloat {
        let measured: CGFloat = screenWidth >= 600 ? 77 : 157
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        if let frame = scene?.statusBarManager?.statusBarFrame,
           frame.height > 0, frame.width > 0, frame.width < screenWidth / 3 {
            return max(frame.maxY, measured)
        }
        return measured
    }

    /// The rail goes where the safe area is wider on the right than on the
    /// left: the Dynamic Island standing on the right side.
    private func measure(_ insets: EdgeInsets, width: CGFloat) {
        railWidth = insets.trailing
        nav.rail = insets.trailing > insets.leading + 8
        let screen = width + insets.leading + insets.trailing
        nav.railCenterX = screen - railWidth / 2 - Self.statusShift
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
                    .tabItem { Label(tab.title, systemImage: tab.icon) }
                    .tag(tab)
            }
        }
    }
}

struct TabPage: View {
    let tab: Tab

    var body: some View {
        switch tab {
        case .movements: MovementsView()
        case .wallets: WalletsView()
        case .settings: SettingsView()
        }
    }
}

/// The right column on iPhone Duo: **+** and back when they apply, right
/// under the system's indicators, and the tabs at the bottom. Sizes match
/// the system's own buttons in that column.
struct Rail: View {
    @Environment(Nav.self) private var nav
    /// Where the first button starts, from the top of the screen.
    let top: CGFloat

    var body: some View {
        VStack(spacing: 12) {
            if let sheet = nav.plus {
                RoundButton(systemImage: "plus", label: "Add") { nav.sheet = sheet }
            }
            if nav.canGoBack {
                RoundButton(systemImage: "chevron.left", label: "Back") { nav.back() }
            }
            Spacer(minLength: 0)
            RailTabs()
        }
        // From the screen's edges.
        .padding(.top, top)
        .padding(.bottom, 38)
        .animation(.default, value: nav.plus)
        .animation(.default, value: nav.canGoBack)
    }
}

/// The tabs, as icons. A tap picks one. Holding the thumb on them lifts the
/// bar and a glass lens follows the finger, picking where it is let go;
/// held still for most of a second, each name shows under its icon.
///
/// The selection is a circle with the same margin on every side, so the
/// bar's round ends are concentric with it.
struct RailTabs: View {
    @Environment(Nav.self) private var nav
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
    private let tabs = Tab.allCases
    private let spring = Animation.spring(response: 0.35, dampingFraction: 0.75)

    private var itemHeight: CGFloat { showLabels ? 58 : item }
    private var pitch: CGFloat { itemHeight + gap }

    var body: some View {
        let current = hovered ?? nav.tab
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
                            .symbolVariant(tab == nav.tab ? .fill : .none)
                            .font(.title3)
                        if showLabels {
                            Text(tab.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .top)))
                        }
                    }
                    .foregroundStyle(tab == current ? Color.accentColor : Color.primary)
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
                    let picked = drag.location.x > -item ? tab(at: drag.location.y) : nav.tab
                    // The page switches at once; the rail springs back.
                    var now = Transaction()
                    now.disablesAnimations = true
                    withTransaction(now) { nav.tab = picked }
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
                    Button(tab.title) { nav.tab = tab }
                        .accessibilityAddTraits(tab == nav.tab ? .isSelected : [])
                }
            }
        }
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

/// A round glass button, as big as the system's own in the Duo's column.
struct RoundButton: View {
    static let size: CGFloat = 48

    let systemImage: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(name: systemImage, size: Self.size)
                .foregroundStyle(.primary)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle())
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
    func glass<S: Shape>(_ shape: S, interactive: Bool = true) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

/// A form in a sheet. On iPhone Duo, while the keyboard is up, a round
/// button at the bottom of the right column (where the tabs are, right
/// above the keyboard) puts it away; elsewhere that button goes with
/// cancel and save (see `FormToolbar`).
struct SheetView: View {
    @Environment(Nav.self) private var nav
    let sheet: Sheet
    @State private var keyboard = false

    var body: some View {
        NavigationStack {
            switch sheet {
            case .newMovement: MovementForm(editing: nil)
            case .editMovement(let index): MovementForm(editing: index)
            case .newWallet: WalletForm(editing: nil)
            case .editWallet(let wallet): WalletForm(editing: wallet)
            case .newCategory: CategoryForm(editing: nil)
            case .editCategory(let category): CategoryForm(editing: category)
            case .editGroup(let group): GroupForm(group: group)
            }
        }
        .overlay {
            if nav.rail && keyboard {
                // Its height stops at the keyboard.
                GeometryReader { g in
                    RoundButton(systemImage: "keyboard.chevron.compact.down", label: "Hide keyboard") {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .position(
                        x: nav.railCenterX - g.frame(in: .global).minX,
                        y: g.size.height - RoundButton.size / 2 - 12)
                }
                .transition(.opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation { keyboard = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation { keyboard = false }
        }
    }
}
