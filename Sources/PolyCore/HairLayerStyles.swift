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
        // Hair leaves a clear parting a little to the left of the middle, rises from it and falls in arcs.
        func parting(_ share: Double, _ side: Double) -> SIMD3<Double> { over(12 - share * 6, 50 + share * 38, 0.035) + [side * 0.012, 0, 0] }
        /// A lock of the fringe: where it leaves the parting, how high it arches, and where its tip ends.
        func sweep(_ back: Double, _ side: Double, _ rise: Double, _ x: Double, _ y: Double, _ curve: Double) -> [SIMD3<Double>] {
            let root = parting(back, side), tip = front(x, y, 0.055), high = over((root.x * 0.35 + x * 0.65) * 165, 52 - back * 6, 0.10 + rise), low = front(x * 1.10 + side * curve, y + (0.30 - y) * 0.40, 0.105)
            return [root, (root + high) / 2 + [0, 0.055 + rise * 0.5, 0.02], high, low, tip]
        }
        var fringe = HairLayer("Fringe", guides: [sweep(0.05, -1, 0.02, -0.06, -0.06, 0.03), sweep(0.18, -1, 0.03, -0.215, -0.09, 0.05), sweep(0.32, -1, 0.04, -0.335, -0.21, 0.05),
                                                  sweep(0.08, 1, 0.02, 0.175, -0.05, 0.05), sweep(0.28, 1, 0.04, 0.325, -0.18, 0.05)])
        (fringe.locks, fringe.width, fringe.thickness, fringe.spread, fringe.bunch, fringe.taper, fringe.mess) = (2, 0.098, 0.050, 0.05, 0.4, 0.55, 0.35)
        (fringe.bend, fringe.split, fringe.strays, fringe.shine) = (0.30, 3, 1, 0.9)

        var small = HairLayer("Small Fringe", guides: [sweep(0.02, -1, 0.0, -0.005, -0.135, -0.03), sweep(0.12, -1, 0.02, -0.14, 0.0, 0.03), sweep(0.05, 1, 0.01, 0.085, 0.005, 0.03), sweep(0.2, 1, 0.03, 0.255, -0.035, 0.03)])
        (small.locks, small.width, small.thickness, small.spread, small.bunch, small.taper, small.mess) = (2, 0.036, 0.028, 0.03, 0.4, 0.7, 0.5)
        (small.bend, small.shine, small.seed) = (0.5, 0.6, 4)

        var sides = HairLayer("Side Locks", guides: [
            [parting(0.4, 1), over(40, 66, 0.14), over(62, 36, 0.13), over(66, 2, 0.09), [0.345, -0.28, 0.24], [0.33, -0.52, 0.25], [0.25, -0.78, 0.31]],
            [parting(0.7, 1), over(66, 64, 0.14), over(80, 32, 0.13), over(84, -4, 0.09), [0.385, -0.34, 0.12], [0.40, -0.52, 0.15], [0.35, -0.70, 0.21]]
        ])
        (sides.isMirrored, sides.locks, sides.width, sides.thickness, sides.spread, sides.bunch, sides.taper) = (true, 2, 0.070, 0.044, 0.045, 0.5, 0.65)
        (sides.bend, sides.split, sides.strays, sides.shine, sides.twist) = (0.55, 3, 1, 0.9, 0.08)

        var crown = HairLayer("Back", guides: stride(from: 100.0, through: 260, by: 22.8).map { turn in
            let side = turn < 180 ? 1.0 : -1
            return [parting(1, side * 0.6), over(turn, 68, 0.13), over(turn, 40, 0.135), over(turn, 8, 0.115), over(turn, -20, 0.08), over(turn + (180 - turn) * 0.10, -46, 0.05)]
        })
        (crown.locks, crown.width, crown.thickness, crown.spread, crown.bunch, crown.taper) = (2, 0.105, 0.055, 0.07, 0.35, 0.45)
        (crown.bend, crown.split, crown.shine) = (0.40, 3, 0.9)

        // Hair is gathered loosely from the temple and the back into the start of each braid.
        var gather = HairLayer("Gathered", guides: [
            [over(70, 40, 0.09), over(92, 14, 0.09), over(110, -8, 0.10), [0.39, -0.30, -0.03]],
            [over(150, 30, 0.08), over(140, 2, 0.09), over(128, -18, 0.09), [0.38, -0.31, -0.06]],
            [over(172, 0, 0.06), over(158, -20, 0.07), over(138, -30, 0.08), [0.37, -0.34, -0.06]]
        ])
        (gather.isMirrored, gather.locks, gather.width, gather.thickness, gather.spread, gather.bunch, gather.taper, gather.bend, gather.shine) = (true, 2, 0.070, 0.045, 0.05, 0.8, 0.25, 0.2, 0)

        var loose = HairLayer("Loose Strands", guides: [
            [parting(0.3, 1), over(38, 66, 0.17), over(52, 34, 0.18), front(0.36, -0.02, 0.13), [0.43, -0.20, 0.30], [0.38, -0.38, 0.38]],
            [parting(0.7, 1), over(84, 58, 0.17), over(92, 16, 0.17), [0.49, -0.25, 0.06], [0.59, -0.44, 0.12], [0.54, -0.66, 0.20]],
            [parting(1, 1), over(112, 48, 0.16), over(112, 4, 0.15), [0.46, -0.34, -0.12], [0.57, -0.56, -0.08], [0.52, -0.78, -0.02]]
        ])
        (loose.isMirrored, loose.locks, loose.width, loose.thickness, loose.spread, loose.bunch, loose.taper, loose.mess, loose.shine) = (true, 1, 0.022, 0.017, 0.03, 0, 0.7, 0.4, 0)
        loose.bend = 0.35

        switch self {
        case .twinBraids:
            var braid = HairLayer("Braids", kind: .braid, guides: [[over(116, -8, 0.05), [0.395, -0.36, -0.02], [0.42, -0.58, 0.14], [0.41, -0.86, 0.36], [0.38, -1.18, 0.44], [0.37, -1.55, 0.42]]])
            (braid.isMirrored, braid.width, braid.thickness, braid.plaits, braid.tuft) = (true, 0.128, 0.098, 3.8, 0.62)
            return [crown, gather, sides, fringe, small, loose, braid]
        case .flowing, .layered, .highPonytail: return [crown, sides, fringe, small, loose]
        }
    }
}
