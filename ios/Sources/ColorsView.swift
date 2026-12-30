import SwiftUI
import UIKit

/// The user's colors, the ones wallets, types and the app's color are
/// painted with. A tap opens one to change it everywhere it is used, or
/// delete it; the last one, +, adds one (as **+** does).
struct ColorsPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: IconGrid.size), spacing: 14)], spacing: 14) {
                    ForEach(store.colors, id: \.index) { c in
                        Button {
                            nav.sheet = .color(c.index)
                        } label: {
                            Swatch(rgb: c.rgb)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: Color(hex: c.rgb).spoken))
                    }
                    AddSwatch { nav.sheet = .color(nil) }
                }
                .padding(.vertical, 8)
            } footer: {
                Text("Tap a color to change it everywhere it's used, or to delete it.")
            }
        }
        .navigationTitle("Colors")
        .navigationBarBackButtonHidden(nav.rail)
        .toolbar { PlusItem(nav: nav, sheet: .color(nil)) }
    }
}

/// One of the user's colors (`nil` adds one), as a form like the others:
/// a preview and Apple's `ColorPicker`, which opens the system's picker
/// (grid, spectrum, sliders) the way iOS presents it. Saved only with Save;
/// an existing one can be deleted, unless something uses it.
struct ColorSheet: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    let index: UInt8?
    /// Gets the new color's index once it is created.
    var onCreate: ((UInt8) -> Void)?
    @State private var rgb: UInt32 = 0x5E9FF0
    @State private var loaded = false
    /// The color when it opened.
    @State private var opened: UInt32?
    @State private var confirmDelete = false
    @State private var inUse = false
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
            if index != nil && !nav.rail {
                Section {
                    Button("Delete color", role: .destructive, action: askDelete)
                }
            }
        }
        .navigationTitle(index == nil ? "New color" : "Color")
        .navigationBarTitleDisplayMode(.inline)
        .formControls(
            cancel: { dismiss() }, save: save,
            remove: index == nil ? nil : Removal(icon: "trash", label: "Delete color", action: askDelete),
            keyboard: false, hideKeyboard: {}, changed: opened != nil && opened != rgb)
        .alert("Delete this color?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: delete)
        }
        .alert("This color is in use", isPresented: $inUse) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Change the wallets and types that use it, or the app color, first.")
        }
        .errorAlert($error)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let index, let c = store.colors.first(where: { $0.index == index }) {
                rgb = c.rgb
            }
            opened = rgb
        }
    }

    private func save() {
        var created: UInt8?
        error = store.run { book in
            if let index {
                try book.updateColor(index: index, rgb: rgb)
            } else {
                created = try book.addColor(rgb: rgb)
            }
        }
        guard error == nil else { return }
        if let created { onCreate?(created) }
        dismiss()
    }

    /// Confirms first; a color in use is not offered for deleting.
    private func askDelete() {
        let uses = store.colors.first { $0.index == index }?.uses ?? 0
        if uses > 0 {
            inUse = true
        } else {
            confirmDelete = true
        }
    }

    private func delete() {
        guard let index else { return }
        error = store.run { try $0.deleteColor(index: index) }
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
