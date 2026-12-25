import PolyCore
import SwiftUI

/// Small differences between objects that share a material, so that bricks and planks do not look stamped.
struct CopyVarietySection: View {
    let material: MaterialResource
    let change: @MainActor (MaterialResource) -> Void

    private func update(_ edit: (inout CopyVariety) -> Void) {
        guard var variety = material.copyVariety else { return }
        edit(&variety)
        var copy = material
        copy.copyVariety = variety
        change(copy)
    }

    var body: some View {
        StudioSection("Vary the Copies", systemImage: "square.stack.3d.up", open: material.copyVariety != nil) {
            Toggle("Make each copy a little different", isOn: Binding(
                get: { material.copyVariety != nil },
                set: { on in
                    var copy = material
                    copy.copyVariety = on ? .gentle : nil
                    change(copy)
                }))
                .help("For bricks, planks, crates and stones that share this material. Each one keeps its look when you move it or save.")
                .accessibilityIdentifier("macpoly.materials.copies")
            if let variety = material.copyVariety {
                slider("Tone", variety.tone) { value in update { $0.tone = value } }
                    .help("How much lighter, darker, warmer or cooler copies get")
                    .accessibilityIdentifier("macpoly.materials.copies.tone")
                slider("Shine", variety.shine) { value in update { $0.shine = value } }
                    .help("How much smoother or rougher copies get")
                    .accessibilityIdentifier("macpoly.materials.copies.shine")
                Toggle("Show another part of the pictures", isOn: Binding(get: { variety.shift }, set: { on in update { $0.shift = on } }))
                    .help("Best for pictures that repeat, such as wood, stone and concrete, and for patterns")
                    .disabled(!material.canShiftCopies && !variety.shift)
                    .accessibilityIdentifier("macpoly.materials.copies.shift")
                if !material.canShiftCopies {
                    StudioHint("The pictures stay where they are. Holes, glass and pictures that do not repeat need their place.")
                }
            } else {
                StudioHint("Objects with this material all look alike.")
            }
        }
    }

    private func slider(_ title: String, _ value: Double, change: @escaping @MainActor (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }, change: change)
    }
}
