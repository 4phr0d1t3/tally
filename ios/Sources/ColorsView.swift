import SwiftUI
import UIKit

/// The user's colors, the ones wallets, types and the app's color are
/// painted with. A tap changes one everywhere it is used; holding one
/// offers to delete it, which is refused while something uses it. **+**
/// adds one.
struct ColorsPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var deleting: ColorInfo?
    @State private var inUse = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: IconGrid.size), spacing: 14)], spacing: 14) {
                    ForEach(store.colors, id: \.index) { c in
                        Button {
                            nav.sheet = .color(c.index)
                        } label: {
                            Circle()
                                .fill(Color(hex: c.rgb))
                                .frame(width: IconGrid.size, height: IconGrid.size)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Edit", systemImage: "pencil") { nav.sheet = .color(c.index) }
                            Button("Delete", systemImage: "trash", role: .destructive) { ask(c) }
                        }
                        .accessibilityLabel(Text("Color"))
                        .accessibilityAction(named: Text("Delete")) { ask(c) }
                    }
                }
                .padding(.vertical, 8)
            } footer: {
                Text("Tap a color to change it everywhere it's used. Touch and hold to delete it; colors in use can't be deleted.")
            }
        }
        .navigationTitle("Colors")
        .navigationBarBackButtonHidden(nav.rail)
        .toolbar { PlusItem(nav: nav, sheet: .color(nil)) }
        .alert(
            "Delete this color?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let c = deleting {
                    error = store.run { try $0.deleteColor(index: c.index) }
                }
            }
        }
        .alert("This color is in use", isPresented: $inUse) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Change the wallets and types that use it, or the app color, first.")
        }
        .errorAlert($error)
    }

    /// Confirms first; a color in use is not offered for deleting.
    private func ask(_ c: ColorInfo) {
        if c.uses > 0 {
            inUse = true
        } else {
            deleting = c
        }
    }
}

/// One of the user's colors (`nil` adds one), as a form like the others:
/// a preview and Apple's `ColorPicker`, which opens the system's picker
/// (grid, spectrum, sliders) the way iOS presents it. Saved only with Save.
struct ColorSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let index: UInt8?
    @State private var rgb: UInt32 = 0x5E9FF0
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Circle()
                    .fill(Color(hex: rgb))
                    .frame(width: 96, height: 96)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .accessibilityHidden(true)
                ColorPicker(
                    "Color",
                    selection: Binding(get: { Color(hex: rgb) }, set: { rgb = Self.rgb($0) }),
                    supportsOpacity: false)
            }
        }
        .navigationTitle("Color")
        .navigationBarTitleDisplayMode(.inline)
        .formControls(
            cancel: { dismiss() }, save: save, remove: nil,
            keyboard: false, hideKeyboard: {})
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let index, let c = store.colors.first(where: { $0.index == index }) {
                rgb = c.rgb
            }
        }
    }

    private func save() {
        error = store.run { book in
            if let index {
                try book.updateColor(index: index, rgb: rgb)
            } else {
                _ = try book.addColor(rgb: rgb)
            }
        }
        if error == nil { dismiss() }
    }

    /// 0xRRGGBB, in sRGB (wider colors are brought into it).
    private static func rgb(_ color: Color) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
}
