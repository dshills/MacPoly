import Foundation
import simd

/// What a strap lies on: the body and everything that it wears, at rest, in the space of the body.
struct StrapSurface {
    typealias V = SIMD3<Double>
    struct Layer {
        var points: [V], faces: [[Int]]
        /// How much each point follows an arm, and a leg.
        var arm: [Double], leg: [Double]
        var index: MeshSurfaceIndex
        /// What moves each point, by its ID.
        var pulls: [UInt64: VertexSkinInfluence]
    }

    let body: FittingBody
    var layers: [Layer]
    /// From meters to the space of the body.
    let meter: Double

    /// One place of a strap: on the surface, with the way along the strap, across it and out of the surface.
    struct Spot {
        var place: V, along: V, across: V, out: V
        /// Where the lower and the upper edge touch.
        var low: V, high: V
        var pull: VertexSkinInfluence
        /// Way from the start.
        var way: Double
    }

    // MARK: Around a part

    /// The middle of the part at this height, the way up along it, and what belongs to it.
    private func limb(_ part: Strap.Part, _ height: Double) -> (middle: V, up: V, limit: Double, keeps: (V, Double) -> Bool) {
        func between(_ a: V, _ b: V, reach: Double) -> (V, V, Double, (V, Double) -> Bool) {
            let way = simd_normalize(b - a), long = simd_distance(a, b)
            return (a + (b - a) * height, way, long * reach, { _, _ in true })
        }
        let up = body.up, low = body.up * body.crotch, axis = body.neck - body.up * simd_dot(body.neck, body.up)
        func trunk(_ from: Double, _ to: Double) -> (V, V, Double, (V, Double) -> Bool) {
            (axis + low + up * body.trunk * (from + (to - from) * height), up, body.height * 0.5, { _, arm in arm < 0.5 })
        }
        switch part {
        case .hips: return trunk(0.02, 0.32)
        case .waist: return trunk(0.28, 0.58)
        case .chest: return trunk(0.55, 0.86)
        case .neck: return (body.neck + up * body.height * (0.01 + 0.035 * height), up, body.height * 0.08, { _, arm in arm < 0.3 })
        case .leftThigh, .rightThigh, .leftShin, .rightShin:
            let leg = body.legs[part == .leftThigh || part == .leftShin ? 0 : 1], other = body.legs[part == .leftThigh || part == .leftShin ? 1 : 0]
            let isThigh = part == .leftThigh || part == .rightThigh
            var made = isThigh ? between(leg[1], leg[0], reach: 0.45) : between(leg[2], leg[1], reach: 0.45)
            // Not the other leg, and no skirt that hangs around both.
            let middle = (leg[0] + other[0]) / 2, side = simd_normalize(leg[0] - other[0]) 
            made.3 = { p, arm in arm < 0.3 && simd_dot(p - middle, side) > 0 }
            return made
        case .leftUpperArm, .rightUpperArm, .leftForearm, .rightForearm:
            let arm = body.arms[part == .leftUpperArm || part == .leftForearm ? 0 : 1], isUpper = part == .leftUpperArm || part == .rightUpperArm
            var made = isUpper ? between(arm[1], arm[0], reach: 0.5) : between(arm[2], arm[1], reach: 0.5)
            made.3 = { _, arm in arm > 0.5 }
            return made
        }
    }

    func around(_ route: Strap.Route, part: Strap.Part, width: Double, count: Int) throws -> [Spot] {
        let limb = limb(part, route.height)
        func turned(_ v: V, _ degrees: Double, _ axis: V) -> V { simd_quatd(angle: degrees * .pi / 180, axis: axis).act(v) }
        let ahead = (body.forward - limb.up * simd_dot(body.forward, limb.up)).normalized() ?? body.across, side = simd_normalize(simd_cross(limb.up, ahead))
        let up = turned(turned(limb.up, route.tilt, ahead), route.lean, side)
        let front = simd_normalize(ahead - up * simd_dot(ahead, up)), left = simd_cross(up, front)
        let isLeg = [.leftThigh, .rightThigh, .leftShin, .rightShin].contains(part)
        /// The outline of everything at this height, pulled tight.
        func outline(_ lift: Double) throws -> [SIMD2<Double>] {
            var cut = [SIMD2<Double>]()
            let level = limb.middle + up * lift
            for layer in layers {
                let heights = layer.points.map { simd_dot($0 - level, up) }
                for face in layer.faces {
                    var before = face[face.count - 1]
                    for now in face {
                        let a = heights[before], b = heights[now]
                        if (a < 0) != (b < 0) {
                            let share = a / (a - b), p = layer.points[before] + (layer.points[now] - layer.points[before]) * share
                            let arm = layer.arm[before] + (layer.arm[now] - layer.arm[before]) * share
                            // A shirt that hangs over the thigh does not belong under a strap around the thigh.
                            let follows = !isLeg || layer.leg[before] + (layer.leg[now] - layer.leg[before]) * share > 0.6
                            if follows, simd_distance(p, level) < limb.limit, limb.keeps(p, arm) { cut.append([simd_dot(p - level, front), simd_dot(p - level, left)]) }
                        }
                        before = now
                    }
                }
            }
            return Self.hull(cut)
        }
        let middle = try outline(0)
        guard middle.count >= 3 else { throw PolyCoreError.invalidOperation("There is nothing to go around at this height of the \(part.title.lowercased()). Choose another height.") }
        let center = middle.reduce(.zero, +) / Double(middle.count), start = route.turn / 180 * .pi
        func usable(_ lift: Double) throws -> [SIMD2<Double>] { let hull = try outline(lift); return hull.count >= 3 ? hull : middle }
        // What bulges between the edges counts for the middle.
        let hulls = width > 0 ? [try usable(-width / 2), middle, try usable(-width / 4), try usable(width / 4), try usable(width / 2)] : [middle]
        func reach(_ hull: [SIMD2<Double>], _ angle: Double) -> Double {
            let way = SIMD2(cos(angle), sin(angle))
            var far = 0.0
            for k in hull.indices {
                let a = hull[k] - center, b = hull[(k + 1) % hull.count] - center, side = b - a, under = way.x * side.y - way.y * side.x
                guard abs(under) > 1e-15 else { continue }
                let t = (a.x * side.y - a.y * side.x) / under, s = (a.x * way.y - a.y * way.x) / under
                if t > 0, s >= -1e-9, s <= 1 + 1e-9 { far = max(far, t) }
            }
            return far
        }
        // Even steps, and one more at every corner that would come through the strap between them.
        var angles = (0..<count).map { start + Double($0) / Double(count) * 2 * .pi }
        if width > 0 {
            let least = body.height * 0.0002
            func corners(_ hull: [SIMD2<Double>]) -> [(angle: Double, far: Double)] {
                hull.map { p in
                    let q = p - center, angle = atan2(q.y, q.x) - start
                    return (start + angle - (angle / (2 * .pi)).rounded(.down) * 2 * .pi, simd_length(q))
                }.sorted { $0.angle < $1.angle }
            }
            let all = hulls.map { ($0, corners($0)) }
            for _ in 0..<4 where angles.count < count * 3 {
                var more = [Double]()
                for i in angles.indices {
                    let a = angles[i], b = i + 1 < angles.count ? angles[i + 1] : start + 2 * .pi
                    var worst = (least, 0.0)
                    for (hull, points) in all {
                        let p = SIMD2(cos(a), sin(a)) * reach(hull, a), q = SIMD2(cos(b), sin(b)) * reach(hull, b), side = q - p, long = simd_length(side)
                        guard long > 1e-12 else { continue }
                        for corner in points where corner.angle > a + 0.02 && corner.angle < b - 0.02 {
                            let c = SIMD2(cos(corner.angle), sin(corner.angle)) * corner.far - p, out = (c.x * side.y - c.y * side.x) / long
                            if out > worst.0 { worst = (out, corner.angle) }
                        }
                    }
                    if worst.0 > least { more.append(worst.1) }
                }
                guard !more.isEmpty else { break }
                angles = (angles + more).sorted()
            }
        }
        func ring(_ lift: Double, _ some: [[SIMD2<Double>]]) -> [V] {
            let level = limb.middle + up * lift + front * center.x + left * center.y
            return angles.map { angle in level + (front * cos(angle) + left * sin(angle)) * (some.map { reach($0, angle) }.max() ?? 0) }
        }
        return spots(ring(0, Array(hulls.dropFirst().prefix(3)) + (width > 0 ? [] : [middle])), low: ring(-width / 2, [hulls[0]]), high: ring(width / 2, [hulls[hulls.count - 1]]), isClosed: true)
    }

    /// The smallest shape without hollows around these points.
    private static func hull(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count > 2 else { return [] }
        func half(_ list: [SIMD2<Double>]) -> [SIMD2<Double>] {
            var made = [SIMD2<Double>]()
            for p in list {
                while made.count > 1 {
                    let a = made[made.count - 2], b = made[made.count - 1]
                    guard (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) <= 0 else { break }
                    made.removeLast()
                }
                made.append(p)
            }
            return made.dropLast()
        }
        return half(sorted) + half(sorted.reversed())
    }

    /// Places up along a part, on one side of it.
    func up(_ route: Strap.Route, part: Strap.Part) throws -> [V] {
        try (0...7).map { i in
            var ring = route
            ring.height = min(1, route.height + route.span * Double(i) / 7)
            return try around(ring, part: part, width: 0, count: 12)[0].place
        }
    }

    // MARK: Along points

    /// The outermost surface near a place, and the way out of it.
    private func surface(near p: V) -> (place: V, out: V)? {
        layers.compactMap { layer in layer.index.nearest(to: p, maxDistance: body.height * 0.25) }.map { hit -> (V, V) in
            (hit.point, hit.normal)
        }.max { simd_dot($0.0 - p, $0.1) < simd_dot($1.0 - p, $1.1) }
    }

    func along(_ points: [V], isClosed: Bool, width: Double, count: Int) throws -> [Spot] {
        // A smooth curve through the points, in even steps.
        func smooth(_ list: [V], _ count: Int) -> [V] {
            var fine = [V]()
            let pieces = isClosed ? list.count : list.count - 1
            func at(_ i: Int) -> V { isClosed ? list[(i + list.count) % list.count] : list[max(0, min(list.count - 1, i))] }
            for i in 0..<pieces {
                let (a, b, c, d) = (at(i - 1), at(i), at(i + 1), at(i + 2))
                for k in 0..<12 {
                    let t = Double(k) / 12, t2 = t * t, t3 = t2 * t
                    let first = b * 2 + (c - a) * t, second = (a * 2 - b * 5 + c * 4 - d) * t2, third = (b * 3 - a - c * 3 + d) * t3
                    fine.append((first + second + third) * 0.5)
                }
            }
            fine.append(isClosed ? list[0] : list[list.count - 1])
            return Self.even(fine, count: count, isClosed: isClosed)
        }
        var line = smooth(points, count), outs = [V](repeating: body.forward, count: count)
        let ends = isClosed ? [] : [0, count - 1]
        for round in 0..<14 {
            if round > 0 {
                let old = line
                for i in line.indices where !ends.contains(i) { line[i] = old[i] * 0.5 + (old[(i + count - 1) % count] + old[(i + 1) % count]) * 0.25 }
            }
            for i in line.indices {
                guard let hit = surface(near: line[i]) else { continue }
                // Pulled tight: it may leave the surface where that is hollow, but never goes below it.
                if round == 0 || round == 13 && ends.contains(i) || simd_dot(line[i] - hit.place, hit.out) < 0 { line[i] = hit.place }
                outs[i] = hit.out
            }
        }
        for _ in 0..<2 { let old = outs; for i in outs.indices { outs[i] = (old[i] * 2 + old[isClosed ? (i + count - 1) % count : max(0, i - 1)] + old[isClosed ? (i + 1) % count : min(count - 1, i + 1)]).normalized() ?? old[i] } }
        func edge(_ sign: Double) -> [V] {
            line.indices.map { i in
                let way = tangent(line, i, isClosed), across = simd_normalize(simd_cross(outs[i], way)), p = line[i] + across * sign * width / 2
                guard let hit = surface(near: p) else { return p }
                // An edge comes down to the surface, but no further than leather bends.
                let away = simd_dot(p - hit.place, outs[i])
                return p - outs[i] * max(-width, min(width * 0.35, away))
            }
        }
        return spots(line, low: edge(-1), high: edge(1), isClosed: isClosed)
    }

    private func tangent(_ line: [V], _ i: Int, _ isClosed: Bool) -> V {
        let n = line.count, a = isClosed ? line[(i + n - 1) % n] : line[max(0, i - 1)], b = isClosed ? line[(i + 1) % n] : line[min(n - 1, i + 1)]
        return (b - a).normalized() ?? body.across
    }

    /// The same line with steps of one length.
    static func even(_ line: [V], count: Int, isClosed: Bool) -> [V] {
        var ways = [0.0]
        for i in 1..<line.count { ways.append(ways[i - 1] + simd_distance(line[i], line[i - 1])) }
        var k = 1
        return (0..<count).map { i in
            let goal = ways.last! * Double(i) / Double(isClosed ? count : count - 1)
            while k < line.count - 1, ways[k] < goal { k += 1 }
            let long = ways[k] - ways[k - 1]
            return line[k - 1] + (line[k] - line[k - 1]) * (long > 0 ? min(1, (goal - ways[k - 1]) / long) : 0)
        }
    }

    /// What moves the outermost thing at a place, which may be a jacket and not the skin below it.
    private func layerPull(near p: V) -> VertexSkinInfluence? {
        var best: (away: Double, hit: SurfaceHit, layer: Int)?
        for (i, layer) in layers.enumerated() {
            guard let hit = layer.index.nearest(to: p, maxDistance: body.height * 0.12) else { continue }
            let away = simd_distance(hit.point, p)
            if best.map({ away < $0.away }) ?? true { best = (away, hit, i) }
        }
        guard let best else { return nil }
        var pull = DetailedBody.Pull()
        for n in 0..<3 where best.hit.barycentric[n] > 1e-9 {
            guard let own = layers[best.layer].pulls[best.hit.cornerIDs[n]] else { return nil }
            for k in 0..<4 where own.weights[k] > 0 { pull.add(.init(bones: [Int(own.jointIndices[k])], shares: [Double(own.weights[k])]), best.hit.barycentric[n]) }
        }
        return pull.influence
    }

    private func spots(_ line: [V], low: [V], high: [V], isClosed: Bool) -> [Spot] {
        var way = 0.0, made = [Spot]()
        let near = body.faces(around: line)
        for i in line.indices {
            if i > 0 { way += simd_distance(line[i], line[i - 1]) }
            let along = tangent(line, i, isClosed), across = (high[i] - low[i]).normalized() ?? body.up
            let facing = (simd_cross(along, across)).normalized() ?? body.forward
            let pull = layerPull(near: line[i]) ?? body.pull(near: line[i], among: near) ?? body.pull(near: line[i], among: Array(body.faces.indices)) ?? body.pulls[0]
            made.append(Spot(place: line[i], along: along, across: across, out: facing, low: low[i], high: high[i], pull: pull, way: way))
        }
        return made
    }
}
