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
        var fringe = HairLayer("Fringe", guides: [(-0.30, -0.15), (-0.19, -0.05), (-0.09, 0.0), (0.0, -0.075), (0.10, 0.0), (0.20, -0.06), (0.31, -0.16)].map { x, y in
            let turn = x * 150
            return [over(turn * 0.35 + 8, 80, 0.05), over(turn * 0.8 + 3, 58, 0.085), over(turn, 34, 0.09), front(x * 1.02, y + 0.11, 0.075), front(x * 0.94, y, 0.05)]
        })
        (fringe.locks, fringe.width, fringe.thickness, fringe.spread, fringe.bunch, fringe.taper, fringe.mess) = (3, 0.062, 0.030, 0.055, 0.55, 0.45, 0.35)

        var sides = HairLayer("Side Locks", guides: [
            [over(20, 80, 0.05), over(56, 52, 0.08), over(66, 18, 0.07), over(64, -20, 0.055), [0.31, -0.50, 0.20], [0.27, -0.72, 0.24]],
            [over(30, 80, 0.045), over(74, 50, 0.075), over(82, 14, 0.06), over(80, -22, 0.05), [0.35, -0.42, 0.08], [0.36, -0.60, 0.12]]
        ])
        (sides.isMirrored, sides.locks, sides.width, sides.thickness, sides.spread, sides.bunch, sides.taper) = (true, 3, 0.052, 0.030, 0.045, 0.6, 0.6)

        var crown = HairLayer("Back", guides: stride(from: 95.0, through: 265, by: 21.25).map { turn in
            [over(turn, 82, 0.045), over(turn, 55, 0.075), over(turn, 25, 0.075), over(turn, -5, 0.06), over(turn, -32, 0.04)]
        })
        (crown.locks, crown.width, crown.thickness, crown.spread, crown.bunch, crown.taper) = (3, 0.085, 0.034, 0.075, 0.25, 0.25)

        var loose = HairLayer("Loose Strands", guides: [
            [over(15, 82, 0.06), over(38, 60, 0.12), over(48, 30, 0.14), front(0.33, -0.02, 0.10), [0.40, -0.18, 0.30]],
            [over(60, 78, 0.06), over(86, 48, 0.12), over(92, 10, 0.13), [0.50, -0.25, 0.06], [0.60, -0.46, 0.14]],
            [over(100, 78, 0.05), over(112, 40, 0.11), over(112, 0, 0.12), [0.44, -0.34, -0.12], [0.56, -0.58, -0.06]]
        ])
        (loose.isMirrored, loose.locks, loose.width, loose.thickness, loose.spread, loose.bunch, loose.taper, loose.mess, loose.shine) = (true, 1, 0.014, 0.011, 0.02, 0.2, 0.9, 0.8, 0)

        switch self {
        case .twinBraids:
            var braid = HairLayer("Braids", kind: .braid, guides: [[over(118, -14, 0.03), [0.36, -0.42, 0.02], [0.38, -0.66, 0.24], [0.36, -1.0, 0.42], [0.35, -1.5, 0.46]]])
            (braid.isMirrored, braid.width, braid.thickness, braid.plaits, braid.tuft) = (true, 0.098, 0.062, 6, 0.55)
            return [crown, sides, fringe, loose, braid]
        case .flowing, .layered, .highPonytail: return [crown, sides, fringe, loose]
        }
    }
}
