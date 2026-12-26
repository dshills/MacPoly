import Foundation
import simd

/// What a strap lies on: the body and everything that it wears, at rest, in the space of the body.
struct StrapSurface {
    typealias V = SIMD3<Double>
    struct Layer {
        var points: [V], faces: [[Int]]
        /// How much each point follows an arm, a leg and the head.
        var arm: [Double], leg: [Double], head: [Double]
        /// A gathered skirt. A belt goes over it, but follows the body, and lets cloth that flies go its own way.
        var isSkirt = false
        var index: MeshSurfaceIndex
        /// What moves the point at each corner of a face, by the ID of the corner, because that is what a search finds.
        var pulls: [UInt64: VertexSkinInfluence]
    }

    let body: FittingBody
    var layers: [Layer]
    /// From meters to the space of the body.
    let meter: Double
    /// The corset that the figure wears, for straps that count their height along it.
    var corset: Strap?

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
        case .corset:
            guard let corset, let part = corset.route.part, part != .corset else { return trunk(0.28, 0.58) }
            var made = limb(part, corset.route.height)
            made.middle += up * (height - 0.5) * corset.width * meter
            return made
        // These two have ways of their own.
        case .leftShoulder, .rightShoulder, .leftFoot, .rightFoot: return trunk(0, 1)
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

    /// Cuts everything at a height of a part and pulls a line tight around it.
    struct Slicer {
        let middle: V, up: V, front: V, left: V
        let hull: (Double) -> [SIMD2<Double>]
        let center: SIMD2<Double>

        func reach(_ hull: [SIMD2<Double>], _ angle: Double) -> Double { Self.reach(hull, from: center, angle) }

        static func reach(_ hull: [SIMD2<Double>], from center: SIMD2<Double>, _ angle: Double) -> Double {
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

        func place(_ lift: Double, _ angle: Double, _ reach: Double) -> V {
            middle + up * lift + front * (center.x + cos(angle) * reach) + left * (center.y + sin(angle) * reach)
        }
    }

    func slicer(_ route: Strap.Route, part: Strap.Part) throws -> Slicer {
        if part == .corset, corset == nil { throw PolyCoreError.invalidOperation("The figure wears no corset. Put one on first, or choose the waist.") }
        let limb = limb(part, route.height)
        func turned(_ v: V, _ degrees: Double, _ axis: V) -> V { simd_quatd(angle: degrees * .pi / 180, axis: axis).act(v) }
        let ahead = (body.forward - limb.up * simd_dot(body.forward, limb.up)).normalized() ?? body.across, side = simd_normalize(simd_cross(limb.up, ahead))
        let up = turned(turned(limb.up, route.tilt, ahead), route.lean, side)
        let front = simd_normalize(ahead - up * simd_dot(ahead, up)), left = simd_cross(up, front)
        let isLeg = [.leftThigh, .rightThigh, .leftShin, .rightShin].contains(part)
        func outline(_ lift: Double) -> [SIMD2<Double>] {
            var cut = [SIMD2<Double>](), loose = [SIMD2<Double>]()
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
                            if follows, simd_distance(p, level) < limb.limit, limb.keeps(p, arm) {
                                let q = SIMD2(simd_dot(p - level, front), simd_dot(p - level, left))
                                if layer.isSkirt { loose.append(q) } else { cut.append(q) }
                            }
                        }
                        before = now
                    }
                }
            }
            let tight = Self.hull(cut)
            guard !loose.isEmpty, tight.count >= 3 else { return tight.isEmpty ? Self.hull(loose) : tight }
            // Gathers lie under a belt. What stands out further, as cloth that flies, does not carry it away.
            let center = tight.reduce(.zero, +) / Double(tight.count), most = body.height * 0.032
            return Self.hull(tight + loose.map { p in
                let away = p - center, far = simd_length(away)
                guard far > 1e-9 else { return p }
                let least = Slicer.reach(tight, from: center, atan2(away.y, away.x)) + most
                return far > least ? center + away / far * least : p
            })
        }
        let middle = outline(0)
        guard middle.count >= 3 else { throw PolyCoreError.invalidOperation("There is nothing to go around at this height of the \(part.title.lowercased()). Choose another height.") }
        return Slicer(middle: limb.middle, up: up, front: front, left: left, hull: { lift in
            let hull = lift == 0 ? middle : outline(lift)
            return hull.count >= 3 ? hull : middle
        }, center: middle.reduce(.zero, +) / Double(middle.count))
    }

    func around(_ route: Strap.Route, part: Strap.Part, width: Double, count: Int) throws -> [Spot] {
        let sweep = route.sweep / 180 * .pi
        var made = laid(try slicer(route, part: part), from: route.turn / 180 * .pi - (route.sweep >= 360 ? 0 : sweep / 2), sweep: sweep, width: width, count: count)
        if [.leftThigh, .rightThigh, .leftShin, .rightShin].contains(part) {
            // Legs may touch. A little further in lies only the leg that the strap is on.
            for i in made.indices { made[i].pull = pull(near: made[i].place - made[i].out * body.height * 0.014) }
        }
        return made
    }

    /// A strap through angles of a cut, pulled tight over everything between its edges.
    func laid(_ cut: Slicer, from start: Double, sweep: Double, width: Double, count: Int) -> [Spot] {
        let isWhole = sweep >= 2 * .pi - 1e-9, center = cut.center, reach = cut.reach
        // What bulges between the edges counts for the middle.
        let hulls = width > 0 ? [-0.5, 0, -0.25, 0.25, 0.5].map { cut.hull($0 * width) } : [cut.hull(0)]
        // Even steps, and one more at every corner that would come through the strap between them.
        let steps = isWhole ? count : max(3, Int((Double(count) * sweep / (2 * .pi)).rounded(.up)) + 1)
        var angles = (0..<steps).map { start + Double($0) / Double(isWhole ? steps : steps - 1) * sweep }
        if width > 0 {
            let least = body.height * 0.0002
            func corners(_ hull: [SIMD2<Double>]) -> [(angle: Double, far: Double)] {
                hull.map { p in
                    let q = p - center, angle = atan2(q.y, q.x) - start
                    return (start + angle - (angle / (2 * .pi)).rounded(.down) * 2 * .pi, simd_length(q))
                }.sorted { $0.angle < $1.angle }
            }
            let all = hulls.map { ($0, corners($0)) }
            for _ in 0..<4 where angles.count < steps * 3 {
                var more = [Double]()
                for i in angles.indices where isWhole || i + 1 < angles.count {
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
        func ring(_ lift: Double, _ some: [[SIMD2<Double>]]) -> [V] { angles.map { angle in cut.place(lift, angle, some.map { reach($0, angle) }.max() ?? 0) } }
        // The strap looks outward, also where the cut runs the other way around.
        let line = ring(0, width > 0 ? Array(hulls[1...3]) : hulls), one = ring(-width / 2, [hulls[0]]), other = ring(width / 2, [hulls[hulls.count - 1]]), isTurned = simd_dot(simd_cross(cut.up, cut.front), cut.left) < 0
        return spots(line, low: isTurned ? other : one, high: isTurned ? one : other, isClosed: isWhole)
    }

    /// The smallest shape without hollows around these points.
    static func hull(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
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

    /// Places up along a part, on one side of it. Below 0, a way up a shin begins on top of the foot.
    func up(_ route: Strap.Route, part: Strap.Part) throws -> [V] {
        // Only the first ray is used. Building the other eleven spots also
        // fitted their skin weights, which a longitudinal route never reads.
        let angle = route.turn / 180 * .pi
        var ankle: V?
        func beside(_ height: Double) throws -> V {
            if height == 0, let ankle { return ankle }
            var ring = route
            (ring.span, ring.sweep, ring.height) = (0, 360, min(1, height))
            let cut = try slicer(ring, part: part)
            let point = cut.place(0, angle, cut.reach(cut.hull(0), angle))
            if height == 0 { ankle = point }
            return point
        }
        let steps = route.height < 0 ? 12 : 7
        return try (0...steps).compactMap { i in
            let height = route.height + route.span * Double(i) / Double(steps)
            guard height < 0 else { return try beside(height) }
            let leg = body.legs[part == .leftShin ? 0 : 1], long = simd_distance(leg[1], leg[2]), start = try beside(0), p = start + body.forward * -height * long
            let above = p + body.up * long * 0.3
            // The highest thing below, which is the boot and not the foot in it.
            return layers.compactMap { $0.index.raycast(origin: above, direction: -body.up, maxDistance: long * 0.8) }.min { $0.distance < $1.distance }?.point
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
    /// Without `skirts`, gathered cloth does not count, so that a belt follows the body below it.
    func layerPull(near p: V, skirts: Bool = true) -> VertexSkinInfluence? {
        var best: (away: Double, hit: SurfaceHit, layer: Int)?
        for (i, layer) in layers.enumerated() where skirts || !layer.isSkirt {
            guard let hit = layer.index.nearest(to: p, maxDistance: body.height * 0.12) else { continue }
            let away = simd_distance(hit.point, p)
            if best.map({ away < $0.away }) ?? true { best = (away, hit, i) }
        }
        guard let best else { return nil }
        var pull = DetailedBody.Pull(), room = 4
        for n in 0..<3 where best.hit.barycentric[n] > 1e-9 {
            guard let own = layers[best.layer].pulls[best.hit.cornerIDs[n]] else { return nil }
            if own.usesMore { room = VertexSkinInfluence.most }
            pull.add(own, best.hit.barycentric[n])
        }
        return pull.influence(limit: room)
    }

    /// Which leg a part belongs to, left before right.
    func legSide(_ part: Strap.Part) -> Int? {
        switch part {
        case .leftThigh, .leftShin, .leftFoot: 0
        case .rightThigh, .rightShin, .rightFoot: 1
        default: nil
        }
    }

    /// The same pull without the bones of the other leg, which may touch this one at rest and walk away from it later.
    func own(_ pull: VertexSkinInfluence, side: Int, near p: V, among faces: @autoclosure () -> [Int]) -> VertexSkinInfluence {
        let other = body.legSides[1 - side]
        func without(_ pull: VertexSkinInfluence) -> VertexSkinInfluence? {
            var kept = DetailedBody.Pull(), share = 0.0
            for one in pull.shares where !other.contains(Int(one.bone)) {
                kept.add(.init(bones: [Int(one.bone)], shares: [Double(one.share)]), 1)
                share += Double(one.share)
            }
            return share > 0.5 ? kept.influence(limit: VertexSkinInfluence.room([pull])) : nil
        }
        guard pull.shares.contains(where: { other.contains(Int($0.bone)) }) else { return pull }
        if let kept = without(pull) { return kept }
        return body.pull(near: p, among: faces()) ?? pull
    }

    /// The faces of the body that only this leg moves.
    func legFaces(_ side: Int) -> [Int] {
        let other = body.legSides[1 - side], isOwn = body.pulls.indices.map { i in
            body.leg[i] > 0.5 && body.pulls[i].shares.allSatisfy { !other.contains(Int($0.bone)) }
        }
        return body.faces.indices.filter { body.faces[$0].allSatisfy { isOwn[$0] } }
    }

    func pull(near p: V) -> VertexSkinInfluence { layerPull(near: p) ?? body.pull(near: p, among: Array(body.faces.indices)) ?? body.pulls[0] }

    func spots(_ line: [V], low: [V], high: [V], isClosed: Bool) -> [Spot] {
        var way = 0.0, made = [Spot]()
        let near = body.faces(around: line)
        for i in line.indices {
            if i > 0 { way += simd_distance(line[i], line[i - 1]) }
            let along = tangent(line, i, isClosed), across = (high[i] - low[i]).normalized() ?? body.up
            let facing = (simd_cross(along, across)).normalized() ?? body.forward
            let pull = layerPull(near: line[i], skirts: false) ?? body.pull(near: line[i], among: near) ?? body.pull(near: line[i], among: Array(body.faces.indices)) ?? body.pulls[0]
            made.append(Spot(place: line[i], along: along, across: across, out: facing, low: low[i], high: high[i], pull: pull, way: way))
        }
        return made
    }
}
