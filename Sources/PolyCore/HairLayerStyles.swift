import Foundation
import simd

/// Drawn hairstyles to start from. Their guides are laid around the head that wears them.
public enum LayeredCut: String, Sendable, CaseIterable, Codable, Identifiable {
    case twinBraids, flowing, layered, highPonytail
    public var id: String { rawValue }

    public func layers(on head: HairHead) -> [HairLayer] {
        /// A place over the skin. The turn goes from the face to the left, both in degrees.
        func over(_ turn: Double, _ tilt: Double, _ lift: Double) -> SIMD3<Double> {
            let way = HairHead.way(turn * .pi / 180, tilt * .pi / 180)
            return way * (head.radius(way) + lift)
        }
        let face = head.radius([0, 0, 1])
        func front(_ x: Double, _ y: Double, _ off: Double) -> SIMD3<Double> { let bend = max(0, 1 - pow(x / (face * 1.12), 2)); return [x, y, face * bend.squareRoot() + off] }
        // Hair leaves a clear parting a little to the left of the middle, that runs from the forehead to the crown.
        func parting(_ share: Double, _ side: Double) -> SIMD3<Double> { over(12 - share * 6, 62 + share * 26, 0.03) + [side * 0.018, 0, 0] }
        var fringe = HairLayer("Fringe", guides: [(-0.31, -0.20, 0.35), (-0.21, -0.02, 0.22), (-0.115, 0.01, 0.12), (-0.03, -0.09, 0.02), (0.075, 0.015, 0.0), (0.17, 0.0, 0.1), (0.25, -0.07, 0.22), (0.33, -0.22, 0.35)].map { x, y, back in
            let turn = x * 160, side = x < 0.03 ? -1.0 : 1
            return [parting(back, side), over(turn * 0.62 + 5, 57 + back * 14, 0.095), over(turn * 0.95, 35, 0.10), front(x * 1.04, y + 0.12, 0.085), front(x * 1.0 + side * 0.025, y, 0.06)]
        })
        (fringe.locks, fringe.width, fringe.thickness, fringe.spread, fringe.bunch, fringe.taper, fringe.mess) = (3, 0.060, 0.036, 0.052, 0.5, 0.5, 0.4)
        (fringe.bend, fringe.split, fringe.strays, fringe.shine) = (0.45, 2, 1, 0.75)

        var sides = HairLayer("Side Locks", guides: [
            [parting(0.4, 1), over(52, 58, 0.10), over(66, 22, 0.085), over(63, -18, 0.07), [0.325, -0.48, 0.22], [0.26, -0.80, 0.27]],
            [parting(0.7, 1), over(76, 54, 0.095), over(83, 16, 0.08), over(80, -20, 0.065), [0.37, -0.42, 0.10], [0.40, -0.66, 0.17]]
        ])
        (sides.isMirrored, sides.locks, sides.width, sides.thickness, sides.spread, sides.bunch, sides.taper) = (true, 3, 0.050, 0.034, 0.05, 0.45, 0.6)
        (sides.bend, sides.split, sides.strays, sides.shine, sides.twist) = (0.6, 2, 1, 0.75, 0.12)

        var crown = HairLayer("Back", guides: stride(from: 98.0, through: 262, by: 20.5).map { turn in
            let side = turn < 180 ? 1.0 : -1
            return [parting(1, side * 0.6), over(turn, 62, 0.085), over(turn, 30, 0.09), over(turn, -2, 0.08), over(turn, -30, 0.06), over(turn + (180 - turn) * 0.12, -52, 0.05)]
        })
        (crown.locks, crown.width, crown.thickness, crown.spread, crown.bunch, crown.taper) = (3, 0.082, 0.042, 0.07, 0.35, 0.4)
        (crown.bend, crown.split, crown.shine) = (0.45, 2, 0.75)

        var loose = HairLayer("Loose Strands", guides: [
            [parting(0.3, 1), over(40, 62, 0.14), over(50, 32, 0.16), front(0.35, -0.02, 0.12), [0.44, -0.16, 0.30], [0.42, -0.34, 0.36]],
            [parting(0.7, 1), over(86, 50, 0.13), over(92, 12, 0.14), [0.48, -0.25, 0.06], [0.60, -0.42, 0.12], [0.58, -0.62, 0.18]],
            [parting(1, 1), over(112, 42, 0.12), over(112, 2, 0.13), [0.44, -0.34, -0.12], [0.58, -0.54, -0.08], [0.55, -0.74, -0.02]]
        ])
        (loose.isMirrored, loose.locks, loose.width, loose.thickness, loose.spread, loose.bunch, loose.taper, loose.mess, loose.shine) = (true, 2, 0.017, 0.013, 0.03, -0.4, 0.8, 0.8, 0)
        loose.bend = 0.9

        switch self {
        case .twinBraids:
            var braid = HairLayer("Braids", kind: .braid, guides: [[over(118, -14, 0.03), [0.36, -0.42, 0.02], [0.38, -0.66, 0.24], [0.36, -1.0, 0.42], [0.35, -1.5, 0.46]]])
            (braid.isMirrored, braid.width, braid.thickness, braid.plaits, braid.tuft) = (true, 0.105, 0.070, 5, 0.6)
            return [crown, sides, fringe, loose, braid]
        case .flowing, .layered, .highPonytail: return [crown, sides, fringe, loose]
        }
    }
}
