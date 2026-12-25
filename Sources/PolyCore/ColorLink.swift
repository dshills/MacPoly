import Foundation
import simd

/// Lets a material be a shade of another one, such as brows of the hair above them. It follows every change of that color,
/// wherever the change comes from, and stops as soon as somebody gives it a color of its own.
public struct ColorLink: Sendable, Hashable, Codable {
    public var material: MaterialID
    /// 1 is the same color, 0 is black.
    public var shade: Double

    public init(_ material: MaterialID, shade: Double = 1) { (self.material, self.shade) = (material, shade) }

    /// Brows look natural a little darker than the hair, and the roots under fine strands lie in its shadow.
    public static let brows = 0.65, roots = 0.4

    public func validate() throws {
        guard shade.isFinite, (0...1).contains(shade) else { throw PolyCoreError.invalidOperation("The shade of a linked color goes from 0 to 1.") }
    }

    func color(of source: MaterialResource, alpha: Double) -> SIMD4<Double> {
        let c = source.baseColorFactor
        return SIMD4(c.x * shade, c.y * shade, c.z * shade, alpha)
    }
}

extension DocumentSnapshot {
    /// Runs at the end of every edit. `before` is the document without the edit.
    mutating func settleLinkedColors(since before: DocumentSnapshot) {
        for (id, material) in materials {
            guard let link = material.colorLink else { continue }
            guard let source = materials[link.material], source.colorLink == nil, link.material != id, palette?.slot(of: id) == nil else { materials[id]?.colorLink = nil; continue }
            let wanted = link.color(of: source, alpha: material.baseColorFactor.w)
            guard material.baseColorFactor != wanted else { continue }
            if let old = before.materials[id], old.colorLink == link, old.baseColorFactor != material.baseColorFactor { materials[id]?.colorLink = nil }
            else { materials[id]?.baseColorFactor = wanted }
        }
        // The settings of hair know its color too. Otherwise the next change of length would bring an earlier color back.
        for (id, object) in objects {
            guard var style = object.hair, let first = object.kind.meshData?.materialSlots.first, let slot = first, let material = materials[slot],
                  material.baseColorTexture == nil || style.finish == .cards, before.objects[id]?.hair == style else { continue }
            let c = material.baseColorFactor, color = SIMD3(c.x, c.y, c.z)
            guard style.color != color, color.isFinite, color.min() >= 0, color.max() <= 1 else { continue }
            style.color = color
            objects[id]?.hair = style
        }
    }
}
