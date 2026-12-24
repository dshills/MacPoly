import PolyCore
import SwiftUI

/// Says how large a material's pictures are in the real world, and how they are laid over the object.
struct RealSizeSection: View {
    let material: MaterialResource
    let change: @MainActor (MaterialResource) -> Void

    /// 1 mm to 10 m on a slider that gives small sizes as much room as large ones.
    static let sliderRange = -3.0...1.0

    static func label(_ meters: Double) -> String {
        switch meters {
        case ..<0.01: String(format: "%.1f mm", meters * 1_000)
        case ..<1: String(format: "%.1f cm", meters * 100)
        default: String(format: "%.2f m", meters)
        }
    }

    private func update(_ edit: (inout RealSize) -> Void) {
        guard var size = material.realSize else { return }
        edit(&size)
        var copy = material
        copy.realSize = size
        change(copy)
    }

    var body: some View {
        if material.realSize != nil || material.baseColorTexture != nil {
            StudioSection("Real Size", systemImage: "ruler", open: material.realSize != nil) {
                Toggle("Keep the true size on every object", isOn: Binding(
                    get: { material.realSize != nil },
                    set: { on in
                        var copy = material
                        copy.realSize = on ? RealSize(meters: 1) : nil
                        change(copy)
                    }))
                    .disabled(material.realSize?.covered == true)
                    .accessibilityIdentifier("macpoly.materials.realSize")
                if let size = material.realSize {
                    if size.covered { StudioHint("Wear lies over this material. Remove the wear to turn the real size off.") }
                    controls(size)
                } else {
                    StudioHint("The pictures follow the UV map, so they stretch with it.")
                }
            }
        }
    }

    @ViewBuilder
    private func controls(_ size: RealSize) -> some View {
        StudioSlider(title: "Picture width", value: min(max(log10(size.meters), Self.sliderRange.lowerBound), Self.sliderRange.upperBound),
                     range: Self.sliderRange, format: { _ in Self.label(size.meters) }) { value in
            update { $0.meters = pow(10, value) }
        }
        .help("How much of the real world one picture covers")
        .accessibilityIdentifier("macpoly.materials.realSize.width")
        StudioSlider(title: "Turn", value: size.turn, range: -180...180, format: { "\(Int($0.rounded()))°" }) { value in
            update { $0.turn = value.rounded() }
        }
        .accessibilityIdentifier("macpoly.materials.realSize.turn")
        Toggle("Run along the longer side", isOn: Binding(get: { size.followsLength }, set: { on in update { $0.followsLength = on } }))
            .help("For wood and other materials with a direction")
        Toggle("Move with the shape", isOn: Binding(get: { size.unwrapped != nil }, set: { on in update { $0.unwrapped = on ? 1 : nil } }))
            .help("Follows the UV map, for characters and other shapes that bend")
        if let width = size.unwrapped {
            StudioSlider(title: "UV map width", value: min(max(log10(width), Self.sliderRange.lowerBound), Self.sliderRange.upperBound),
                         range: Self.sliderRange, format: { _ in Self.label(width) }) { value in
                update { $0.unwrapped = pow(10, value) }
            }
            .help("How much of the real world the whole UV map covers")
        }
    }
}
