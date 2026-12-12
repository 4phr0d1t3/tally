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

/// The system's color picker for one of the user's colors (`nil` adds
/// one). What was picked is saved when the sheet goes away; nothing if
/// nothing was picked.
struct ColorSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let index: UInt8?
    @State private var picked: UInt32?

    var body: some View {
        SystemColorPicker(initial: initial, picked: $picked, done: { dismiss() })
            .onDisappear(perform: save)
    }

    private var initial: UInt32 {
        index.flatMap { i in store.colors.first { $0.index == i }?.rgb } ?? 0x5E9FF0
    }

    private func save() {
        guard let rgb = picked else { return }
        if let index {
            store.run { try $0.updateColor(index: index, rgb: rgb) }
        } else {
            store.run { _ = try $0.addColor(rgb: rgb) }
        }
    }
}

/// Apple's `UIColorPickerViewController`: grid, spectrum, sliders and hex.
private struct SystemColorPicker: UIViewControllerRepresentable {
    let initial: UInt32
    @Binding var picked: UInt32?
    let done: () -> Void

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = UIColor(Color(hex: initial))
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIColorPickerViewController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        var parent: SystemColorPicker

        init(parent: SystemColorPicker) {
            self.parent = parent
        }

        func colorPickerViewController(
            _ picker: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool
        ) {
            parent.picked = Self.rgb(color)
        }

        /// Its close button: the sheet goes, and what was picked is saved.
        func colorPickerViewControllerDidFinish(_ picker: UIColorPickerViewController) {
            parent.done()
        }

        /// 0xRRGGBB, in sRGB (wider colors are brought into it).
        private static func rgb(_ color: UIColor) -> UInt32 {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
            return byte(r) << 16 | byte(g) << 8 | byte(b)
        }
    }
}
