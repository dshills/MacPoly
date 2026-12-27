import Foundation
import simd

/// A boot with a block heel, a slim ankle and a worn, stiff toe. The soft boot is the plain one, cut from the foot.
struct HeeledBoot {
    typealias V = SIMD3<Double>

    /// One foot, seen from its heel to its toe.
    private struct Foot {
        let limb: [V], ahead: V, left: V
        var heel = 0.0, long = 1.0
        /// How high the heel of the foot stands above its ball.
        var raise = 0.0
        /// How far behind the ankle the body's own heel ends, along `forward`. A walking foot rolls over this line.
        var pivot = Double.infinity
        /// How far a place lies between the heel at 0 and the toe at 1.
        func share(_ p: V) -> Double { (simd_dot(p, ahead) - heel) / long }
        /// How high the skin under the foot is there, above the floor.
        func rise(_ share: Double) -> Double { raise * min(1, max(0, (0.66 - share) / 0.56)) }
    }

    private let feet: [Foot], up: V, forward: V, floor: Double, u: Double
    /// Where the heel ends in front, and where the sole meets the ground again.
    private static let heelEnd = 0.30, archStart = 0.335, archEnd = 0.52
    /// The slope behind that line: as steep as the 22 degrees at which a walking heel lands, and never higher than this share of the body.
    private static let heelSlope = tan(22 * Double.pi / 180), heelLift = 0.008

    init(_ skin: [V], body: FittingBody, floor: Double) {
        (up, forward, u, self.floor) = (body.up, body.forward, body.height, floor)
        let up = body.up, legs = body.legs
        feet = legs.indices.map { side in
            let behind = skin.filter { simd_dot($0 - legs[side][2], body.forward) < 0 && simd_distance($0, legs[side][2]) < simd_distance($0, legs[1 - side][2]) }
            let stands = (behind.map { simd_dot($0, up) }.min() ?? floor) - floor, raise = stands < body.height * 0.002 ? 0 : stands
            let low = skin.filter { simd_dot($0, up) - floor < body.height * 0.022 + raise && simd_distance($0, legs[side][2]) < simd_distance($0, legs[1 - side][2]) }
            let middle = low.reduce(V.zero, +) / Double(max(1, low.count)), way = middle - legs[side][2], flat = way - up * simd_dot(way, up)
            // A foot turned out keeps its own direction, but nothing turns it around.
            let ahead = simd_dot(flat, body.forward) > simd_length(flat) * 0.5 ? simd_normalize(flat) : body.forward
            var foot = Foot(limb: legs[side], ahead: ahead, left: simd_cross(up, ahead))
            foot.raise = raise
            // Measured like `BodyMeasure.heel`, which places the feet of a walk.
            let limb = legs[side], sole = floor + (simd_distance(limb[0], limb[1]) + simd_distance(limb[1], limb[2])) * 0.06
            let bare = body.points.indices.filter { simd_dot(body.points[$0], up) < sole && body.pulls[$0].shares.reduce(Float(0)) { body.legSides[side].contains(Int($1.bone)) ? $0 + $1.share : $0 } > 0.5 }
            if let most = bare.map({ simd_dot(limb[2] - body.points[$0], body.forward) }).max() { foot.pivot = most }
            let reach = low.map { simd_dot($0, ahead) }
            if let near = reach.min(), let far = reach.max(), far > near { (foot.heel, foot.long) = (near, far - near) }
            return foot
        }
    }

    private static func ramp(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    private func side(of p: V) -> Int { simd_distance(p, feet[0].limb[1]) + simd_distance(p, feet[0].limb[2]) <= simd_distance(p, feet[1].limb[1]) + simd_distance(p, feet[1].limb[2]) ? 0 : 1 }
    private func tall(_ p: V) -> Double { simd_dot(p, up) - floor }
    /// The upper edge of the sole, and how high it is free of the ground.
    private func top(_ share: Double, _ foot: Foot) -> Double { u * (0.018 + (foot.raise > 0 ? 0.004 : 0.011) * (1 - Self.ramp(Self.heelEnd, 0.62, share))) + foot.rise(share) }
    private func free(_ share: Double, _ foot: Foot) -> Double {
        guard share > Self.heelEnd, share < Self.archEnd else { return 0 }
        let rise = min(1, (share - Self.heelEnd) / (Self.archStart - Self.heelEnd)), fall = min(1, (Self.archEnd - share) / (Self.archEnd - Self.archStart))
        return top(share, foot) * 0.62 * rise * fall
    }
    /// How far a place on the outline of the sole lies behind the line that the foot rolls over.
    private func behind(_ p: SIMD2<Double>, _ foot: Foot) -> Double { simd_dot(foot.limb[2] - foot.ahead * p.x - foot.left * p.y, forward) - foot.pivot }

    /// Lets the front of the boot follow the toes alone, from below their joint on. With a share of the foot it would sink into the ground and drag there while the heel lifts.
    /// Higher up the leather keeps its soft bend. A foot without bones for its toes stays as it is.
    private func freeToes(_ fit: inout FittedGarment, _ points: [Int], _ foot: Foot) {
        var held = [UInt16: Float]()
        for i in points where foot.share(fit.points[i]) < 0.3 && tall(fit.points[i]) < u * 0.024 + foot.raise { for one in fit.pulls[i].shares { held[one.bone, default: 0] += one.share } }
        guard let bone = held.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return }
        for i in points where foot.share(fit.points[i]) > 0.5 {
            let share = fit.pulls[i].total(of: bone), amount = Float(1 - Self.ramp(0.024, 0.045, tall(fit.points[i]) / u))
            guard share > 0, share <= 0.501, amount > 0 else { continue }
            fit.pulls[i] = VertexSkinInfluence(shares: fit.pulls[i].shares.map { ($0.bone, $0.bone == bone ? $0.share * (1 - amount) : $0.share) }, limit: VertexSkinInfluence.most) ?? fit.pulls[i]
        }
    }

    /// Lays the leather closer around the ankle and gives the toe a stiff, round cap. `closest` is how near each point may come to the skin.
    func shape(_ points: inout [V], skin: [V], normals: [V], closest: [Double]) {
        for i in points.indices {
            let foot = feet[side(of: skin[i])], t = FittingBody.along(foot.limb, skin[i]), share = foot.share(skin[i]), high = (tall(points[i]) - foot.rise(share)) / u
            let ankle = Self.ramp(1.30, 1.62, t) * Self.ramp(0.026, 0.045, high) * (1 - Self.ramp(0.55, 0.72, share))
            points[i] += (skin[i] + normals[i] * closest[i] - points[i]) * ankle * 0.85
            let toe = Self.ramp(0.66, 0.86, share)
            points[i] += up * u * 0.0065 * toe * max(0, simd_dot(normals[i], up)) + normals[i] * u * 0.0015 * toe
        }
    }

    /// Below zero on the worn cap of the toe.
    func worn(_ points: [V]) -> [Double] {
        points.map { p in
            let foot = feet[side(of: p)], aside = simd_dot(p - foot.limb[2], foot.left) / foot.long
            return tall(p) > u * 0.09 ? u : (0.79 + 1.1 * aside * aside - foot.share(p)) * foot.long
        }
    }

    /// Adds a sole with a welt and a block heel below each foot, and tucks the leather into it.
    func addSoles(to fit: inout FittedGarment, slot: UInt32) {
        let count = fit.points.count, sides = fit.points.map(side(of:))
        for (side, foot) in feet.enumerated() {
            freeToes(&fit, (0..<count).filter { sides[$0] == side }, foot)
            let own = (0..<count).filter { sides[$0] == side && tall(fit.points[$0]) < u * 0.024 + foot.rise(foot.share(fit.points[$0])) }
            let hull = StrapSurface.hull(own.map { SIMD2(simd_dot(fit.points[$0], foot.ahead), simd_dot(fit.points[$0], foot.left)) })
            guard hull.count > 2 else { continue }
            let low = hull.map(\.x).min()!, long = hull.map(\.x).max()! - low
            func share(_ p: SIMD2<Double>) -> Double { (p.x - low) / long }
            // The leather ends inside the sole, high enough that even a long face stays clear of the arch.
            for i in own {
                let s = (simd_dot(fit.points[i], foot.ahead) - low) / long
                fit.points[i] += up * max(0, foot.rise(s) + (top(s, foot) - foot.rise(s)) * 0.78 - tall(fit.points[i]))
            }
            // Even steps, and one at each place where the heel, its slope and the arch begin or end.
            var ways = [0.0]
            for k in hull.indices { ways.append(ways[k] + simd_distance(hull[k], hull[(k + 1) % hull.count])) }
            let around = ways.last!, steps = count < 1200 ? 18 : 34
            func place(_ way: Double) -> SIMD2<Double> {
                let k = min(hull.count - 1, (ways.lastIndex { $0 <= way } ?? 0)), side = ways[k + 1] - ways[k]
                return hull[k] + (hull[(k + 1) % hull.count] - hull[k]) * (side > 0 ? (way - ways[k]) / side : 0)
            }
            var marks = [Double]()
            for k in hull.indices {
                let a = share(hull[k]), b = share(hull[(k + 1) % hull.count])
                for edge in [Self.heelEnd, Self.archStart, Self.archEnd] where (a < edge) != (b < edge) { marks.append(ways[k] + (edge - a) / (b - a) * (ways[k + 1] - ways[k])) }
                let near = behind(hull[k], foot), far = behind(hull[(k + 1) % hull.count], foot)
                if (near < 0) != (far < 0) { marks.append(ways[k] + near / (near - far) * (ways[k + 1] - ways[k])) }
            }
            let step = around / Double(steps)
            let line = ((0..<steps).map { Double($0) * step }.filter { way in !marks.contains { abs($0 - way) < step * 0.35 || around - abs($0 - way) < step * 0.35 } } + marks).sorted().map(place)
            guard line.count > 5 else { continue }
            let rings = line.indices.map { i -> [Int] in
                let p = line[i], way = line[(i + 1) % line.count] - line[(i + line.count - 1) % line.count], out = simd_length(way) > 0 ? SIMD2(way.y, -way.x) / simd_length(way) : .zero
                let s = share(p), high = top(s, foot), base = free(s, foot) + min(u * Self.heelLift, max(0, behind(p + out * u * 0.0010, foot)) * Self.heelSlope), pull = own.min { near(fit.points[$0], p, foot) < near(fit.points[$1], p, foot) }.map { fit.pulls[$0] } ?? fit.pulls[0]
                let rows: [(z: Double, out: Double)] = [(base, 0.0010), (base + u * 0.0012, 0.0024), (high - u * 0.0052, 0.0022), (high - u * 0.0048, 0.0044), (high - u * 0.0010, 0.0044), (high, 0.0030), (high, -0.0040)]
                return rows.map { row in
                    let q = p + out * u * row.out
                    fit.points.append(foot.ahead * q.x + foot.left * q.y + up * (floor + row.z))
                    fit.pulls.append(pull)
                    return fit.points.count - 1
                }
            }
            func add(_ face: [Int]) { fit.faces.append(face); fit.slots.append(slot) }
            for i in rings.indices { let j = (i + 1) % rings.count; for k in 0..<(rings[i].count - 1) { add([rings[i][k], rings[j][k], rings[j][k + 1], rings[i][k + 1]]) } }
            // The side that stands on the ground, from the toe to the heel between both edges.
            let tip = line.indices.max { line[$0].x < line[$1].x }!, end = line.indices.min { line[$0].x < line[$1].x }!
            func chain(_ step: Int) -> [Int] { var all = [tip], at = tip; while at != end { at = (at + step + line.count) % line.count; all.append(at) }; return all }
            let one = chain(1), two = chain(-1)
            var a = 0, b = 0
            while a < one.count - 1 || b < two.count - 1 {
                let isOne = b == two.count - 1 || (a < one.count - 1 && line[one[a + 1]].x >= line[two[b + 1]].x)
                let face = isOne ? [one[a], two[b], one[a + 1]] : [one[a], two[b], two[b + 1]]
                if isOne { a += 1 } else { b += 1 }
                guard Set(face).count == 3 else { continue }
                let p = face.map { line[$0] }, turn = (p[1].x - p[0].x) * (p[2].y - p[0].y) - (p[1].y - p[0].y) * (p[2].x - p[0].x)
                guard abs(turn) > u * u * 1e-9 else { continue }
                add((turn < 0 ? face : face.reversed()).map { rings[$0][0] })
            }
        }
    }

    private func near(_ p: V, _ q: SIMD2<Double>, _ foot: Foot) -> Double { simd_distance_squared(SIMD2(simd_dot(p, foot.ahead), simd_dot(p, foot.left)), q) }
}
