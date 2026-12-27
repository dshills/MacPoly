import Foundation
import simd

/// Hair that follows the palette of a project. Its material is linked like any other, also when it has a picture of strands.
/// Brows and the dark roots under fine strands are shades of it, see `ColorLink`.
extension DocumentSnapshot {
    /// Cards have a picture of strands, so they are not collected as a plain color. They follow the color of the head they sit on.
    func linkHair(to palette: inout ProjectPalette) {
        for object in objectOrder.compactMap({ objects[$0] }) {
            guard let style = object.hair, let data = object.kind.meshData, let first = data.materialSlots.first, let hair = first, palette.slot(of: hair) == nil, materials[hair]?.baseColorTexture != nil,
                  let rig = data.skinBinding?.skeletonID, let wearer = wearer(following: rig), let scalp = paintedHair(of: wearer), let slot = palette.slot(of: scalp.id),
                  palette.paint(slot: slot)?.hasShade(of: style.color) == true else { continue }
            palette.link(hair, to: slot)
        }
    }

    /// The material of the painted scalp of a ready character.
    @_spi(Automation) public func paintedHair(of wearer: ObjectID) -> MaterialResource? {
        let slots = objects[wearer]?.kind.meshData?.materialSlots.compactMap { $0.flatMap { materials[$0] } } ?? []
        return slots.first { $0.name.lowercased().hasSuffix("hair") && $0.baseColorTexture == nil }
    }

    /// The color of the palette that new or newly colored hair takes: the one its head follows, or else the one named Hair. Nil when the color is another one.
    func hairSlot(for color: SIMD3<Double>, on wearer: ObjectID, now: MaterialID?) -> Int? {
        guard let palette else { return nil }
        let choices = [now.flatMap(palette.slot(of:)), paintedHair(of: wearer).flatMap { palette.slot(of: $0.id) }, palette.swatch(named: "Hair")?.slot]
        return choices.compactMap { $0 }.first { palette.paint(slot: $0)?.hasShade(of: color) == true }
    }
}

extension ProjectPalette.Paint {
    /// Tools write colors with 256 steps, so that is how closely a color can be named.
    func hasShade(of other: SIMD3<Double>) -> Bool {
        PaletteSheet.Swatch(color: color, roughness: 0, metallic: 0).hex == PaletteSheet.Swatch(color: other, roughness: 0, metallic: 0).hex
    }
}
