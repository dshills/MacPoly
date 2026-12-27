import Foundation
import simd

/// Drawn hairstyles to start from. Their guides are laid around the head that wears them.
public enum LayeredCut: String, Sendable, CaseIterable, Codable, Identifiable {
    case twinBraids, flowing, layered, highPonytail, ribbonBraids
    public var id: String { rawValue }

    public func layers(on head: HairHead) -> [HairLayer] {
        layers(brow: head.brow, radius: { head.radius($0) })
    }

    /// Same names, lock counts and guide topology as a fitted cut, without a
    /// mesh. Use only to validate saved layer edits before replacing a draft.
    public var validationLayers: [HairLayer] {
        layers(brow: 0, radius: { _ in 0.45 })
    }

    private func layers(brow: Double, radius: (SIMD3<Double>) -> Double) -> [HairLayer] {
        /// A place over the skin. The turn goes from the face to the left, both in degrees.
        func over(_ turn: Double, _ tilt: Double, _ lift: Double) -> SIMD3<Double> {
            let way = HairHead.way(turn * .pi / 180, tilt * .pi / 180)
            // Hair stands off most at the sides and at the height of the eyes, so that it frames the face.
            let aside = 0.35 + 0.65 * way.x * way.x, high = (way.y + 0.05) / 0.95, wide = puff * aside * max(0, 1 - high * high)
            return way * (radius(way) + lift * close + wide)
        }
        let face = radius([0, 0, 1]), close = self == .highPonytail ? 1 : 0.70, puff = self == .highPonytail ? 0.04 : 0.145
        /// The fringe goes down to the brows of whoever wears it.
        let brows = min(0.08, max(-0.20, brow - 0.025))
        func front(_ x: Double, _ y: Double, _ off: Double) -> SIMD3<Double> { let bend = max(0, 1 - pow(x / (face * 1.12), 2)); return [x, y, face * bend.squareRoot() + off] }
        // Hair leaves a clear parting a little to the left of the middle, rises from it and falls in arcs.
        func parting(_ share: Double, _ side: Double) -> SIMD3<Double> { over(12 - share * 6, 54 + share * 34, 0.075 / close) + [side * 0.010, 0, 0] }
        /// A lock of the fringe: where it leaves the parting, how high it arches, and where its tip ends.
        func sweep(_ back: Double, _ side: Double, _ rise: Double, _ x: Double, _ y: Double, _ curve: Double) -> [SIMD3<Double>] {
            let y = y + brows, root = parting(0.35 + back * 0.8, side), tip = front(x, y, 0.055), high = over((root.x * 0.35 + x * 0.65) * 165, 52 - back * 6, 0.10 + rise), low = front(x * 1.10 + side * curve, y + (0.30 - y) * 0.40, 0.105)
            return [root, (root + high) / 2 + [0, 0.030 + rise * 0.5, 0.005], high, low, tip]
        }
        // Two wide locks on each side begin in one line along the parting and cover the roots of all others.
        var cover = HairLayer("Parting", guides: [
            [over(-7, 64, 0.095 / close), over(20, 67, 0.115), over(46, 46, 0.135), over(62, 22, 0.125), over(68, 2, 0.095)],
            [over(-60, 84, 0.095 / close), over(58, 79, 0.128), over(80, 56, 0.140), over(88, 30, 0.135), over(92, 6, 0.105)]
        ])
        (cover.isMirrored, cover.locks, cover.width, cover.thickness, cover.taper, cover.split, cover.shine, cover.depth, cover.bend, cover.mess, cover.seed) = (true, 1, 0.165, 0.045, 0.5, 2, 0.9, 0, 0.1, 0.1, 9)

        // One lock runs back over the end of the parting.
        var swept = HairLayer("Crown", guides: [[over(10, 62, 0.100 / close), over(4, 78, 0.128), over(180, 82, 0.138), over(180, 60, 0.150), over(180, 34, 0.145), over(180, 10, 0.125)]])
        (swept.locks, swept.width, swept.thickness, swept.taper, swept.bend, swept.split, swept.shine, swept.depth, swept.mess, swept.seed) = (1, 0.22, 0.034, 0.45, 0.12, 2, 0.9, 0, 0.1, 21)

        // Slim locks leave one point of the parting and fan out: down to the brows in the middle, to the cheeks at the temples.
        var fringe = HairLayer("Fringe", guides: [
            sweep(0.02, -1, 0.030, -0.030, -0.125, -0.05), sweep(0.07, -1, 0.040, -0.105, -0.060, 0.01), sweep(0.13, -1, 0.045, -0.195, -0.025, 0.02), sweep(0.21, -1, 0.050, -0.285, -0.235, 0.03), sweep(0.32, -1, 0.055, -0.340, -0.430, 0.04),
            sweep(0.05, 1, 0.035, 0.080, -0.075, 0.03), sweep(0.11, 1, 0.040, 0.180, -0.025, 0.02), sweep(0.20, 1, 0.050, 0.270, -0.185, 0.02), sweep(0.31, 1, 0.055, 0.340, -0.380, 0.04)])
        (fringe.locks, fringe.width, fringe.thickness, fringe.spread, fringe.bunch, fringe.taper, fringe.mess) = (1, 0.092, 0.046, 0, 0, 0.55, 0.1)
        (fringe.bend, fringe.split, fringe.strays, fringe.shine, fringe.depth) = (0.32, 2, 0, 0.9, 0)

        // Single hairs come loose from it and cross the face.
        var small = HairLayer("Small Fringe", guides: [sweep(0.10, -1, 0.060, -0.165, -0.250, 0.09), sweep(0.05, 1, 0.055, 0.035, -0.175, -0.09), sweep(0.18, 1, 0.070, 0.225, -0.290, 0.08), sweep(0.24, -1, 0.075, -0.300, -0.330, 0.10)])
        (small.locks, small.width, small.thickness, small.spread, small.bunch, small.taper, small.mess) = (1, 0.015, 0.015, 0, 0.4, 0.6, 0.3)
        (small.bend, small.shine, small.seed) = (0.55, 0, 4)

        var sides = HairLayer("Side Locks", guides: [
            [parting(0.3, 1), over(30, 68, 0.12), over(47, 38, 0.105), over(55, 8, 0.055), [0.345, -0.18, 0.27], [0.33, -0.36, 0.29]],
            [parting(0.4, 1), over(40, 66, 0.14), over(62, 36, 0.13), over(66, 2, 0.07), [0.385, -0.28, 0.23], [0.36, -0.52, 0.25], [0.27, -0.80, 0.31]],
            [parting(0.7, 1), over(66, 64, 0.14), over(80, 32, 0.13), over(84, -4, 0.09), [0.425, -0.34, 0.10], [0.40, -0.54, 0.13], [0.33, -0.74, 0.19]]
        ])
        (sides.isMirrored, sides.locks, sides.width, sides.thickness, sides.spread, sides.bunch, sides.taper) = (true, 1, 0.112, 0.056, 0, 0.5, 0.66)
        (sides.bend, sides.split, sides.strays, sides.shine, sides.twist) = (0.45, 2, 0, 0.9, 0.08)

        // Below them lies a softer row that hides the scalp above the forehead.
        var below = HairLayer("Under Fringe", guides: [sweep(0.10, -1, 0.0, -0.105, -0.02, 0.02), sweep(0.12, 1, 0.0, 0.150, -0.03, 0.02)].map { $0.map { $0 - [0, 0, 0.022] } })
        (below.locks, below.width, below.thickness, below.spread, below.taper, below.bend, below.shine, below.depth, below.mess, below.seed) = (1, 0.125, 0.035, 0, 0.35, 0.1, 0, 0, 0.1, 12)

        // The back falls in long locks. With braids they part in the middle and run into them.
        let isBraided = self == .twinBraids || self == .ribbonBraids
        /// Strands run together where a braid begins, lie around its first links and end there in points.
        func gathered(_ turn: Double) -> [SIMD3<Double>] {
            let side = (turn - 84) / 91, around = (side - 0.5) * 0.10
            return [[0.375 - side * 0.09, -0.28 - side * 0.07, -0.20 - side * 0.05], [0.362 - around * 0.6, -0.42, -0.145 - around * 0.5], [0.352 - around * 0.3, -0.56, 0.01]]
        }
        var crown = HairLayer("Back", guides: [84.0, 102, 120, 138, 158, 175].map { turn in
            func to(_ share: Double) -> Double { isBraided ? turn + (122 - turn) * share : turn }
            return [parting(0.74, 0.3), over(turn, 74, 0.150), over(turn, 40, 0.14), over(to(0.12), 12, 0.13), over(to(0.45), -12, 0.11)] + (isBraided ? [] : [over(turn, -26, 0.10)]) + (isBraided ? gathered(turn) : [over(turn, -48, 0.06)])
        })
        (crown.isMirrored, crown.locks, crown.width, crown.thickness, crown.spread, crown.bunch, crown.taper) = (true, 1, 0.125, 0.062, 0.03, isBraided ? 0.9 : 0.5, isBraided ? 0.75 : 0.45)
        (crown.bend, crown.split, crown.strays, crown.shine, crown.mess) = (isBraided ? 0.12 : 0.18, isBraided ? 1 : 2, 0, 0.9, isBraided ? 0.08 : 0.15)

        // Shorter locks lie over the nape, below the parted back.
        var nape = HairLayer("Nape", guides: [128.0, 146, 163, 180].map { turn in
            // With braids they run into them as well.
            func to(_ share: Double) -> Double { turn + (126 - turn) * share }
            return isBraided ? [over(turn, 16, 0.05), over(to(0.06), -14, 0.085), over(to(0.28), -36, 0.080), over(to(0.72), -45, 0.060), [0.335, -0.44, -0.12], [0.345, -0.55, 0.0]]
                : [over(turn, 22, 0.05), over(turn, -2, 0.085), over(turn, -24, 0.085), over(turn - 3, -42, 0.075), over(turn - 6, -58, 0.085)]
        })
        (nape.isMirrored, nape.locks, nape.width, nape.thickness, nape.spread, nape.taper, nape.bend, nape.split, nape.shine, nape.mess, nape.seed) = (true, 1, 0.095, 0.045, 0.02, isBraided ? 0.7 : 0.6, isBraided ? 0.05 : 0.3, isBraided ? 1 : 2, 0, isBraided ? 0.1 : 0.5, 3)

        // Short wisps end the hair softly on the neck.
        var wisps = HairLayer("Nape Wisps", guides: [96.0, 116, 135, 153, 171].enumerated().map { i, turn in
            [over(turn, -20, 0.040), over(turn, -40, 0.065), over(turn - 3, -58, 0.065), over(turn - 6, isBraided ? [-73, -68, -77, -66, -74][i] : i % 2 == 0 ? -72 : -66, 0.060)]
        })
        (wisps.isMirrored, wisps.locks, wisps.width, wisps.thickness, wisps.taper, wisps.bend, wisps.split, wisps.shine, wisps.depth, wisps.mess, wisps.seed) = (true, 1, 0.075, 0.03, 0.75, 0.3, 2, 0, 0, 0.3, 17)

        var loose = HairLayer("Loose Strands", guides: [
            [parting(0.3, 1), over(44, 66, 0.14), over(58, 34, 0.15), front(0.34, -0.02, 0.07), [0.41, -0.20, 0.28], [0.33, -0.38, 0.35]],
            [parting(0.7, 1), over(84, 58, 0.17), over(92, 16, 0.17), [0.47, -0.25, 0.06], [0.52, -0.44, 0.12], [0.44, -0.66, 0.20]],
            [parting(1, 1), over(112, 48, 0.16), over(112, 4, 0.15), [0.44, -0.34, -0.12], [0.49, -0.56, -0.08], [0.43, -0.78, -0.02]]
        ])
        (loose.isMirrored, loose.locks, loose.width, loose.thickness, loose.spread, loose.bunch, loose.taper, loose.mess, loose.shine) = (true, 1, 0.026, 0.026, 0.0, 0, 0.6, 0.4, 0)
        loose.bend = 0.35

        /// Wide locks on top carry a band of light and part in dark gaps. The rows below them and single hairs stay calm.
        func toned(_ layers: [HairLayer]) -> [HairLayer] {
            layers.map {
                var layer = $0
                let isOnTop = layer.shine > 0 && layer.width >= 0.06
                layer.shine = isOnTop ? 0.6 : 0
                if isOnTop { (layer.gaps, layer.depth) = (0.5, max(layer.depth, 0.3)) }
                return layer
            }
        }
        switch self {
        case .twinBraids, .ribbonBraids:
            var braid = HairLayer("Braids", kind: .braid, guides: [[[0.318, -0.30, -0.205], [0.330, -0.42, -0.135], [0.345, -0.58, 0.07], [0.355, -0.84, 0.38], [0.335, -1.16, 0.50], [0.33, -1.55, 0.50]]])
            (braid.isMirrored, braid.width, braid.thickness, braid.plaits, braid.tuft) = (true, 0.118, 0.095, 4.2, 0.58)
            guard self == .ribbonBraids else {
                return toned([wisps, nape, crown, sides, cover, swept, below, fringe, small, loose, braid])
            }
            // A high part opens into two unequal fans. Arch the guides away
            // from the forehead before turning back past the temples.
            func fan(_ side: Double, _ lift: Double, _ end: SIMD3<Double>) -> [SIMD3<Double>] {
                // Leave the part high, roll toward the light, then open into
                // a soft S at the temple. Keep the outer turns off the skull
                // even past the edge of the forehead's projected ellipse.
                let outside = abs(end.x) > 0.4
                let start = front(0.04 + 0.22 * lift, brows + 0.24 + lift, -0.008)
                let rise = front(0.04 + side * 0.06, brows + 0.295 + lift, 0.083)
                let peak = front(0.035 + side * 0.145, brows + 0.293 + lift, 0.129)
                let arc = front(0.025 + side * 0.216, brows + 0.218 + lift, 0.171)
                let x = end.x * (outside ? 0.69 : 0.89)
                let turn = SIMD3(x, brows + 0.078 + lift, max(end.z + 0.07, front(x, 0, 0.162).z))
                let near = SIMD3(end.x * (outside ? 0.90 : 1.05), end.y + (outside ? -0.014 : 0.073), end.z + 0.069)
                return [start, rise, peak, arc, turn, near, end]
            }
            fringe.guides = [
                fan(-1, -0.035, front(-0.34, brows - 0.115, 0.152)),
                fan(-1, 0.018, [-0.48, brows - 0.06, 0.28]),
                [front(0.025, brows + 0.27, 0.012), front(-0.012, brows + 0.368, 0.073),
                 front(-0.136, brows + 0.414, 0.081), front(-0.243, brows + 0.329, 0.144),
                 [-0.39, brows + 0.134, 0.32], [-0.525, brows + 0.022, 0.26], [-0.62, brows + 0.055, 0.21]],
                fan(1, -0.052, front(0.33, brows - 0.12, 0.119)),
                fan(1, 0.026, [0.49, brows - 0.008, 0.26]),
                fan(1, 0.081, [0.58, brows + 0.069, 0.17])]
            (fringe.width, fringe.thickness, fringe.bend, fringe.taper, fringe.mess) = (0.071, 0.036, 0.10, 0.63, 0.06)
            fringe.strays = 1
            fringe.smoothing = 0.92
            below.guides = [-1.0, 1.0].map { sign in
                [parting(0.22, sign), front(0.04 + sign * 0.09, brows + 0.26, 0.03),
                 front(0.04 + sign * 0.20, brows + 0.125, 0.056), front(sign * 0.33, brows - 0.08, 0.068)]
            }
            below.width = 0.105
            small.guides = [
                [front(0.044, brows + 0.25, 0.044), front(-0.039, brows + 0.22, 0.13),
                 front(-0.19, brows + 0.072, 0.165), front(-0.335, brows - 0.015, 0.158),
                 front(-0.43, brows + 0.01, 0.16)],
                [front(0.04, brows + 0.25, 0.052), front(0.053, brows + 0.15, 0.09),
                 front(0.12, brows + 0.095, 0.094), front(0.15, brows + 0.03, 0.101)],
                fan(1, -0.026, [0.53, brows - 0.21, 0.22]),
                fan(-1, 0.011, [-0.52, brows - 0.17, 0.24])]
            (small.bend, small.width, small.thickness, small.mess) = (0.13, 0.013, 0.009, 0.13)
            small.smoothing = 0.85
            var curls = HairLayer("Temple Curls", guides: [
                [over(43, 54, 0.146), [0.39, 0.32, 0.33], [0.64, 0.15, 0.275],
                 [0.66, -0.009, 0.27], [0.52, -0.18, 0.30], [0.53, -0.34, 0.34], [0.69, -0.36, 0.26]],
                [over(-44, 56, 0.13), [-0.41, 0.25, 0.34], [-0.57, 0.09, 0.34],
                 [-0.60, -0.06, 0.33], [-0.74, -0.16, 0.30], [-0.86, -0.105, 0.23]],
                [over(-57, 36, 0.17), [-0.46, 0.05, 0.35], [-0.64, -0.19, 0.35],
                 [-0.66, -0.31, 0.32], [-0.55, -0.47, 0.36], [-0.63, -0.58, 0.33]]])
            (curls.locks, curls.width, curls.thickness, curls.taper, curls.split) = (1, 0.043, 0.020, 0.52, 2)
            (curls.spread, curls.bend, curls.mess, curls.depth, curls.shine) = (0, 0.06, 0.1, 0, 0)
            var tendrils = HairLayer("Flyaways", guides: [
                [over(37, 60, 0.17), [0.39, 0.52, 0.21], [0.61, 0.42, 0.20], [0.62, 0.29, 0.19], [0.49, 0.22, 0.21]],
                [over(62, 35, 0.14), [0.46, 0.16, 0.27], [0.59, 0.01, 0.29], [0.68, -0.05, 0.22], [0.75, 0.04, 0.12]],
                [over(78, 20, 0.15), [0.50, 0.03, 0.13], [0.58, -0.08, 0.12], [0.53, -0.23, 0.15], [0.44, -0.32, 0.22]],
                [over(74, 15, 0.18), [0.49, -0.15, 0.19], [0.59, -0.29, 0.17], [0.65, -0.24, 0.13]]])
            (tendrils.isMirrored, tendrils.locks, tendrils.width, tendrils.thickness) = (true, 1, 0.016, 0.010)
            (tendrils.spread, tendrils.bend, tendrils.taper, tendrils.mess, tendrils.depth) = (0, 0.05, 0.75, 0.12, 0)
            curls.smoothing = 0.72
            tendrils.smoothing = 0.78
            let pin = over(-49, 62, 0.205) + SIMD3(0.008, 0.037, -0.018)
            var bow = HairLayer("Crown Bow", kind: .bow, guides: [[pin, pin + SIMD3(0.30, 0.008, 0.06)]])
            (bow.width, bow.thickness, bow.length, bow.fold) = (0.276, 0.19, 1.12, 0.76)
            var layers = toned([wisps, nape, crown, sides, cover, swept, below, fringe, small, loose, braid])
            for i in layers.indices where layers[i].shine > 0 {
                // A broader band across the crown, a finer glint at each crossing.
                layers[i].shine = layers[i].kind == .braid ? 0.23 : 0.36
                layers[i].depth = 0
                layers[i].gaps = 0
            }
            return layers + [curls, tendrils, bow]
        case .flowing:
            // Long locks fall behind the shoulders and spread toward their tips.
            var long = HairLayer("Long Locks", guides: [100.0, 121, 142, 162, 180].enumerated().map { i, turn in
                let a = turn * .pi / 180, wide = 0.50 + 0.05 * Double(i % 2), low = -1.45 - 0.16 * Double((i * 2) % 3)
                func hang(_ y: Double, _ r: Double, _ extra: Double = 0) -> SIMD3<Double> { [sin(a + extra) * r, y, cos(a + extra) * r * 0.9 - 0.06] }
                // The first one on each side falls in front of the shoulder and rests on the chest.
                if i == 0 { return [parting(0.74, 0.3), over(turn, 74, 0.150), over(turn, 38, 0.14), over(turn, 6, 0.12), [0.43, -0.36, 0.02], [0.37, -0.70, 0.30], [0.35, -1.05, 0.46], [0.31, -1.50, 0.50]] }
                return [parting(0.74, 0.3), over(turn, 74, 0.150), over(turn, 38, 0.14), over(turn, 6, 0.12), hang(-0.36, 0.47), hang(-0.75, wide, 0.08), hang(-1.10, wide + 0.08, -0.06), hang(low, wide + 0.04, 0.10)]
            })
            (long.isMirrored, long.locks, long.width, long.thickness, long.spread, long.bunch, long.taper) = (true, 1, 0.180, 0.075, 0, 0, 0.62)
            (long.bend, long.split, long.strays, long.shine, long.mess, long.seed) = (0.24, 5, 1, 0.9, 0.55, 5)
            // A second row fills the places between the long locks from below, so that the hair stays one mass and opens only near its ends.
            var under = HairLayer("Long Under", guides: [111.0, 131, 152, 171].enumerated().map { i, turn in
                let a = turn * .pi / 180, low = -1.32 - 0.13 * Double((i * 3) % 4)
                func hang(_ y: Double, _ r: Double) -> SIMD3<Double> { [sin(a) * r, y, cos(a) * r * 0.9 - 0.06] }
                return [over(turn, 60, 0.09), over(turn, 34, 0.09), over(turn, 6, 0.08), hang(-0.36, 0.43), hang(-0.75, 0.48), hang(-1.10, 0.53), hang(low, 0.52)]
            })
            (under.isMirrored, under.locks, under.width, under.thickness, under.spread, under.bunch, under.taper) = (true, 1, 0.170, 0.055, 0, 0, 0.55)
            (under.bend, under.split, under.strays, under.mess, under.seed) = (0.12, 3, 0, 0.35, 21)
            // The locks of the neck only close the gaps between the long ones, so they lie close to the skin and never come through.
            nape.guides = [128.0, 146, 163, 180].map { turn in [over(turn, 22, 0.03), over(turn, -2, 0.04), over(turn, -24, 0.03), over(turn, -42, 0.02), over(turn, -56, 0.02)] }
            (nape.bend, nape.split, nape.mess) = (0.1, 1, 0.1)
            return toned([nape, under, long, sides, cover, swept, below, fringe, small, loose])
        case .layered:
            // Short locks lie over each other from the crown down and flick out at the ends.
            func row(_ name: String, _ turns: [Double], _ top: Double, _ end: Double, _ lift: Double, _ seed: UInt64) -> HairLayer {
                var layer = HairLayer(name, guides: turns.enumerated().map { i, turn in
                    // Neighbors end at different heights, so that no straight edge runs around the head.
                    let end = end - [0.0, 19, 7, 27][i % 4]
                    return [parting(1, 0.6), over(turn, 70, 0.12), over(turn, (top + end) / 2 + 12, 0.13 + lift), over(turn, end + 18, 0.10 + lift), over(turn - 5, end, 0.125 + lift)]
                })
                (layer.isMirrored, layer.locks, layer.width, layer.thickness, layer.taper, layer.bend, layer.split, layer.shine, layer.mess, layer.seed) = (true, 1, 0.135, 0.058, 0.55, 0.2, 2, 0.9, 0.2, seed)
                return layer
            }
            (sides.guides, sides.split) = (sides.guides.map { Array($0.prefix(4)) + [$0[4] + [0.03, 0, 0.03]] }, 2)
            // Longer locks follow the neck and flick out below, so that the outline narrows from the ears down.
            nape.guides = [104.0, 120, 136, 152, 167, 180].enumerated().map { i, turn in
                let a = turn * .pi / 180, low = -0.80 - 0.10 * Double((i * 2) % 3)
                return [over(turn, 20, 0.05), over(turn, -6, 0.075), over(turn, -28, 0.055), [sin(a) * 0.27, -0.56, cos(a) * 0.25 - 0.11], [sin(a) * 0.30, low + 0.10, cos(a) * 0.27 - 0.15], [sin(a - 0.1) * 0.40, low, cos(a - 0.1) * 0.34 - 0.19]]
            }
            (nape.width, nape.thickness, nape.taper, nape.bend, nape.mess) = (0.105, 0.045, 0.68, 0.2, 0.4)
            // Slim locks of many lengths lie between the wide ones, so that the ends run out softly.
            var slim = HairLayer("Slim Ends", guides: [92.0, 107, 117, 131, 143, 158, 168, 177].enumerated().map { i, turn in
                let end = [-24.0, 2, -46, -12, -38, 8, -30, -52][i]
                return [over(turn, 62, 0.10), over(turn, 34, 0.135), over(turn + 2, (34 + end) / 2, 0.13), over(turn + 1, end + 12, 0.115), over(turn - 7, end, 0.145)]
            })
            (slim.isMirrored, slim.locks, slim.width, slim.thickness, slim.taper, slim.bend, slim.shine, slim.mess, slim.seed) = (true, 1, 0.055, 0.03, 0.8, 0.3, 0, 0.35, 31)
            return toned([nape, row("Lower Row", [80, 95, 110, 125, 140, 155, 170, 180], 60, -30, -0.04, 6), row("Middle Row", [88, 103, 119, 134, 150, 165, 180], 64, -14, -0.005, 9), row("Upper Row", [84, 100, 116, 132, 148, 164, 180], 70, 12, 0.03, 7), slim, sides, cover, swept, below, fringe, small, loose])
        case .highPonytail:
            // All hair runs up into one place high at the back, and falls from there.
            let knot = over(180, 46, 0.09), away = simd_normalize(knot)
            var pulled = HairLayer("Pulled Back", guides: [44.0, 66, 88, 110, 132, 154, 173].map { turn in
                let low = turn < 60 ? 30.0 : turn < 80 ? 4 : turn < 100 ? -32 : turn < 120 ? -46 : -56
                return [over(turn, low, 0.01), over(turn + (180 - turn) * 0.10, low + (48 - low) * 0.35, 0.07), over(turn + (180 - turn) * 0.42, low + (54 - low) * 0.75, 0.085), knot]
            })
            (pulled.isMirrored, pulled.locks, pulled.width, pulled.thickness, pulled.spread, pulled.bunch, pulled.taper, pulled.bend, pulled.shine, pulled.mess) = (true, 1, 0.125, 0.045, 0.02, 0.8, 0.15, 0.05, 0.9, 0.15)
            var top = HairLayer("Pulled Over", guides: [-62.0, -38, -13, 13, 38, 62].map { turn in
                [over(turn, 48, 0.02), over(turn, 66, 0.07), over(turn, 88, 0.075), over(180 - turn * 0.5, 66, 0.08), knot]
            })
            (top.locks, top.width, top.thickness, top.spread, top.taper, top.bend, top.shine, top.mess, top.seed) = (1, 0.115, 0.045, 0, 0.15, 0.04, 0.9, 0.15, 2)
            var tail = HairLayer("Tail", guides: [(-0.10, 0.0), (0.10, 0.0), (0.0, 0.05), (-0.05, -0.06), (0.05, -0.06)].enumerated().map { i, way in
                let (x, y) = way, back = knot.z - 0.30 + y
                return [knot + [x * 0.3, y * 0.3, 0], knot + away * 0.17 + [x * 0.6, 0.03 + y, 0], [x * 1.3, knot.y + 0.02 + y, back], [x * 1.9, -0.05, back - 0.07], [x * 2.1, -0.60, back - 0.02], [x * 2.4 + 0.03, -1.08 - 0.12 * Double(i % 3), back - 0.09]]
            })
            (tail.locks, tail.width, tail.thickness, tail.spread, tail.bunch, tail.taper, tail.bend, tail.split, tail.strays, tail.shine, tail.seed, tail.hasRibbon) = (2, 0.095, 0.075, 0.05, 0.1, 0.5, 0.3, 3, 1, 0.9, 8, true)
            // Slim strands end above and below the wide ones, so that the tail runs out softly.
            var ends = HairLayer("Tail Strands", guides: [(-0.13, -0.86), (0.14, -0.98), (0.02, -1.44), (-0.07, -1.30), (0.09, -0.74), (-0.02, -1.12)].enumerated().map { i, way in
                let (x, low) = way, back = knot.z - 0.30 + [0.06, -0.05, 0.0, -0.08, 0.03, 0.08][i]
                return [knot + [x * 0.3, 0, 0], knot + away * 0.17 + [x * 0.6, 0.03, 0], [x * 1.4, knot.y + 0.02, back], [x * 2.0, -0.05, back - 0.07], [x * 2.2, low * 0.55, back - 0.03], [x * 2.7, low, back - 0.13]]
            })
            (ends.locks, ends.width, ends.thickness, ends.taper, ends.bend, ends.shine, ends.mess, ends.seed) = (1, 0.050, 0.04, 0.8, 0.35, 0, 0.3, 14)
            return toned([pulled, top, tail, ends, sides, cover, below, fringe, small])
        }
    }
}
