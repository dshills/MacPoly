import Foundation

/// Fits the color depth of honey, syrup and other clear materials to the shape they land on. A ball then has its plain
/// color in the middle, as on the tile in the library, whether it is a drop or a boulder.
public enum ColorDepthFit {
    /// Depths this close to each other look alike, so two objects can share a material.
    static let alike = 1.25

    /// How deep a shape is for light that goes through it, from its volume and surface. This is the diameter of a ball,
    /// and 1.5 times the thickness of a long thread. Nil for a shape without a volume.
    public static func depth(volume: Double, area: Double) -> Double? {
        guard volume.isFinite, area.isFinite, area > 0 else { return nil }
        let depth = 6 * abs(volume) / area
        // A flat sheet has no inside, only rounding.
        guard depth > 1e-6 * area.squareRoot(), depth <= 1e6 else { return nil }
        let step = pow(10, floor(log10(depth)) - 2)
        return (depth / step).rounded() * step
    }

    static func fits(_ material: MaterialResource, _ depth: Double) -> Bool {
        material.tintDepth > 0 && max(material.tintDepth / depth, depth / material.tintDepth) <= alike
    }
}

extension DocumentSnapshot {
    func uses(_ material: MaterialID) -> Bool {
        objects.values.contains { $0.kind.meshData?.materialSlots.contains(material) == true }
    }

    /// The same material with a color depth that fits, or a copy that shares its pictures.
    func fitted(_ id: MaterialID, depth: Double) -> (scene: DocumentSnapshot, material: MaterialID) {
        guard var known = materials[id], !ColorDepthFit.fits(known, depth) else { return (self, id) }
        var next = self
        if uses(id) {
            func look(_ material: MaterialResource) -> MaterialResource {
                var copy = material.copied(id: id, name: known.name)
                copy.tintDepth = depth
                return copy
            }
            // One that is linked follows its library, so only independent copies are shared.
            let linked = Set(libraryLinks.flatMap(\.records).map(\.localID)), wanted = look(known)
            if let same = materials.values.filter({ ColorDepthFit.fits($0, depth) && !linked.contains($0.id.rawValue) && look($0) == wanted }).min(by: { $0.id < $1.id }) {
                return (self, same.id)
            }
            known = known.copied(id: MaterialID(), name: NumberedName.unused(known.name, among: Set(materials.values.map(\.name))))
        }
        known.tintDepth = depth
        next.materials[known.id] = known
        return (next, known.id)
    }
}
