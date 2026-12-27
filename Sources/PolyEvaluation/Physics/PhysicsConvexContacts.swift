import simd

/// Contacts between two convex shapes.
enum PhysicsConvexContacts {
    static func manifold(_ a: PhysicsConvexCollider, _ poseA: PhysicsPose, _ b: PhysicsConvexCollider, _ poseB: PhysicsPose,
                         margin: Double) -> PhysicsManifold? {
        // Everything happens around the first shape, far or near to the world's origin.
        let first = PlacedConvex(a, poseA, from: poseA.position), second = PlacedConvex(b, poseB, from: poseA.position)
        let apart = a.reach + b.reach + margin
        guard simd_distance_squared(first.p, second.p) <= apart * apart else { return nil }
        let base = poseA.position
        if b.kind == .sphere { return ball(second.p, b.radius, first, margin, base) }
        if a.kind == .sphere { return ball(first.p, a.radius, second, margin, base).map(\.flipped) }
        let capacity = first.largestFace + second.largestFace + 2
        return withUnsafeTemporaryAllocation(of: PhysicsContactPoint.self, capacity: capacity * 2) { buffer in
            let points = buffer.baseAddress!
            guard var (normal, count) = touch(first, second, margin: margin, points) else { return nil }
            count = PhysicsClipping.reduce(points, count, normal: normal, size: min(a.reach, b.reach))
            guard count > 0 else { return nil }
            normal = simd_normalize(normal)
            return PhysicsManifold(normal: normal, points: (0..<count).map {
                .init(position: points[$0].position + base, depth: points[$0].depth, feature: points[$0].feature)
            })
        }
    }

    /// The normal points from the shape to the ball.
    private static func ball(_ center: SIMD3<Double>, _ radius: Double, _ other: PlacedConvex, _ margin: Double, _ base: SIMD3<Double>)
        -> PhysicsManifold? {
        var moved = other
        moved.p -= center
        guard let hit = moved.closestToOrigin(limit: radius + margin), hit.distance < radius + margin else { return nil }
        let middle = hit.point + hit.normal * ((hit.distance - radius) / 2)
        return .init(normal: hit.normal, points: [.init(position: base + center + middle, depth: radius - hit.distance, feature: PhysicsFeature.deepest)])
    }

    /// Writes unreduced contacts. Needs room for the largest faces of both shapes and one more.
    static func touch(_ a: PlacedConvex, _ b: PlacedConvex, margin: Double, _ out: PhysicsClipping.Contacts) -> (SIMD3<Double>, Int)? {
        let size = a.shape.reach + b.shape.reach
        if a.shape.kind == .capsule, b.shape.kind == .capsule { return capsules(a, b, size, margin, out) }
        if a.shape.kind == .box, b.shape.kind == .box {
            guard let (normal, gap) = boxes(a, b, margin) else { return nil }
            let count = PhysicsClipping.contacts(a, b, normal: normal, size: size, margin: margin, out)
            // The best axis is exact when the faces really meet along it. Corners that miss each other need the general test.
            for i in 0..<count where out[i].depth >= -gap - 1e-6 * size { return (normal, count) }
        }
        guard let hit = separation(a, b, size: size, margin: margin) else { return nil }
        return (hit.normal, spread(a, b, hit, size: size, margin: margin, out))
    }

    struct Hit {
        var normal: SIMD3<Double>
        /// Includes the rounding of both shapes.
        var depth: Double
        /// On the surfaces.
        var a: SIMD3<Double>, b: SIMD3<Double>
    }

    /// The contact area along a known normal, with the deepest point itself if no corner of the area reaches it.
    static func spread<A: PhysicsSupport, B: PhysicsSupport>(_ a: A, _ b: B, _ hit: Hit, size: Double, margin: Double,
                                                             _ out: PhysicsClipping.Contacts) -> Int {
        var count = PhysicsClipping.contacts(a, b, normal: hit.normal, size: size, margin: margin, out)
        for i in 0..<count where out[i].depth >= hit.depth - 1e-6 * size { return count }
        (out + count).initialize(to: .init(position: (hit.a + hit.b) / 2, depth: hit.depth, feature: PhysicsFeature.deepest))
        count += 1
        return count
    }

    /// Exact normal and depth of any two shapes with support points, or nil beyond the margin.
    static func separation<A: PhysicsSupport, B: PhysicsSupport>(_ a: A, _ b: B, guess: SIMD3<Double>, size: Double, margin: Double,
                                                                 overlaps: inout Bool) -> Hit? {
        let round = a.rounding + b.rounding
        return withUnsafeTemporaryAllocation(of: PhysicsSimplexPoint.self, capacity: 4) { buffer in
            let simplex = buffer.baseAddress!
            var hit: Hit
            switch PhysicsGJK.distance(a, b, guess: guess, size: size, limit: margin + round, simplex) {
            case .apart: return nil
            case .near(let n, let d, let p, let q): hit = .init(normal: n, depth: round - d, a: p, b: q)
            case .overlap(let count):
                overlaps = true
                guard let out = PhysicsGJK.penetration(a, b, size: size, count: count, simplex) else { return nil }
                hit = .init(normal: out.normal, depth: out.depth + round, a: out.a, b: out.b)
            }
            if hit.depth > 0 { overlaps = true }
            hit.a += hit.normal * a.rounding
            hit.b -= hit.normal * b.rounding
            return hit
        }
    }

    private static func separation(_ a: PlacedConvex, _ b: PlacedConvex, size: Double, margin: Double) -> Hit? {
        var overlaps = false
        guard var hit = separation(a, b, guess: a.p - b.p, size: size, margin: margin, overlaps: &overlaps) else { return nil }
        if a.isCurved || b.isCurved { settle(a, b, &hit, size) }
        return hit
    }

    /// Curved overlaps are found by approximation. If a flat or straight side is just as good, it is the exact answer.
    private static func settle(_ a: PlacedConvex, _ b: PlacedConvex, _ hit: inout Hit, _ size: Double) {
        let found = hit.normal, radii = a.rounding + b.rounding
        guard hit.depth > radii - 1e-7 * size else { return }
        var best = hit.depth + 2e-6 * size
        func consider(_ n: SIMD3<Double>) {
            guard simd_dot(n, found) > 0.9994 else { return }
            let depth = simd_dot(a.support(n).point - b.support(-n).point, n) + radii
            if depth < best { best = depth; hit.normal = n; hit.depth = depth }
        }
        func sides(_ s: PlacedConvex, _ sign: Double) {
            let l = s.local(found * sign)
            switch s.shape.kind {
            case .cylinder:
                consider(s.m.columns.1 * (l.y >= 0 ? sign : -sign))
                let across = (l.x * l.x + l.z * l.z).squareRoot()
                if across > 0.5 { consider(s.m * SIMD3(l.x / across, 0, l.z / across) * sign) }
            case .box:
                for k in 0..<3 where abs(l[k]) > 0.9 { consider(s.m[k] * (l[k] >= 0 ? sign : -sign)) }
            case .hull:
                let hull = s.shape.hull.unsafelyUnwrapped, plane = hull.planes[hull.face(along: l)]
                consider(s.m * SIMD3(plane.x, plane.y, plane.z) * sign)
            default: break
            }
        }
        sides(a, 1)
        sides(b, -1)
        if a.shape.kind == .cylinder || a.shape.kind == .capsule, b.shape.kind == .cylinder || b.shape.kind == .capsule {
            // Round sides that lie on each other separate along the shortest line between the axes.
            let d = a.m.columns.1 * a.shape.half.y, e = b.m.columns.1 * b.shape.half.y
            let (s, t) = segments(a.p - d, d * 2, b.p - e, e * 2)
            let between = (b.p - e + e * (2 * t)) - (a.p - d + d * (2 * s)), l = simd_length(between)
            if l > 1e-6 * size { consider(between / l) }
        }
    }

    private static func capsules(_ a: PlacedConvex, _ b: PlacedConvex, _ size: Double, _ margin: Double,
                                 _ out: PhysicsClipping.Contacts) -> (SIMD3<Double>, Int)? {
        let d = a.m.columns.1 * (2 * a.shape.half.y), e = b.m.columns.1 * (2 * b.shape.half.y)
        let p = a.p - d / 2, q = b.p - e / 2
        let (s, t) = segments(p, d, q, e)
        let x = p + d * s, y = q + e * t
        let delta = y - x, l = simd_length(delta), radii = a.shape.radius + b.shape.radius
        guard l < radii + margin else { return nil }
        var n: SIMD3<Double>
        if l <= 1e-10 * size {
            // Crossing lines separate fastest across both. A zero-length axis
            // contributes no direction, so use the other line for the tangent.
            let cross = simd_cross(d, e)
            let axis = a.shape.half.y > 0 ? a.m.columns.1 : b.m.columns.1
            n = simd_length(cross) > 1e-9 * simd_length(d) * simd_length(e) ? simd_normalize(cross) : physicsTangents(axis).u
            if simd_dot(b.p - a.p, n) < 0 { n = -n }
        } else {
            n = delta / l
        }
        let hit = Hit(normal: n, depth: radii - l, a: x + n * a.shape.radius, b: y - n * b.shape.radius)
        let count = spread(a, b, hit, size: size, margin: margin, out)
        // Line clipping projects B's ends onto A. At A's ends the cut is along A
        // instead of perpendicular to B. Use the same nearest-point construction
        // on those ends as well, retaining the clipped features for warm starts.
        let length2 = simd_length_squared(e)
        for i in 0..<count where length2 > 0 {
            let end: SIMD3<Double>
            switch out[i].feature {
            case PhysicsFeature.corner(0, second: false): end = p
            case PhysicsFeature.corner(1, second: false): end = p + d
            default: continue
            }
            let foot = q + e * min(1, max(0, simd_dot(end - q, e) / length2))
            out[i].position = (end + foot + n * (a.shape.radius - b.shape.radius)) / 2
            out[i].depth = radii - simd_distance(end, foot)
        }
        return (n, count)
    }

    /// Closest points of two finite segments, as fractions along each.
    static func segments(_ p: SIMD3<Double>, _ d: SIMD3<Double>, _ q: SIMD3<Double>, _ e: SIMD3<Double>) -> (Double, Double) {
        let r = p - q, a = simd_length_squared(d), b = simd_length_squared(e), f = simd_dot(e, r), c = simd_dot(d, r), k = simd_dot(d, e)
        func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
        if a <= 0 { return (0, b <= 0 ? 0 : clamp(f / b)) }
        if b <= 0 { return (clamp(-c / a), 0) }

        // a*b - k*k loses the angle of nearly parallel axes. Even the cross product can
        // lose the direction of their common normal when the two products nearly cancel.
        func minor(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> Double {
            let zw = z * w
            return (-zw).addingProduct(x, y) + zw.addingProduct(-z, w)
        }
        let n = SIMD3(minor(d.y, e.z, d.z, e.y), minor(d.z, e.x, d.x, e.z), minor(d.x, e.y, d.y, e.x))
        let det = simd_length_squared(n), roundoff = 4 * Double.ulpOfOne
        if det <= roundoff * roundoff * a * b {
            // Parallel to working precision. Bisect the shared interval on each axis.
            // For disjoint segments both projections clamp to the same nearest end.
            return ((clamp(-c / a) + clamp((k - c) / a)) / 2, (clamp(f / b) + clamp((k + f) / b)) / 2)
        }

        // Constrain the line minimum to the first segment and project onto the second.
        // If its end intervenes, that end fixes the pair and we project it back.
        let s = clamp(simd_dot(-r, simd_cross(e, n)) / det)
        let t = (k * s + f) / b
        if t < 0 { return (clamp(-c / a), 0) }
        if t > 1 { return (clamp((k - c) / a), 1) }
        return (s, t)
    }

    /// Separating axes of two boxes. The normal of the least overlap, or of the widest gap, and that gap.
    private static func boxes(_ a: PlacedConvex, _ b: PlacedConvex, _ margin: Double) -> (SIMD3<Double>, Double)? {
        let r = simd_double3x3(a.local(b.m.columns.0), a.local(b.m.columns.1), a.local(b.m.columns.2))
        let t = a.local(b.p - a.p), ha = a.shape.half, hb = b.shape.half
        let ab = simd_double3x3(simd_abs(r.columns.0), simd_abs(r.columns.1), simd_abs(r.columns.2))
        let gapsA = simd_abs(t) - ha - (ab.columns.0 * hb.x + ab.columns.1 * hb.y + ab.columns.2 * hb.z)
        if gapsA.max() > margin { return nil }
        let tb = SIMD3(simd_dot(r.columns.0, t), simd_dot(r.columns.1, t), simd_dot(r.columns.2, t))
        let gapsB = simd_abs(tb) - hb - SIMD3(simd_dot(ab.columns.0, ha), simd_dot(ab.columns.1, ha), simd_dot(ab.columns.2, ha))
        if gapsB.max() > margin { return nil }
        // A later axis must be clearly better, so that resting boxes keep their normal.
        let slack = 1e-6 * min(ha.min(), hb.min())
        var best = -Double.infinity, normal = SIMD3<Double>.zero
        for k in 0..<3 where gapsA[k] > best + (k == 0 ? 0 : slack) { best = gapsA[k]; normal = t[k] < 0 ? -a.m[k] : a.m[k] }
        for k in 0..<3 where gapsB[k] > best + slack { best = gapsB[k]; normal = tb[k] < 0 ? -b.m[k] : b.m[k] }
        let faces = best
        for j in 0..<3 {
            let c = r[j], cAbs = ab[j], j1 = (j + 1) % 3, j2 = (j + 2) % 3
            for i in 0..<3 {
                let i1 = (i + 1) % 3, i2 = (i + 2) % 3
                let length = (c[i1] * c[i1] + c[i2] * c[i2]).squareRoot()
                guard length > 1e-6 else { continue }
                let s = t[i2] * c[i1] - t[i1] * c[i2]
                let ra = ha[i1] * cAbs[i2] + ha[i2] * cAbs[i1]
                let rb = hb[j1] * ab[j2][i] + hb[j2] * ab[j1][i]
                let gap = (abs(s) - ra - rb) / length
                if gap > margin { return nil }
                guard gap > best + slack, gap > faces + 1e-3 * abs(faces) + slack else { continue }
                best = gap
                var axis = SIMD3<Double>.zero
                axis[i1] = -c[i2]
                axis[i2] = c[i1]
                normal = a.m * (axis * ((s < 0 ? -1 : 1) / length))
            }
        }
        return (normal, best)
    }
}
