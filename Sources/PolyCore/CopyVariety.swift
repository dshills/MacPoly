import Foundation

/// Objects and scattered pieces that share a material each look a little different, so that a wall or a floor does not look stamped.
/// Every copy keeps its look: it comes from the identity of the copy, never from its place or its order.
public struct CopyVariety: Sendable, Hashable, Codable {
    /// How far copies differ in brightness, and a little in warmth. 0 to 1.
    public var tone: Double
    /// How far copies differ in roughness. 0 to 1. Mirrors stay mirrors.
    public var shine: Double
    /// Each copy shows another part of the pictures or of the pattern.
    public var shift: Bool

    public init(tone: Double = 0, shine: Double = 0, shift: Bool = false) {
        (self.tone, self.shine, self.shift) = (tone, shine, shift)
    }

    public static let gentle = CopyVariety(tone: 0.35, shine: 0.35)

    /// Whether anything differs at all.
    public var isVisible: Bool { tone > 0 || shine > 0 || shift }

    public func validate() throws {
        guard (0...1).contains(tone), (0...1).contains(shine) else {
            throw PolyCoreError.invalidOperation("Copies differ by 0 to 1 in tone and shine.")
        }
    }
}

extension MaterialResource {
    /// Whether another part of the pictures fits as well as this one. Holes, glass and pictures that cover the surface once have to stay.
    public var canShiftCopies: Bool {
        guard alphaMode == .opaque, transmissionFactor <= 0 else { return false }
        // Wear and baked light were drawn for one place. A real size keeps wear apart from its pictures.
        let pictures = [baseColorTexture, metallicRoughnessTexture, normalTexture]
            + (realSize?.covered == true ? [] : [occlusionTexture, emissiveTexture])
        let used = pictures.compactMap { $0 }
        return used.allSatisfy { $0.udimTiles == nil && $0.wrapS != .clampToEdge && $0.wrapT != .clampToEdge && $0.uvLayerID == used[0].uvLayerID }
    }
}
