import Foundation
import PolyCore
import PolyEvaluation

/// What the shaders need to give each copy a look of its own. See `CopyVariety` and `copyLook` in the shaders.
enum CopyLooks {
    /// A fixed number from 1 to 2^24 - 1 for an object, or for one scattered piece of it.
    /// It belongs to the piece, so a list that leaves out pieces or sorts them changes nothing.
    static func number(_ object: ObjectID, piece: UInt64? = nil) -> UInt32 {
        var x = withUnsafeBytes(of: object.rawValue.uuid) { $0.reduce(0xcbf29ce484222325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100000001b3 } }
        if let piece { x = (x ^ piece) &* 0x9e3779b97f4a7c15 }
        x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
        x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
        return max(UInt32(truncatingIfNeeded: x >> 40), 1)
    }

    /// The settings of a material in one number: tone, shine, then whether pictures move. 0 when all copies look alike.
    static func settings(_ material: MaterialResource) -> UInt32 {
        guard let variety = material.copyVariety else { return 0 }
        func part(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return part(variety.tone) | part(variety.shine) << 8 | (variety.shift && material.canShiftCopies ? 1 << 16 : 0)
    }
}
