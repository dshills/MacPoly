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
        func parting(_ share: Double, _ side: Double) -> SIMD3<Double> { over(12 - share * 6, 54 + share * 34, 0.012) + [side * 0.012, 0, 0] }
        /// A lock of the fringe: where it leaves the parting, how high it arches, and where its tip ends.
        func sweep(_ back: Double, _ side: Double, _ rise: Double, _ x: Double, _ y: Double, _ curve: Double) -> [SIMD3<Double>] {
            let root = parting(back, side), tip = front(x, y, 0.055), high = over((root.x * 0.35 + x * 0.65) * 165, 52 - back * 6, 0.10 + rise), low = front(x * 1.10 + side * curve, y + (0.30 - y) * 0.40, 0.105)
            return [root, (root + high) / 2 + [0, 0.07 + rise * 0.6, 0.005], high, low, tip]
        }
        var fringe = HairLayer("Fringe", guides: [sweep(0.04, -1, 0.02, -0.095, -0.13, 0.04), sweep(0.20, -1, 0.035, -0.255, -0.06, 0.05), sweep(0.36, -1, 0.045, -0.365, -0.26, 0.04),
                                                  sweep(0.06, 1, 0.02, 0.205, -0.06, 0.07), sweep(0.28, 1, 0.045, 0.350, -0.21, 0.05)])
        (fringe.locks, fringe.width, fringe.thickness, fringe.spread, fringe.bunch, fringe.taper, fringe.mess) = (1, 0.120, 0.060, 0, 0, 0.72, 0.2)
        (fringe.bend, fringe.split, fringe.strays, fringe.shine) = (0.22, 3, 1, 0.9)

        var small = HairLayer("Small Fringe", guides: [sweep(0.02, -1, 0.015, 0.03, -0.17, -0.03), sweep(0.14, -1, 0.03, -0.165, 0.01, 0.03), sweep(0.05, 1, 0.02, 0.10, -0.04, 0.03)])
        (small.locks, small.width, small.thickness, small.spread, small.bunch, small.taper, small.mess) = (1, 0.045, 0.034, 0.03, 0.4, 0.6, 0.4)
        (small.bend, small.shine, small.seed) = (0.35, 0.6, 4)

        var sides = HairLayer("Side Locks", guides: [
            [parting(0.4, 1), over(40, 66, 0.14), over(62, 36, 0.13), over(66, 2, 0.09), [0.345, -0.28, 0.24], [0.33, -0.52, 0.25], [0.25, -0.78, 0.31]],
            [parting(0.7, 1), over(66, 64, 0.14), over(80, 32, 0.13), over(84, -4, 0.09), [0.385, -0.34, 0.12], [0.40, -0.52, 0.15], [0.35, -0.70, 0.21]]
        ])
        (sides.isMirrored, sides.locks, sides.width, sides.thickness, sides.spread, sides.bunch, sides.taper) = (true, 1, 0.112, 0.056, 0, 0.5, 0.66)
        (sides.bend, sides.split, sides.strays, sides.shine, sides.twist) = (0.45, 3, 1, 0.9, 0.08)

        // The back falls in long locks. With braids they part in the middle and run into them.
        let isBraided = self == .twinBraids
        var crown = HairLayer("Back", guides: [98.0, 118, 138, 158, 175].map { turn in
            func to(_ share: Double) -> Double { isBraided ? turn + (122 - turn) * share : turn }
            return [parting(1, 0.6), over(turn, 68, 0.13), over(turn, 40, 0.14), over(to(0.12), 12, 0.13), over(to(0.45), -12, 0.11), over(to(0.85), -26, 0.10)] + (isBraided ? [[0.40, -0.36, -0.04]] : [over(turn, -48, 0.06)])
        })
        (crown.isMirrored, crown.locks, crown.width, crown.thickness, crown.spread, crown.bunch, crown.taper) = (true, 1, 0.125, 0.062, 0.03, 0.5, isBraided ? 0.2 : 0.45)
        (crown.bend, crown.split, crown.strays, crown.shine, crown.mess) = (0.18, 2, 1, 0.9, 0.15)

        // Shorter locks lie over the nape, below the parted back.
        var nape = HairLayer("Nape", guides: [128.0, 146, 163, 180].map { turn in
            [over(turn, 22, 0.05), over(turn, -2, 0.085), over(turn, -24, 0.085), over(turn - 3, -42, 0.075), over(turn - 6, -58, 0.085)]
        })
        (nape.isMirrored, nape.locks, nape.width, nape.thickness, nape.spread, nape.taper, nape.bend, nape.split, nape.shine, nape.mess, nape.seed) = (true, 1, 0.095, 0.045, 0.02, 0.6, 0.3, 2, 0, 0.5, 3)

        var loose = HairLayer("Loose Strands", guides: [
            [parting(0.3, 1), over(44, 66, 0.14), over(58, 34, 0.15), front(0.38, -0.02, 0.09), [0.43, -0.20, 0.30], [0.38, -0.38, 0.38]],
            [parting(0.7, 1), over(84, 58, 0.17), over(92, 16, 0.17), [0.49, -0.25, 0.06], [0.59, -0.44, 0.12], [0.54, -0.66, 0.20]],
            [parting(1, 1), over(112, 48, 0.16), over(112, 4, 0.15), [0.46, -0.34, -0.12], [0.57, -0.56, -0.08], [0.52, -0.78, -0.02]]
        ])
        (loose.isMirrored, loose.locks, loose.width, loose.thickness, loose.spread, loose.bunch, loose.taper, loose.mess, loose.shine) = (true, 1, 0.026, 0.026, 0.0, 0, 0.6, 0.4, 0)
        loose.bend = 0.35

        switch self {
        case .twinBraids:
            var braid = HairLayer("Braids", kind: .braid, guides: [[over(116, -8, 0.05), [0.395, -0.36, -0.02], [0.42, -0.58, 0.14], [0.41, -0.86, 0.36], [0.38, -1.18, 0.44], [0.37, -1.55, 0.42]]])
            (braid.isMirrored, braid.width, braid.thickness, braid.plaits, braid.tuft) = (true, 0.128, 0.098, 3.8, 0.62)
            return [nape, crown, sides, fringe, small, loose, braid]
        case .flowing, .layered, .highPonytail: return [crown, sides, fringe, small, loose]
        }
    }
}
