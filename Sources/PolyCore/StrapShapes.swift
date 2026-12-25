import Foundation
import simd

extension StrapSurface {
    private func side(_ part: Strap.Part) -> Int { [.leftShoulder, .leftFoot].contains(part) ? 0 : 1 }

    /// From the front of the trunk over the shoulder to its back. `height` goes from the neck to the end of the shoulder, `span` is how far down both ends reach.
    func overShoulder(_ route: Strap.Route, part: Strap.Part, width: Double, count: Int) throws -> [Spot] {
        let up = body.up, joint = body.arms[side(part)][0], out = (joint - body.neck - up * simd_dot(joint - body.neck, up)), far = simd_length(out), way = simd_normalize(out)
        let level = far * (0.30 + 0.60 * route.height), low = simd_dot(body.neck, up) - body.trunk * (0.15 + 0.6 * route.span)
        // Nothing of the head counts, however wide it is, and nothing above the foot of the neck.
        let floor = low - body.height * 0.005, roof = simd_dot(body.neck, up) + body.height * 0.02
        func outline(_ lift: Double) -> [SIMD2<Double>] {
            var cut = [SIMD2<Double>]()
            for layer in layers {
                let aside = layer.points.map { simd_dot($0 - body.neck, way) - level - lift }
                for face in layer.faces {
                    // Where the plane of the strap crosses this face, down to the ends of the strap.
                    var line = [SIMD2<Double>](), before = face[face.count - 1]
                    for now in face {
                        let a = aside[before], b = aside[now]
                        if (a < 0) != (b < 0) {
                            let share = a / (a - b), p = layer.points[before] + (layer.points[now] - layer.points[before]) * share
                            if layer.arm[before] + (layer.arm[now] - layer.arm[before]) * share < 0.75, layer.head[before] + (layer.head[now] - layer.head[before]) * share < 0.3, simd_dot(p, up) < roof { line.append([simd_dot(p - body.neck, body.forward), simd_dot(p, up)]) }
                        }
                        before = now
                    }
                    cut += line.filter { $0.y >= floor }
                    if line.count == 2, (line[0].y < floor) != (line[1].y < floor) { cut.append(line[0] + (line[1] - line[0]) * ((floor - line[0].y) / (line[1].y - line[0].y))) }
                }
            }
            return Self.hull(cut)
        }
        let hull = outline(0)
        guard hull.count >= 3 else { throw PolyCoreError.invalidOperation("There is no shoulder to go over.") }
        let depth = hull.map(\.x), base = body.neck - up * simd_dot(body.neck, up) + way * level
        let cut = Slicer(middle: base, up: way, front: body.forward, left: up, hull: { lift in
            let own = lift == 0 ? hull : outline(lift)
            return own.count >= 3 ? own : hull
        }, center: [(depth.min()! + depth.max()!) / 2, low])
        return pressed(laid(cut, from: 0, sweep: .pi, width: width, count: count * 2))
    }

    /// A strap that is pulled tight stands off below the chest, where a waist gets narrower. Both ends lie down there, each edge on its own.
    func pressed(_ spots: [Spot]) -> [Spot] {
        guard spots.count > 6 else { return spots }
        let limit = body.height * 0.15, most = body.height * 0.03, touch = body.height * 0.0008
        var made = spots
        for order in [Array(spots.indices), Array(spots.indices.reversed())] {
            func gap(_ p: V, _ out: V) -> Double { min(most, max(0, -(outward(from: p, along: out, within: limit) ?? 0))) }
            let end = spots[order[0]], away = (low: gap(end.low, end.out), middle: gap(end.place, end.out), high: gap(end.high, end.out)), third = order.prefix(max(3, spots.count / 3))
            // From where it lies on something it stays as it is.
            let still = third.indices.dropFirst().first { gap(spots[order[$0]].place, spots[order[$0]].out) < touch } ?? third.count
            for k in 0..<still {
                let i = order[k], s = spots[i], share = 1 - Double(k) / Double(still)
                func down(_ p: V, _ far: Double) -> V { p - s.out * min(far * share, gap(p, s.out)) }
                (made[i].low, made[i].place, made[i].high) = (down(s.low, away.low), down(s.place, away.middle), down(s.high, away.high))
            }
        }
        return self.spots(made.map(\.place), low: made.map(\.low), high: made.map(\.high), isClosed: false)
    }

    /// The outline of a foot on the floor from its tip toward its left, seen from above, and the floor.
    func footprint(_ part: Strap.Part, height: Double, count: Int) throws -> (line: [V], floor: Double) {
        let up = body.up, legs = body.legs, own = legs[side(part)], middle = (own[0] + legs[1 - side(part)][0]) / 2, way = simd_normalize(own[0] - middle)
        let floor = layers.flatMap { layer in layer.points.map { simd_dot($0, up) } }.min() ?? 0, left = simd_cross(up, body.forward)
        var flat = [SIMD2<Double>]()
        for layer in layers { for (i, p) in layer.points.enumerated() where layer.leg[i] > 0.5 && simd_dot(p, up) < floor + max(height * 1.2, body.height * 0.022) && simd_dot(p - middle, way) > 0 {
            flat.append([simd_dot(p, body.forward), simd_dot(p, left)])
        } }
        let hull = Self.hull(flat)
        guard hull.count >= 3, let tip = hull.indices.max(by: { hull[$0].x < hull[$1].x }) else { throw PolyCoreError.invalidOperation("There is no foot on the floor for a sole.") }
        let ring = (0...hull.count).map { hull[(tip + $0) % hull.count] }.map { body.forward * $0.x + left * $0.y + up * floor }
        return (Self.even(ring, count: count, isClosed: true), floor)
    }
}

extension StrapMesh {
    /// A bodice in panels, with boning between them and a finished edge.
    mutating func corset(_ strap: Strap, _ part: Strap.Part, on surface: StrapSurface, m: Double) throws {
        let cut = try surface.slicer(strap.route, part: part), tall = strap.width * m, t = strap.thickness * m, dip = strap.dip * m, ahead = strap.route.turn / 180 * .pi
        let panel = 2 * Double.pi / Double(strap.panels), rib = min(0.16 * panel, 0.05)
        let inner: [Double] = strap.detail < 0.75 ? [] : strap.detail < 1.5 ? [0.5] : [0.33, 0.67]
        var columns = [(angle: Double, bump: Double, isSeam: Bool)]()
        for k in 0..<strap.panels {
            let a = ahead + (Double(k) + 0.5) * panel
            // A bone in its channel, with a dark seam on both sides of it.
            columns += [(a - rib * 1.3, 0, true), (a - rib, 0.15, false), (a - rib * 0.5, 1, false), (a + rib * 0.5, 1, false), (a + rib, 0.15, true), (a + rib * 1.3, 0, false)]
            columns += inner.map { (a + rib * 1.3 + (panel - 2.6 * rib) * $0, 0, false) }
        }
        let rows = max(4, Int((tall / m / 0.018 * strap.detail.squareRoot()).rounded()))
        func low(_ a: Double) -> Double { let c = cos(a - ahead); return -tall / 2 - dip * (c > 0 ? pow(c, 6) : 0.35 * pow(-c, 6)) }
        func high(_ a: Double) -> Double { let c = cos(a - ahead); return tall / 2 + dip * 0.35 * (c > 0 ? pow(sin(a - ahead), 2) * pow(c, 0.5) : 0) }
        // The outlines between the lowest and the highest point. Between two of them it is a straight line.
        let bottom = -tall / 2 - dip, top = tall / 2 + dip * 0.35, levels = 20, hulls = (0...levels).map { cut.hull(bottom + (top - bottom) * Double($0) / Double(levels)) }
        // What swells between two cuts would come through a flat panel there.
        func bulge(_ angle: Double, _ i: Int, _ share: Double) -> Double {
            let near = share < 0.5 ? max(0, i - 1)...(i + 1) : i...min(levels, i + 2)
            return near.map { cut.reach(hulls[$0], angle) }.max() ?? 0
        }
        func skin(_ angle: Double, _ lift: Double) -> V {
            let at = min(Double(levels) - 1e-9, max(0, (lift - bottom) / (top - bottom) * Double(levels))), i = Int(at), share = at - Double(i)
            return cut.place(lift, angle, max(cut.reach(hulls[i], angle) * (1 - share) + cut.reach(hulls[i + 1], angle) * share, bulge(angle, i, share)))
        }
        // Rows from the inside of the lower edge over its piping to the inside of the upper edge: the share of the height, a step in meters and the way out.
        let hem = 0.007 * m
        var lines: [(share: Double, step: Double, out: Double, isEdge: Bool)] = [(0, 0, -0.5, true), (0, 0, 1.9, true), (0, hem, 1.9, true), (0, hem * 1.15, 1, false)]
        lines += (1..<rows).map { (Double($0) / Double(rows), 0, 1, false) }
        lines += [(1, -hem * 1.15, 1, true), (1, -hem, 1.9, true), (1, 0, 1.9, true), (1, 0, -0.5, true)]
        let grid = columns.map { column in
            lines.map { line -> Int in
                let lift = low(column.angle) + (high(column.angle) - low(column.angle)) * line.share + line.step, e = tall / 200
                let p = skin(column.angle, lift), along = skin(column.angle + 0.02, lift) - skin(column.angle - 0.02, lift), across = skin(column.angle, lift + e) - skin(column.angle, lift - e)
                let out = simd_cross(along, across).normalized() ?? cut.front
                return add(p + out * t * (line.out + 0.4 + (line.isEdge ? 0 : column.bump * 0.9)), surface.pull(near: p))
            }
        }
        for i in columns.indices {
            let j = (i + 1) % columns.count
            for k in 0..<(lines.count - 1) { face([grid[i][k], grid[j][k], grid[j][k + 1], grid[i][k + 1]], lines[k].isEdge || columns[i].isSeam ? .edge : .leather) }
        }
        guard strap.isStitched, strap.detail >= 0.75 else { return }
        // A row of stitches on both sides of each bone.
        let half = 0.0008 * m, stitch = 0.0055 * m, inset = hem * 2.2
        for k in 0..<strap.panels {
            for side in [-1.0, 1] {
                let a = ahead + (Double(k) + 0.5) * panel + side * (rib * 1.3 + 0.035), from = low(a) + inset, to = high(a) - inset, count = max(0, Int((to - from) / (stitch * 1.7)))
                for i in 0..<count {
                    let y = from + (Double(i) + 0.5) * (to - from) / Double(count), below = skin(a, y - stitch / 2), upper = skin(a, y + stitch / 2), beside = skin(a + 0.02, y) - skin(a - 0.02, y)
                    guard let way = beside.normalized(), let out = simd_cross(way, upper - below).normalized() else { continue }
                    let lift = out * (t * 1.4 + 0.0005 * m), pull = surface.pull(near: skin(a, y))
                    face([below - way * half, below + way * half, upper + way * half, upper - way * half].map { add($0 + lift, pull) }, .thread, soft: false)
                }
            }
        }
    }

    /// A thick sole around a foot, with a heel and a free arch.
    mutating func sole(_ strap: Strap, _ part: Strap.Part, on surface: StrapSurface, m: Double) throws {
        let h = strap.width * m, t = strap.thickness * m, count = strap.detail < 0.75 ? 16 : strap.detail < 1.5 ? 28 : 48, up = surface.body.up, forward = surface.body.forward
        let (line, _) = try surface.footprint(part, height: h, count: count), ahead = line.map { simd_dot($0, forward) }, heel = ahead.min()!, long = max(ahead.max()! - heel, 1e-9)
        func arch(_ p: V) -> Double {
            let s = (simd_dot(p, forward) - heel) / long
            return s < 0.27 || s > 0.50 ? 0 : s < 0.31 ? (s - 0.27) / 0.04 : s > 0.42 ? (0.50 - s) / 0.08 : 1
        }
        let rows: [(z: Double, out: Double, stuff: Stuff)] = [(0, 0.9, .edge), (0.10, 1, .edge), (0.66, 1, .edge), (0.68, 0.5, .edge), (0.76, 0.5, .leather), (0.78, 1.1, .leather), (0.95, 1.1, .leather), (1, 0.6, .edge), (1.08, -1.2, .edge)]
        let rings = line.indices.map { i -> [Int] in
            let way = line[(i + 1) % count] - line[(i + count - 1) % count], out = simd_cross(way, up).normalized() ?? forward, pull = surface.pull(near: line[i]), free = arch(line[i]) * 0.5
            return rows.map { add(line[i] + out * t * $0.out + up * h * ($0.z < 0.6 ? free + $0.z * (1 - free) : $0.z), pull) }
        }
        for i in line.indices { let j = (i + 1) % count; for k in 0..<(rows.count - 1) { face([rings[i][k], rings[j][k], rings[j][k + 1], rings[i][k + 1]], rows[k].stuff, soft: false) } }
        for i in 0..<(count / 2) {
            let corners = [i, i + 1, count - 2 - i, count - 1 - i].map { rings[$0 % count][0] }
            var some = [Int](); for c in corners where !some.contains(c) { some.append(c) }
            if some.count > 2 { face(some.reversed(), .edge, soft: false) }
        }
    }
}
