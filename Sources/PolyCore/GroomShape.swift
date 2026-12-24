import Foundation
import simd

/// How the hairs around each guide wind, stray and plait. The guides stay as they were combed, so this can always be changed.
public struct GroomShape: Sendable, Hashable {
    /// 0 is straight and 1 is tight ringlets.
    public var curl: Float
    /// 0 is smooth. More lets each hair wander on its own.
    public var frizz: Float
    /// 0 is open. Otherwise the hairs of a guide plait into three strands, this wide in shares of the guide's length.
    public var braid: Float

    public init(curl: Float = 0, frizz: Float = 0, braid: Float = 0) {
        self.curl = curl
        self.frizz = frizz
        self.braid = braid
    }

    public static let plain = GroomShape()
    var isValid: Bool { (0...1).contains(curl) && (0...1).contains(frizz) && (0...1).contains(braid) }

    /// How many pieces a hair of `count` needs to show this shape.
    func segments(_ count: Int) -> Int {
        var needed = count
        if frizz > 0 { needed = max(needed, 8) }
        if curl > 0 { needed = max(needed, 12 + Int(20 * curl)) }
        if braid > 0 { needed = max(needed, 28) }
        return needed
    }

    /// Bends one hair. `line` is the guide it belongs to and `strand` tells hairs of a guide apart. The root stays.
    func bend(_ points: [SIMD3<Double>], around line: [SIMD3<Double>], strand: Int, sampler: inout GroomSampler) -> [SIMD3<Double>] {
        let count = segments(points.count - 1), hair = Self.resampled(points, count), middle = braid > 0 ? Self.resampled(line, count) : hair
        let length = zip(middle, middle.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
        guard length > 0 else { return points }
        // Neighbors wind together, but not exactly.
        let phase = 0.5 * sampler.uniform(), wander = (0..<4).map { _ in (sampler.uniform() * 2 * .pi, 1 + 5 * sampler.uniform()) }
        let turns = 2 + 5 * Double(curl), ring = length * 0.05 * Double(curl) * (1.2 - 0.6 * Double(curl)), plaits = 5.0
        var side = SIMD3<Double>.zero, result = hair
        for i in 0...count {
            let share = Double(i) / Double(count), way = middle[min(i + 1, count)] - middle[max(i - 1, 0)]
            guard simd_length_squared(way) > 1e-24 else { continue }
            let along = simd_normalize(way)
            side -= along * simd_dot(along, side)
            if simd_length_squared(side) < 1e-12 { side = simd_cross(along, abs(along.y) < 0.9 ? [0, 1, 0] : [1, 0, 0]) }
            side = simd_normalize(side)
            let up = simd_cross(along, side), rise = min(1, share * 4)
            var point = hair[i]
            if braid > 0 {
                // Three strands cross over each other, and the end closes.
                let angle = (share * plaits + Double(strand % 3) / 3) * 2 * .pi, wide = length * 0.10 * Double(braid) * (1 - 0.6 * share), loose = (hair[i] - middle[i]) * (1 - 0.75 * rise)
                point = middle[i] + loose + (side * sin(angle) + up * sin(2 * angle) * 0.45) * wide * rise
            }
            if curl > 0 {
                let angle = (share * turns + phase * 0.35) * 2 * .pi
                point += (side * cos(angle) + up * sin(angle)) * ring * rise
            }
            if frizz > 0 {
                let a = sin(wander[0].0 + share * wander[0].1 * 6) + 0.5 * sin(wander[1].0 + share * wander[1].1 * 14)
                let b = sin(wander[2].0 + share * wander[2].1 * 6) + 0.5 * sin(wander[3].0 + share * wander[3].1 * 14)
                point += (side * a + up * b) * length * 0.045 * Double(frizz) * share
            }
            result[i] = i == 0 ? points[0] : point
        }
        return result
    }

    /// The same line in `count` even pieces.
    static func resampled(_ points: [SIMD3<Double>], _ count: Int) -> [SIMD3<Double>] {
        let last = points.count - 1
        guard last > 0, count != last else { return points }
        return (0...count).map { i in
            let at = Double(i) / Double(count) * Double(last), k = min(Int(at), last - 1), t = at - Double(k)
            // A smooth curve through the points.
            let a = points[max(k - 1, 0)], b = points[k], c = points[k + 1], d = points[min(k + 2, last)]
            let bend = b * 2.0 + (c - a) * t, square = (a * 2.0 - b * 5.0 + c * 4.0 - d) * (t * t), cube = (b * 3.0 - a - c * 3.0 + d) * (t * t * t)
            return (bend + square + cube) * 0.5
        }
    }
}
