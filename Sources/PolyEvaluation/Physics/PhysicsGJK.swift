import simd

/// What the general distance and overlap tests need to know about a convex shape.
/// The shape is `rounding` larger all around than its support points say.
protocol PhysicsSupport {
    var rounding: Double { get }
    /// Curved shapes only approach the exact answer, so they stop at a looser tolerance.
    var isCurved: Bool { get }
    var largestFace: Int { get }
    /// The point farthest along `d`, which need not be unit length, and its number.
    func support(_ d: SIMD3<Double>) -> (point: SIMD3<Double>, id: Int32)
    /// Writes the face, edge or line that looks most along the unit vector `d`, in the frame. The number of each corner
    /// goes to `leaving`. Counterclockwise seen from outside.
    func face(along d: SIMD3<Double>, _ frame: PhysicsContactFrame, _ out: UnsafeMutablePointer<PhysicsClipVertex>)
        -> (count: Int, normal: SIMD3<Double>)
}

struct PhysicsPointSupport: PhysicsSupport {
    var point: SIMD3<Double>
    var rounding: Double { 0 }
    var isCurved: Bool { false }
    var largestFace: Int { 1 }
    @inline(__always) func support(_ d: SIMD3<Double>) -> (point: SIMD3<Double>, id: Int32) { (point, 0) }
    func face(along d: SIMD3<Double>, _ frame: PhysicsContactFrame, _ out: UnsafeMutablePointer<PhysicsClipVertex>)
        -> (count: Int, normal: SIMD3<Double>) { (0, d) }
}

struct PhysicsTriangleSupport: PhysicsSupport {
    var a: SIMD3<Double>, b: SIMD3<Double>, c: SIMD3<Double>
    var normal: SIMD3<Double>
    var rounding: Double { 0 }
    var isCurved: Bool { false }
    var largestFace: Int { 3 }
    @inline(__always) func support(_ d: SIMD3<Double>) -> (point: SIMD3<Double>, id: Int32) {
        let x = simd_dot(a, d), y = simd_dot(b, d), z = simd_dot(c, d)
        return x >= y ? (x >= z ? (a, 0) : (c, 2)) : (y >= z ? (b, 1) : (c, 2))
    }
    func face(along d: SIMD3<Double>, _ frame: PhysicsContactFrame, _ out: UnsafeMutablePointer<PhysicsClipVertex>)
        -> (count: Int, normal: SIMD3<Double>) {
        out[0] = frame.vertex(a, 0)
        out[1] = frame.vertex(b, 1)
        out[2] = frame.vertex(c, 2)
        return (3, normal)
    }
}

struct PhysicsSimplexPoint {
    var w: SIMD3<Double>, a: SIMD3<Double>, b: SIMD3<Double>
    var ia: Int32, ib: Int32
}

/// Distance and overlap of two convex shapes without their rounding. Normals point from the first to the second.
enum PhysicsGJK {
    enum Result {
        case apart
        case near(normal: SIMD3<Double>, distance: Double, a: SIMD3<Double>, b: SIMD3<Double>)
        case overlap(count: Int)
    }

    @inline(__always)
    static func sample<A: PhysicsSupport, B: PhysicsSupport>(_ a: A, _ b: B, _ d: SIMD3<Double>) -> PhysicsSimplexPoint {
        let p = a.support(d), q = b.support(-d)
        return .init(w: p.point - q.point, a: p.point, b: q.point, ia: p.id, ib: q.id)
    }

    /// - Parameters:
    ///   - guess: Roughly from b to a.
    ///   - size: A length of the order of both shapes together, which sets the tolerances.
    ///   - simplex: Room for four points, handed on to `penetration` after an overlap.
    static func distance<A: PhysicsSupport, B: PhysicsSupport>(_ a: A, _ b: B, guess: SIMD3<Double>, size: Double, limit: Double,
                                                               _ simplex: UnsafeMutablePointer<PhysicsSimplexPoint>) -> Result {
        var v = simd_length_squared(guess) > 0 ? guess : SIMD3(1, 0, 0)
        (simplex).initialize(to: sample(a, b, -v))
        var count = 1
        var weights = SIMD4<Double>(1, 0, 0, 0)
        v = simplex[0].w
        let curved = a.isCurved || b.isCurved
        let touching = (1e-9 * size) * (1e-9 * size), accuracy = curved ? 1e-9 : 1e-13
        var squared = simd_length_squared(v)
        for _ in 0..<(curved ? 96 : 48) {
            if squared <= touching { return .overlap(count: count) }
            let s = sample(a, b, -v)
            let reach = simd_dot(v, s.w)
            if reach > 0, reach * reach > limit * limit * squared { return .apart }
            if squared - reach <= accuracy * squared { break }
            var known = false
            for i in 0..<count where simplex[i].ia == s.ia && simplex[i].ib == s.ib && simplex[i].w == s.w { known = true }
            if known { break }
            (simplex + count).initialize(to: s)
            count += 1
            var kept = count, next = SIMD4<Double>.zero
            guard let point = closest(simplex, &kept, &next) else { return .overlap(count: count) }
            let length = simd_length_squared(point)
            count = kept
            weights = next
            v = point
            // Rounding has the last word once nothing gets closer.
            if length >= squared { squared = length; break }
            squared = length
        }
        if squared <= touching { return .overlap(count: count) }
        let distance = squared.squareRoot()
        if distance > limit { return .apart }
        var p = SIMD3<Double>.zero, q = SIMD3<Double>.zero
        for i in 0..<count { p += simplex[i].a * weights[i]; q += simplex[i].b * weights[i] }
        return .near(normal: -v / distance, distance: distance, a: p, b: q)
    }

    /// The point of the simplex closest to the origin. Drops corners that do not matter. Nil when the origin is inside.
    @inline(__always)
    private static func closest(_ s: UnsafeMutablePointer<PhysicsSimplexPoint>, _ count: inout Int,
                                _ weights: inout SIMD4<Double>) -> SIMD3<Double>? {
        switch count {
        case 2:
            let w = segment(s[0].w, s[1].w)
            return keep(s, &count, SIMD4(w.x, w.y, 0, 0), &weights)
        case 3:
            let w = triangle(s[0].w, s[1].w, s[2].w)
            return keep(s, &count, SIMD4(w, 0), &weights)
        default:
            let a = s[0].w, b = s[1].w, c = s[2].w, d = s[3].w
            let ab = b - a, ac = c - a, ad = d - a
            let volume = simd_dot(ab, simd_cross(ac, ad))
            let scale = simd_length(ab) * simd_length(ac) * simd_length(ad)
            let flat = abs(volume) <= 1e-12 * scale
            let side = volume > 0 ? 1.0 : -1.0
            var best = Double.infinity, chosen = SIMD4<Double>.zero
            func consider(_ p: SIMD3<Double>, _ q: SIMD3<Double>, _ r: SIMD3<Double>, _ place: (SIMD3<Double>) -> SIMD4<Double>) {
                // For a positive volume each listed face winds outward.
                guard flat || -simd_dot(p, simd_cross(q - p, r - p)) * side > 0 else { return }
                let w = triangle(p, q, r)
                let point = p * w.x + q * w.y + r * w.z, length = simd_length_squared(point)
                if length < best { best = length; chosen = place(w) }
            }
            consider(a, c, b) { SIMD4($0.x, $0.z, $0.y, 0) }
            consider(a, b, d) { SIMD4($0.x, $0.y, 0, $0.z) }
            consider(a, d, c) { SIMD4($0.x, 0, $0.z, $0.y) }
            consider(b, c, d) { SIMD4(0, $0.x, $0.y, $0.z) }
            if best == .infinity { return nil }
            return keep(s, &count, chosen, &weights)
        }
    }

    @inline(__always)
    private static func keep(_ s: UnsafeMutablePointer<PhysicsSimplexPoint>, _ count: inout Int, _ w: SIMD4<Double>,
                             _ weights: inout SIMD4<Double>) -> SIMD3<Double> {
        var kept = 0, point = SIMD3<Double>.zero
        weights = .zero
        for i in 0..<count where w[i] > 0 {
            if kept != i { s[kept] = s[i] }
            weights[kept] = w[i]
            point += s[i].w * w[i]
            kept += 1
        }
        count = kept
        return point
    }

    @inline(__always)
    static func segment(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD2<Double> {
        let d = b - a, l = simd_length_squared(d)
        guard l > 0 else { return [1, 0] }
        let t = min(max(-simd_dot(a, d) / l, 0), 1)
        return [1 - t, t]
    }

    /// Weights of the point of a triangle closest to the origin.
    static func triangle(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> SIMD3<Double> {
        let ab = b - a, ac = c - a
        let d1 = -simd_dot(ab, a), d2 = -simd_dot(ac, a)
        if d1 <= 0, d2 <= 0 { return [1, 0, 0] }
        let d3 = -simd_dot(ab, b), d4 = -simd_dot(ac, b)
        if d3 >= 0, d4 <= d3 { return [0, 1, 0] }
        let d5 = -simd_dot(ab, c), d6 = -simd_dot(ac, c)
        if d6 >= 0, d5 <= d6 { return [0, 0, 1] }
        // The normal decides which side of each edge the origin is on. It stays accurate for slivers.
        let n = simd_cross(ab, ac)
        let u = simd_dot(n, simd_cross(b, c)), v = simd_dot(n, simd_cross(c, a)), w = simd_dot(n, simd_cross(a, b))
        let total = u + v + w
        if u > 0, v > 0, w > 0, total > 0 { return [u / total, v / total, w / total] }
        var best = Double.infinity, result = SIMD3<Double>(1, 0, 0)
        let x = segment(a, b), y = segment(b, c), z = segment(c, a)
        let p = simd_length_squared(a * x.x + b * x.y), q = simd_length_squared(b * y.x + c * y.y), r = simd_length_squared(c * z.x + a * z.y)
        if p < best { best = p; result = [x.x, x.y, 0] }
        if q < best { best = q; result = [0, y.x, y.y] }
        if r < best { result = [z.y, 0, z.x] }
        return result
    }

    // MARK: - Overlap

    private struct Face {
        var normal: SIMD3<Double>
        var distance: Double
        var i: Int32, j: Int32, k: Int32
    }

    /// The shortest way out of an overlap, by growing a polyhedron inside the difference of the shapes. Nil when that
    /// difference is flat, such as two shapes in one plane.
    static func penetration<A: PhysicsSupport, B: PhysicsSupport>(_ a: A, _ b: B, size: Double, count: Int,
                                                                  _ simplex: UnsafeMutablePointer<PhysicsSimplexPoint>)
        -> (normal: SIMD3<Double>, depth: Double, a: SIMD3<Double>, b: SIMD3<Double>)? {
        let vertexLimit = 100, faceLimit = 2 * vertexLimit + 16
        return withUnsafeTemporaryAllocation(of: PhysicsSimplexPoint.self, capacity: vertexLimit) { points in
            withUnsafeTemporaryAllocation(of: Face.self, capacity: faceLimit) { faceBuffer in
                withUnsafeTemporaryAllocation(of: SIMD2<Int32>.self, capacity: faceLimit * 3) { edgeBuffer in
                    let p = points.baseAddress!, faces = faceBuffer.baseAddress!, edges = edgeBuffer.baseAddress!
                    for i in 0..<count { (p + i).initialize(to: simplex[i]) }
                    guard tetrahedron(a, b, size: size, count, p) else { return nil }
                    var used = 4, faceCount = 0
                    func add(_ i: Int32, _ j: Int32, _ k: Int32) {
                        let x = p[Int(i)].w, y = p[Int(j)].w, z = p[Int(k)].w
                        let n = simd_cross(y - x, z - x), l = simd_length(n)
                        let area = simd_length(y - x) * simd_length(z - x)
                        // Slivers close the surface but never answer.
                        let ok = l > 1e-12 * area && l > 0
                        let unit = ok ? n / l : .zero
                        (faces + faceCount).initialize(to: Face(normal: unit, distance: ok ? simd_dot(unit, x) : .infinity, i: i, j: j, k: k))
                        faceCount += 1
                    }
                    if simd_dot(p[1].w - p[0].w, simd_cross(p[2].w - p[0].w, p[3].w - p[0].w)) > 0 {
                        add(0, 2, 1); add(0, 1, 3); add(0, 3, 2); add(1, 2, 3)
                    } else {
                        add(0, 1, 2); add(0, 3, 1); add(0, 2, 3); add(1, 3, 2)
                    }
                    let tolerance = (a.isCurved || b.isCurved ? 1e-6 : 1e-10) * size
                    var best = faces[0], bestDepth = Double.infinity
                    while true {
                        var pick = -1, low = Double.infinity
                        for f in 0..<faceCount where faces[f].distance < low { low = faces[f].distance; pick = f }
                        guard pick >= 0 else { break }
                        let face = faces[pick]
                        let s = sample(a, b, face.normal)
                        let depth = simd_dot(s.w, face.normal)
                        // `depth` is a true way out. The face only bounds it from below.
                        if depth < bestDepth { bestDepth = depth; best = face }
                        if depth - face.distance <= tolerance || bestDepth - face.distance <= tolerance || used == vertexLimit { break }
                        var known = false
                        for i in 0..<used where p[i].w == s.w { known = true; break }
                        if known { break }
                        (p + used).initialize(to: s)
                        var edgeCount = 0
                        func edge(_ i: Int32, _ j: Int32) {
                            for e in 0..<edgeCount where edges[e].x == j && edges[e].y == i {
                                edgeCount -= 1
                                edges[e] = edges[edgeCount]
                                return
                            }
                            (edges + edgeCount).initialize(to: [i, j])
                            edgeCount += 1
                        }
                        var f = 0
                        while f < faceCount {
                            let g = faces[f]
                            if f == pick || (g.distance < .infinity && simd_dot(g.normal, s.w) - g.distance > 1e-13 * size) {
                                edge(g.i, g.j); edge(g.j, g.k); edge(g.k, g.i)
                                faceCount -= 1
                                faces[f] = faces[faceCount]
                                if pick == faceCount { pick = f; continue }
                                if f == pick { pick = -1 }
                            } else { f += 1 }
                        }
                        guard edgeCount >= 3, faceCount + edgeCount <= faceLimit else { break }
                        for e in 0..<edgeCount { add(edges[e].x, edges[e].y, Int32(used)) }
                        used += 1
                    }
                    guard bestDepth < .infinity else { return nil }
                    let x = p[Int(best.i)], y = p[Int(best.j)], z = p[Int(best.k)]
                    let foot = best.normal * best.distance
                    let w = triangle(x.w - foot, y.w - foot, z.w - foot)
                    return (best.normal, bestDepth, x.a * w.x + y.a * w.y + z.a * w.z, x.b * w.x + y.b * w.y + z.b * w.z)
                }
            }
        }
    }

    /// Completes a simplex that holds the origin to four corners with volume.
    private static func tetrahedron<A: PhysicsSupport, B: PhysicsSupport>(_ a: A, _ b: B, size: Double, _ start: Int,
                                                                          _ p: UnsafeMutablePointer<PhysicsSimplexPoint>) -> Bool {
        let tiny = 1e-9 * size
        var count = start
        if count == 4 {
            let n = simd_cross(p[1].w - p[0].w, p[2].w - p[0].w), l = simd_length(n)
            if l > tiny * tiny, abs(simd_dot(p[3].w - p[0].w, n)) > tiny * l { return true }
            count = 3
        }
        if count == 3, simd_length(simd_cross(p[1].w - p[0].w, p[2].w - p[0].w)) <= tiny * simd_length(p[1].w - p[0].w) { count = 2 }
        if count == 2, simd_distance(p[0].w, p[1].w) <= tiny { count = 1 }
        if count == 1 {
            for k in 0..<6 where count == 1 {
                var d = SIMD3<Double>.zero
                d[k % 3] = k < 3 ? 1 : -1
                let s = sample(a, b, d)
                if simd_distance(s.w, p[0].w) > tiny { (p + 1).initialize(to: s); count = 2 }
            }
            if count == 1 { return false }
        }
        if count == 2 {
            let axis = simd_normalize(p[1].w - p[0].w)
            let (u, v) = physicsTangents(axis)
            for d in [u, v, -u, -v] where count == 2 {
                let s = sample(a, b, d)
                if simd_length(simd_cross(s.w - p[0].w, axis)) > tiny { (p + 2).initialize(to: s); count = 3 }
            }
            if count == 2 { return false }
        }
        let n = simd_normalize(simd_cross(p[1].w - p[0].w, p[2].w - p[0].w))
        for d in [n, -n] {
            let s = sample(a, b, d)
            if abs(simd_dot(s.w - p[0].w, n)) > tiny { (p + 3).initialize(to: s); return true }
        }
        return false
    }
}
