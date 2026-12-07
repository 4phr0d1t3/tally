import SwiftUI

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

    var body: some View {
        Group {
            if nav.rail {
                TabPage(tab: nav.tab)
                    .overlay(alignment: .bottomTrailing) {
                        Rail()
                            .frame(width: railWidth)
                            .offset(x: railWidth)
                    }
            } else {
                TabLayout()
            }
        }
        .environment(nav)
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { measure(g.safeAreaInsets) }
                    .onChange(of: g.safeAreaInsets) { _, new in measure(new) }
            }
        }
        .sheet(item: $nav.sheet) { sheet in
            SheetView(sheet: sheet).environment(nav)
        }
    }

    /// The rail goes where the safe area is wider on the right than on the
    /// left: the Dynamic Island standing on the right side.
    private func measure(_ insets: EdgeInsets) {
        railWidth = insets.trailing
        nav.rail = insets.trailing > insets.leading + 8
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

/// The right column on iPhone Duo: **+** and back when they apply, and the
/// tabs at the bottom.
struct Rail: View {
    @Environment(Nav.self) private var nav

    var body: some View {
        VStack(spacing: 12) {
            if let sheet = nav.plus {
                RoundButton(systemImage: "plus", label: "Add") { nav.sheet = sheet }
            }
            if nav.canGoBack {
                RoundButton(systemImage: "chevron.left", label: "Back") { nav.back() }
            }
            RailTabs()
        }
        .padding(.bottom, 4)
        .animation(.default, value: nav.plus)
        .animation(.default, value: nav.canGoBack)
    }
}

/// The tabs, as icons. A tap picks one. Holding the thumb on them lifts the
/// bar and the selection follows the finger, picking where it is let go;
/// held still for a moment, the names show up on the left.
struct RailTabs: View {
    @Environment(Nav.self) private var nav
    @State private var pressing = false
    @State private var hovered: Tab?
    @State private var showLabels = false
    @State private var hold: Task<Void, Never>?

    private let slot: CGFloat = 56
    private let padding: CGFloat = 4
    private let tabs = Tab.allCases

    var body: some View {
        let current = hovered ?? nav.tab
        let index = CGFloat(tabs.firstIndex(of: current) ?? 0)
        ZStack(alignment: .top) {
            Capsule()
                .fill(Color.primary.opacity(pressing ? 0.2 : 0.12))
                .frame(width: slot, height: slot)
                .offset(y: index * slot)
            VStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    Image(systemName: tab.icon)
                        .symbolVariant(tab == nav.tab ? .fill : .none)
                        .font(.title2)
                        .foregroundStyle(tab == current ? Color.accentColor : Color.primary)
                        .frame(width: slot, height: slot)
                }
            }
        }
        .padding(padding)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !pressing {
                        pressing = true
                        hold = Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            if !Task.isCancelled && pressing { showLabels = true }
                        }
                    }
                    hovered = tab(at: drag.location.y)
                }
                .onEnded { drag in
                    // Let go far to the left: changed their mind.
                    if drag.location.x > -slot { nav.tab = tab(at: drag.location.y) }
                    hold?.cancel()
                    pressing = false
                    hovered = nil
                    showLabels = false
                })
        .glass(Capsule())
        .scaleEffect(pressing ? 1.08 : 1, anchor: .trailing)
        .overlay(alignment: .trailing) {
            if showLabels { labels.transition(.opacity.combined(with: .move(edge: .trailing))) }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: current)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: pressing)
        .animation(.easeOut(duration: 0.2), value: showLabels)
        .sensoryFeedback(.selection, trigger: hovered)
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

    /// The names, each beside its icon, left of the bar.
    private var labels: some View {
        VStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                Text(tab.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tab == (hovered ?? nav.tab) ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .glass(Capsule())
                    .frame(height: slot, alignment: .trailing)
            }
        }
        .padding(.vertical, padding)
        .fixedSize()
        .offset(x: -(slot + padding * 2 + 10))
        .allowsHitTesting(false)
    }

    private func tab(at y: CGFloat) -> Tab {
        let i = Int(((y - padding) / slot).rounded(.down))
        return tabs[min(max(i, 0), tabs.count - 1)]
    }
}

struct RoundButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 54, height: 54)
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
    func glass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

struct SheetView: View {
    let sheet: Sheet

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
    }
}
