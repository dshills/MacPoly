import Foundation
import PolyCore
import PolyEvaluation
import simd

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

/// The same calculation as `copyLook` in the shaders, for the renderer that runs on the processor.
struct CopyLook: Equatable {
    static let slide: Float = 16
    var color = SIMD3<Float>.one
    var roughness: Float = 1
    var slide = SIMD3<Float>.zero

    init(copy: UInt32, settings: UInt32) {
        guard copy != 0, settings != 0 else { return }
        var a = copy &* 747_796_405 &+ 2_891_336_453
        a = ((a >> ((a >> 28) + 4)) ^ a) &* 277_803_737
        a ^= a >> 22
        func parts(_ bits: UInt32) -> SIMD3<Float> { SIMD3(Float(bits & 1023), Float((bits >> 10) & 1023), Float((bits >> 20) & 1023)) }
        let r = parts(a) / 511.5 - 1
        let tone = Float(settings & 255) / 255, shine = Float((settings >> 8) & 255) / 255
        color = exp2(0.9 * tone * r.x) * SIMD3(1 + 0.10 * tone * r.y, 1, 1 - 0.10 * tone * r.y)
        roughness = exp2(1.2 * shine * r.z)
        if settings & 65_536 != 0 {
            var b = (a ^ 0x9E37_79B9) &* 2_654_435_769
            b ^= b >> 15
            slide = parts(b) / 1024
        }
    }
}
