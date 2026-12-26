import Foundation
import os
import PolyCore
import simd

/// Where the flames of a bake begin, when they come from one small place. Tongues are about as wide as such a flame, so they would end it in a
/// row of stripes. It gets a round foot instead: narrow at the bottom, and widest a little above.
struct VolumeFoot: Equatable {
    /// The middle of the flames at their lower end, in the box.
    var place = SIMD3<Float>.zero
    /// Half their width along x and z, in the box.
    var reach = SIMD2<Float>.zero

    /// A flame wider than this many tongues to each side looks like a fire of its own and keeps its frayed edge.
    static let widest: Float = 2.4

    /// The foot as `VolumeMedium` holds it, with the radius in tongues. All zero for wide fires.
    func packed(tongues scale: SIMD2<Float>) -> SIMD4<Float> {
        let radius = simd_length(reach * scale) / Float(2).squareRoot()
        return radius > 0.2 && radius < Self.widest ? SIMD4(place, radius) : .zero
    }

    private static let known = OSAllocatedUnfairLock(initialState: [String: VolumeFoot]())

    /// Measured once for each bake and kept in memory.
    static func of(_ bake: VolumeBake) -> VolumeFoot {
        if let found = known.withLock({ $0[bake.digest] }) { return found }
        let made = measure(bake)
        known.withLock {
            if $0.count >= 256 { $0.removeAll() }
            $0[bake.digest] = made
        }
        return made
    }

    /// Averages eight moments of the bake. So it stays in place while the flames flicker, and a source that moves about has no small foot.
    static func measure(_ bake: VolumeBake) -> VolumeFoot {
        let x = Int(bake.dimensions.x), y = Int(bake.dimensions.y), z = Int(bake.dimensions.z), moments = min(8, bake.frameCount)
        var flames = [Float](repeating: 0, count: x * y * z)
        for moment in 1...max(1, moments) {
            guard let cells = try? VolumeTextures.cells(of: bake, frame: (bake.frameCount - 1) * moment / max(1, moments)), cells.count == flames.count else { return VolumeFoot() }
            for at in flames.indices { flames[at] += Float(UInt32(littleEndian: cells[at]) >> 24) }
        }
        let rows = (0..<y).map { j in (0..<z).reduce(Float(0)) { most, k in (0..<x).reduce(most) { max($0, flames[$1 + x * (j + y * k)]) } } }
        guard let most = rows.max(), most > 0, let low = rows.firstIndex(where: { $0 > 0.4 * most }) else { return VolumeFoot() }
        // The lowest cells that burn most of the time.
        var weight: Float = 0, sum = SIMD2<Float>.zero, square = SIMD2<Float>.zero
        for j in low..<min(y, low + 3) { for k in 0..<z { for i in 0..<x {
            let flame = flames[i + x * (j + y * k)]
            guard flame > 0.1 * most else { continue }
            let q = (SIMD2(Float(i), Float(k)) + 0.5) / SIMD2(Float(x), Float(z))
            weight += flame
            sum += q * flame
            square += q * q * flame
        } } }
        guard weight > 0 else { return VolumeFoot() }
        let middle = sum / weight, spread = simd_max(square / weight - middle * middle, .zero)
        // An even disc reaches twice as far as its light spreads.
        return VolumeFoot(place: SIMD3(middle.x, Float(low) / Float(y), middle.y), reach: 2 * SIMD2(spread.x.squareRoot(), spread.y.squareRoot()))
    }
}
