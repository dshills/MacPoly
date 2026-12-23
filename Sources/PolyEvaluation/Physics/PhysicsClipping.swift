import simd

/// A corner of a face seen along the contact normal.
struct PhysicsClipVertex {
    var x: Double, y: Double
    /// Along the normal.
    var h: Double
    /// Numbers of the edges before and after this corner. See `PhysicsFeature`.
    var entering: UInt32
    var leaving: UInt32
}

/// A plane to compare two faces in. Heights run along the normal.
struct PhysicsContactFrame {
    let n: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>

    @inline(__always) init(_ n: SIMD3<Double>) {
        self.n = n
        (u, v) = physicsTangents(n)
    }

    @inline(__always) func vertex(_ p: SIMD3<Double>, _ id: UInt32) -> PhysicsClipVertex {
        .init(x: simd_dot(p, u), y: simd_dot(p, v), h: simd_dot(p, n), entering: 0, leaving: id)
    }

    @inline(__always) func point(_ x: Double, _ y: Double, _ h: Double) -> SIMD3<Double> { u * x + v * y + n * h }
}

/// Numbers that stay the same while the same parts of two shapes touch.
///
/// An edge is its shape (bit 16) and its two corners, one byte each. A contact is either a corner, or a pair of edges.
enum PhysicsFeature {
    static let deepest: UInt64 = 3 << 40
    private static let corner: UInt64 = 1 << 40
    private static let pair: UInt64 = 2 << 40

    @inline(__always) static func edge(_ shape: UInt32, _ from: UInt32, _ to: UInt32) -> UInt32 { shape << 16 | from << 8 | to }

    @inline(__always) static func contact(_ a: UInt32, _ b: UInt32) -> UInt64 {
        if a >> 16 == b >> 16, a & 0xff == (b >> 8) & 0xff { return corner | UInt64((a >> 16) << 8 | a & 0xff) }
        return pair | UInt64(max(a, b)) << 17 | UInt64(min(a, b))
    }

    static func corner(_ id: Int, second: Bool) -> UInt64 { corner | (second ? 0x100 : 0) | UInt64(id) }
    /// A corner of the second shape alone, whatever it lies on.
    @inline(__always) static func belongsToSecond(_ f: UInt64) -> Bool { f >> 40 == 1 && f & 0x100 != 0 }

    /// Tells apart equal features of different triangles or joined shapes.
    @inline(__always) static func mixed(_ f: UInt64, _ part: UInt64) -> UInt64 {
        var x = f ^ (part &+ 1) &* 0x9e37_79b9_7f4a_7c15
        x = (x ^ x >> 30) &* 0xbf58_476d_1ce4_e5b9
        x = (x ^ x >> 27) &* 0x94d0_49bb_1331_11eb
        return x ^ x >> 31
    }
}

enum PhysicsClipping {
    typealias Contacts = UnsafeMutablePointer<PhysicsContactPoint>

    /// Where the faces of two shapes lie over each other along a normal from a to b. Writes every corner of that area with
    /// a gap below `margin`, at most `a.largestFace + b.largestFace` points.
    static func contacts<A: PhysicsSupport, B: PhysicsSupport>(_ a: A, _ b: B, normal n: SIMD3<Double>, size: Double, margin: Double,
                                                               _ out: Contacts) -> Int {
        let frame = PhysicsContactFrame(n)
        let capacity = 2 * (a.largestFace + b.largestFace) + 2
        return withUnsafeTemporaryAllocation(of: PhysicsClipVertex.self, capacity: capacity * 3) { buffer in
            let first = buffer.baseAddress!, second = first + capacity, spare = second + capacity
            let (countA, normalA) = a.face(along: n, frame, first)
            let (countB, normalB) = b.face(along: -n, frame, second)
            guard countA >= 2, countB >= 2 else { return 0 }
            number(first, countA, 0)
            number(second, countB, 1)
            let r = a.rounding, s = b.rounding
            if countA >= 3 {
                guard let plane = Plane(first[0], normalA, frame) else { return 0 }
                return clip(second, countB, by: first, countA, ccw: true, spare, size: size) { p in
                    // A face of the second shape is flat too, so its corners carry its height.
                    let low = plane.height(p.x, p.y) + r, high = p.h - s
                    return (low - high, (low + high) / 2)
                } emit: { p, depth, height, k in
                    emit(frame, p, depth, height, margin, out, k)
                }
            }
            if countB >= 3 {
                guard let plane = Plane(second[0], normalB, frame) else { return 0 }
                return clip(first, countA, by: second, countB, ccw: false, spare, size: size) { p in
                    let low = p.h + r, high = plane.height(p.x, p.y) - s
                    return (low - high, (low + high) / 2)
                } emit: { p, depth, height, k in
                    emit(frame, p, depth, height, margin, out, k)
                }
            }
            return lines(first, second, frame, r, s, margin, out)
        }
    }

    @inline(__always)
    private static func emit(_ frame: PhysicsContactFrame, _ p: PhysicsClipVertex, _ depth: Double, _ height: Double, _ margin: Double,
                             _ out: Contacts, _ k: Int) -> Bool {
        guard depth > -margin else { return false }
        (out + k).initialize(to: .init(position: frame.point(p.x, p.y, height), depth: depth,
                                       feature: PhysicsFeature.contact(p.entering, p.leaving)))
        return true
    }

    private struct Plane {
        var x: Double, y: Double, h: Double, dx: Double, dy: Double

        init?(_ p: PhysicsClipVertex, _ normal: SIMD3<Double>, _ frame: PhysicsContactFrame) {
            let c = simd_dot(normal, frame.n)
            // Seen edge on, a face says nothing about heights.
            guard abs(c) > 0.05 else { return nil }
            (x, y, h) = (p.x, p.y, p.h)
            dx = -simd_dot(normal, frame.u) / c
            dy = -simd_dot(normal, frame.v) / c
        }

        @inline(__always) func height(_ px: Double, _ py: Double) -> Double { h + dx * (px - x) + dy * (py - y) }
    }

    /// Turns corner numbers into edge numbers.
    @inline(__always)
    private static func number(_ p: UnsafeMutablePointer<PhysicsClipVertex>, _ count: Int, _ shape: UInt32) {
        if count == 2 {
            for i in 0..<2 {
                let edge = PhysicsFeature.edge(shape, p[i].leaving, p[i].leaving)
                p[i].entering = edge
                p[i].leaving = edge
            }
            return
        }
        let start = p[0].leaving
        var previous = PhysicsFeature.edge(shape, p[count - 1].leaving, start)
        for i in 0..<count {
            let edge = PhysicsFeature.edge(shape, p[i].leaving, i + 1 == count ? start : p[i + 1].leaving)
            p[i].entering = previous
            p[i].leaving = edge
            previous = edge
        }
    }

    @inline(__always)
    private static func clip(_ subject: UnsafeMutablePointer<PhysicsClipVertex>, _ subjectCount: Int,
                             by face: UnsafeMutablePointer<PhysicsClipVertex>, _ faceCount: Int, ccw: Bool,
                             _ spare: UnsafeMutablePointer<PhysicsClipVertex>, size: Double,
                             measure: (PhysicsClipVertex) -> (Double, Double),
                             emit: (PhysicsClipVertex, Double, Double, Int) -> Bool) -> Int {
        // Edges that lie exactly on each other count as touching.
        let slack = 1e-7 * size, isLine = subjectCount == 2
        var from = subject, to = spare, count = subjectCount
        for i in 0..<faceCount {
            let p = face[i], q = face[i + 1 == faceCount ? 0 : i + 1]
            var ex = q.x - p.x, ey = q.y - p.y
            let length = (ex * ex + ey * ey).squareRoot()
            guard length > 0 else { continue }
            let scale = (ccw ? 1 : -1) / length
            ex *= scale; ey *= scale
            @inline(__always) func side(_ c: PhysicsClipVertex) -> Double { ex * (c.y - p.y) - ey * (c.x - p.x) + slack }
            func cross(_ c: PhysicsClipVertex, _ d: PhysicsClipVertex, _ sc: Double, _ sd: Double, _ entering: UInt32, _ leaving: UInt32)
                -> PhysicsClipVertex {
                let t = sc / (sc - sd)
                return .init(x: c.x + (d.x - c.x) * t, y: c.y + (d.y - c.y) * t, h: c.h + (d.h - c.h) * t, entering: entering, leaving: leaving)
            }
            if isLine {
                let c = from[0], d = from[1], sc = side(c), sd = side(d)
                if sc < 0 && sd < 0 { return 0 }
                let along = PhysicsFeature.edge(c.leaving >> 16 & 1, 0xfe, 0xff)
                if sc < 0 { from[0] = cross(c, d, sc, sd, p.leaving, along) } else if sd < 0 { from[1] = cross(c, d, sc, sd, along, p.leaving) }
                continue
            }
            var kept = 0, c = from[count - 1], sc = side(c)
            for k in 0..<count {
                let d = from[k], sd = side(d)
                if (sc < 0) != (sd < 0) {
                    (to + kept).initialize(to: sc < 0 ? cross(c, d, sc, sd, p.leaving, c.leaving) : cross(c, d, sc, sd, c.leaving, p.leaving))
                    kept += 1
                }
                if sd >= 0 { (to + kept).initialize(to: d); kept += 1 }
                c = d
                sc = sd
            }
            if kept == 0 { return 0 }
            count = kept
            swap(&from, &to)
        }
        var written = 0
        for k in 0..<count {
            let (depth, height) = measure(from[k])
            if emit(from[k], depth, height, written) { written += 1 }
        }
        return written
    }

    /// Two lines side by side, such as lying capsules, touch at both ends of the stretch they share.
    private static func lines(_ a: UnsafeMutablePointer<PhysicsClipVertex>, _ b: UnsafeMutablePointer<PhysicsClipVertex>,
                              _ frame: PhysicsContactFrame, _ r: Double, _ s: Double, _ margin: Double, _ out: Contacts) -> Int {
        let p = SIMD3(a[0].x, a[0].y, a[0].h), d = SIMD3(a[1].x, a[1].y, a[1].h) - p
        var q0 = SIMD3(b[0].x, b[0].y, b[0].h), q1 = SIMD3(b[1].x, b[1].y, b[1].h)
        let l = simd_length_squared(d), e = q1 - q0, m = simd_length_squared(e)
        let dot = simd_dot(d, e)
        guard l > 0, m > 0, dot * dot > 0.96 * l * m else { return 0 }
        let s0 = simd_dot(q0 - p, d) / l, s1 = simd_dot(q1 - p, d) / l
        var ids = (PhysicsFeature.contact(b[0].entering, b[0].leaving), PhysicsFeature.contact(b[1].entering, b[1].leaving))
        func cut(_ t: Double) -> (SIMD3<Double>, UInt64)? {
            if t < 0 {
                guard max(s0, s1) >= 0 else { return nil }
                return (q0 + e * ((0 - s0) / (s1 - s0)), PhysicsFeature.contact(a[0].entering, a[0].leaving))
            }
            if t > 1 {
                guard min(s0, s1) <= 1 else { return nil }
                return (q0 + e * ((1 - s0) / (s1 - s0)), PhysicsFeature.contact(a[1].entering, a[1].leaving))
            }
            return (t == s0 ? q0 : q1, t == s0 ? ids.0 : ids.1)
        }
        guard let x = cut(s0), let y = cut(s1) else { return 0 }
        (q0, q1) = (x.0, y.0)
        ids = (x.1, y.1)
        var written = 0
        for (q, id) in [(q0, ids.0), (q1, ids.1)] {
            let t = min(max(simd_dot(q - p, d) / l, 0), 1), near = p + d * t
            let gap = simd_distance(q, near)
            // Curved sides fall away from each other sideways.
            let depth = r + s > 0 ? min(r + s - gap, near.z + r - q.z + s) : near.z - q.z
            guard depth > -margin else { continue }
            let middle = (near.z + r + q.z - s) / 2
            (out + written).initialize(to: .init(position: frame.point((near.x + q.x) / 2, (near.y + q.y) / 2, middle), depth: depth, feature: id))
            written += 1
        }
        return written
    }

    /// Keeps the deepest point and up to three more that spread the most. Works in place.
    static func reduce(_ p: Contacts, _ count: Int, normal n: SIMD3<Double>, size: Double) -> Int {
        guard count > 1 else { return count }
        let near = 1e-4 * size
        if count <= 4 {
            var kept = 0
            for i in 0..<count {
                var twin = -1
                for j in 0..<kept where simd_distance_squared(p[i].position, p[j].position) < near * near { twin = j }
                if twin >= 0 { if p[i].depth > p[twin].depth { p[twin] = p[i] } } else { p[kept] = p[i]; kept += 1 }
            }
            return kept
        }
        var depth = -Double.infinity
        for i in 0..<count { depth = max(depth, p[i].depth) }
        // Among equally deep points a fixed direction decides, so that noise does not.
        let (u, v) = physicsTangents(n)
        let bias = u + v * 0.31
        func farthest(from start: Int, _ measure: (Int) -> Double) -> (Int, Double) {
            var best = start, value = -Double.infinity
            // The first of nearly equal points wins, so that noise does not choose.
            for i in start..<count { let m = measure(i); if m > value + 1e-3 * abs(value) || value == -.infinity { value = m; best = i } }
            return (best, value)
        }
        func take(_ i: Int, _ slot: Int) { if i != slot { let t = p[i]; p[i] = p[slot]; p[slot] = t } }
        take(farthest(from: 0) { p[$0].depth >= depth - 1e-6 * size ? simd_dot(p[$0].position, bias) : -.infinity }.0, 0)
        let a = p[0].position
        let (second, far) = farthest(from: 1) { simd_distance_squared(p[$0].position, a) }
        guard far > near * near else { return 1 }
        take(second, 1)
        let side = simd_cross(n, p[1].position - a), width = near * far.squareRoot()
        let (third, spread) = farthest(from: 2) { abs(simd_dot(p[$0].position - a, side)) }
        guard spread > width else { return 2 }
        take(third, 2)
        // The fourth adds the most area beyond an edge of the triangle.
        var (x, y, z) = (a, p[1].position, p[2].position)
        if simd_dot(simd_cross(y - x, z - x), n) < 0 { swap(&y, &z) }
        func beyond(_ q: SIMD3<Double>, _ s: SIMD3<Double>, _ e: SIMD3<Double>) -> Double { -simd_dot(simd_cross(e - s, q - s), n) }
        let (fourth, extra) = farthest(from: 3) { let q = p[$0].position; return max(beyond(q, x, y), beyond(q, y, z), beyond(q, z, x)) }
        guard extra > width else { return 3 }
        take(fourth, 3)
        return 4
    }
}
