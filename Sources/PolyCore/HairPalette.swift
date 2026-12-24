import Foundation
import simd

/// Hair that follows the palette of a project. Its material is linked like any other, also when it has a picture of strands.
/// The settings of the hair know the color too, and the dark roots under fine strands stay a darker shade of it in every look.
extension DocumentSnapshot {
    /// The roots of fine strands lie in the shade of the hair above them.
    static func rootTint(_ hair: SIMD3<Double>) -> SIMD4<Double> { SIMD4(hair * 0.4, 1) }

    /// The dark material under fine strands, as long as it still is a shade of this hair.
    private func hairRoots(of object: SceneObject) -> MaterialID? {
        guard let style = object.hair, let slots = object.kind.meshData?.materialSlots, slots.indices.contains(2), let id = slots[2], let material = materials[id],
              simd_abs(material.baseColorFactor - Self.rootTint(style.color)).max() < 1e-6 else { return nil }
        return id
    }

    /// Hands the colors that linked hair has now to its settings and its roots.
    mutating func matchHairToPalette(_ palette: ProjectPalette) {
        for (id, object) in objects {
            guard var style = object.hair, let first = object.kind.meshData?.materialSlots.first, let hair = first, let paint = palette.slot(of: hair).flatMap({ palette.paint(slot: $0) }),
                  style.color != paint.color else { continue }
            if let roots = hairRoots(of: object), palette.slot(of: roots) == nil { materials[roots]?.baseColorFactor = Self.rootTint(paint.color) }
            style.color = paint.color
            objects[id]?.hair = style
        }
    }

    /// Materials of hair that do not go into a palette by themselves, because they are a shade of another one.
    var hairRootMaterials: Set<MaterialID> { Set(objects.values.compactMap(hairRoots(of:))) }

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
    func paintedHair(of wearer: ObjectID) -> MaterialResource? {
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
