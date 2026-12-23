import Foundation
import PolyCore
import simd

/// Box, sphere, capsule, cylinder or hull. The cylinder is a true one, its flat ends are 16-sided only where a contact
/// needs corners.
final class PhysicsConvexCollider: PhysicsCollider, @unchecked Sendable {
    enum Kind { case sphere, capsule, cylinder, box, hull }

    let kind: Kind
    /// Half the edges of a box. For capsules and cylinders Y holds half the straight part.
    let half: SIMD3<Double>
    let radius: Double
    /// Axes of the shape in the body's frame. Capsules and cylinders run along Y.
    let basis: simd_double3x3
    /// The middle of the shape in the body's frame, away from zero only inside a joined body.
    let origin: SIMD3<Double>
    let hull: PhysicsHullData?
    let center: SIMD3<Double>
    let volume: Double
    let inertiaPerMass: simd_double3x3
    /// Reaches every point from the middle of the shape.
    let reach: Double

    var isSurface: Bool { false }
    var rounding: Double { kind == .sphere || kind == .capsule ? radius : 0 }

    private init(kind: Kind, half: SIMD3<Double>, radius: Double, basis: simd_double3x3, origin: SIMD3<Double>, hull: PhysicsHullData?,
                 center: SIMD3<Double>, volume: Double, inertia: simd_double3x3, reach: Double) {
        self.kind = kind
        self.half = half
        self.radius = radius
        self.basis = basis
        self.origin = origin
        self.hull = hull
        self.center = center
        self.volume = volume
        inertiaPerMass = inertia
        self.reach = reach
    }

    private convenience init(kind: Kind, half: SIMD3<Double>, radius: Double, basis: simd_double3x3, center: SIMD3<Double>, volume: Double,
                             moments: SIMD3<Double>, reach: Double) {
        self.init(kind: kind, half: half, radius: radius, basis: basis, origin: .zero, hull: nil, center: center, volume: volume,
                  inertia: basis * simd_double3x3(diagonal: moments) * basis.transpose, reach: reach)
    }

    static func sphere(radius r: Double, center: SIMD3<Double> = .zero) -> PhysicsConvexCollider {
        .init(kind: .sphere, half: .zero, radius: r, basis: matrix_identity_double3x3, center: center, volume: 4 / 3 * .pi * r * r * r,
              moments: SIMD3(repeating: 0.4 * r * r), reach: r)
    }

    static func box(half h: SIMD3<Double>, center: SIMD3<Double> = .zero, basis: simd_double3x3 = matrix_identity_double3x3) -> PhysicsConvexCollider {
        let q = h * h
        return .init(kind: .box, half: h, radius: 0, basis: basis, center: center, volume: 8 * h.x * h.y * h.z,
                     moments: SIMD3(q.y + q.z, q.x + q.z, q.x + q.y) / 3, reach: simd_length(h))
    }

    /// `halfLine` is half the height without the caps.
    static func capsule(radius r: Double, halfLine h: Double, center: SIMD3<Double> = .zero,
                        basis: simd_double3x3 = matrix_identity_double3x3) -> PhysicsConvexCollider {
        let tube = 2 * Double.pi * r * r * h, caps = 4 / 3 * Double.pi * r * r * r, volume = tube + caps
        let along = (tube * r * r / 2 + caps * 0.4 * r * r) / volume
        let across = (tube * (r * r / 4 + h * h / 3) + caps * (0.4 * r * r + h * h + 0.75 * h * r)) / volume
        return .init(kind: .capsule, half: [0, h, 0], radius: r, basis: basis, center: center, volume: volume,
                     moments: [across, along, across], reach: h + r)
    }

    static func cylinder(radius r: Double, half h: Double, center: SIMD3<Double> = .zero,
                         basis: simd_double3x3 = matrix_identity_double3x3) -> PhysicsConvexCollider {
        let across = r * r / 4 + h * h / 3
        return .init(kind: .cylinder, half: [0, h, 0], radius: r, basis: basis, center: center, volume: 2 * .pi * r * r * h,
                     moments: [across, r * r / 2, across], reach: (r * r + h * h).squareRoot())
    }

    static func hull(_ points: [SIMD3<Double>]) throws -> PhysicsConvexCollider {
        let (data, mass) = try PhysicsHullData.make(points)
        return .init(kind: .hull, half: .zero, radius: 0, basis: matrix_identity_double3x3, origin: .zero, hull: data, center: mass.center,
                     volume: mass.volume, inertia: mass.inertia, reach: data.radius)
    }

    /// The same shape as part of a body with another center of mass.
    func moved(to origin: SIMD3<Double>) -> PhysicsConvexCollider {
        .init(kind: kind, half: half, radius: radius, basis: basis, origin: origin, hull: hull, center: center, volume: volume,
              inertia: inertiaPerMass, reach: reach)
    }

    // MARK: PhysicsCollider

    func bounds(_ pose: PhysicsPose) -> PhysicsBounds {
        let placed = PlacedConvex(self, pose, from: .zero)
        let (low, high) = placed.extent
        return .init(lower: placed.p + low, upper: placed.p + high)
    }

    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold] {
        if let other = other as? PhysicsConvexCollider {
            return PhysicsConvexContacts.manifold(self, pose, other, otherPose, margin: margin).map { [$0] } ?? []
        }
        return other.contacts(otherPose, with: self, pose, margin: margin).map(\.flipped)
    }

    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint? {
        let placed = PlacedConvex(self, pose, from: point)
        guard let hit = placed.closestToOrigin(limit: limit) else { return nil }
        return .init(position: point + hit.point, normal: hit.normal, distance: hit.distance)
    }

    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)? {
        let placed = PlacedConvex(self, pose, from: start)
        return PhysicsCast.advance(motion: motion, radius: radius, size: reach + radius) { t in
            var moved = placed
            moved.p -= motion * t
            let hit = moved.closestToOrigin(limit: .infinity)
            return (hit?.distance ?? .infinity, hit?.normal ?? .zero)
        }
    }

    /// Where a line crosses the shape, as distances along the unit vector `d` from `p`, both in the shape's own axes.
    func crossing(_ p: SIMD3<Double>, _ d: SIMD3<Double>) -> (Double, Double)? {
        func ball(_ c: SIMD3<Double>) -> (Double, Double)? {
            let o = p - c, b = simd_dot(o, d), k = b * b - simd_length_squared(o) + radius * radius
            guard k > 0 else { return nil }
            return (-b - k.squareRoot(), -b + k.squareRoot())
        }
        func tube() -> (Double, Double)? {
            var low = -Double.infinity, high = Double.infinity
            let a = d.x * d.x + d.z * d.z, b = p.x * d.x + p.z * d.z, c = p.x * p.x + p.z * p.z - radius * radius
            if a > 1e-18 {
                let k = b * b - a * c
                guard k > 0 else { return nil }
                (low, high) = ((-b - k.squareRoot()) / a, (-b + k.squareRoot()) / a)
            } else if c >= 0 { return nil }
            guard slab(p.y, d.y, half.y, &low, &high) else { return nil }
            return (low, high)
        }
        func slab(_ p: Double, _ d: Double, _ h: Double, _ low: inout Double, _ high: inout Double) -> Bool {
            if abs(d) < 1e-15 { return abs(p) < h }
            let a = (-h - p) / d, b = (h - p) / d
            low = max(low, min(a, b))
            high = min(high, max(a, b))
            return low < high
        }
        switch kind {
        case .sphere: return ball(.zero)
        case .cylinder: return tube()
        case .capsule:
            // The union of convex parts is convex here, so the outermost crossings are enough.
            let parts = [tube(), ball(half), ball(-half)].compactMap { $0 }
            guard let low = parts.map(\.0).min(), let high = parts.map(\.1).max() else { return nil }
            return (low, high)
        case .box:
            var low = -Double.infinity, high = Double.infinity
            for k in 0..<3 where !slab(p[k], d[k], half[k], &low, &high) { return nil }
            return (low, high)
        case .hull:
            guard let hull else { return nil }
            var low = -Double.infinity, high = Double.infinity
            for f in 0..<hull.faceCount {
                let plane = hull.planes[f], n = SIMD3(plane.x, plane.y, plane.z)
                let speed = simd_dot(n, d), gap = plane.w - simd_dot(n, p)
                if abs(speed) < 1e-15 { if gap <= 0 { return nil } } else if speed > 0 { high = min(high, gap / speed) } else { low = max(low, gap / speed) }
            }
            return low < high ? (low, high) : nil
        }
    }
}

extension PhysicsManifold {
    var flipped: PhysicsManifold { .init(normal: -normal, points: points) }
}

/// A convex shape placed relative to some nearby point, which keeps small shapes precise far from the world's origin.
struct PlacedConvex: PhysicsSupport {
    let shape: PhysicsConvexCollider
    let m: simd_double3x3
    var p: SIMD3<Double>

    init(_ shape: PhysicsConvexCollider, _ pose: PhysicsPose, from reference: SIMD3<Double>) {
        self.shape = shape
        let r = simd_double3x3(pose.rotation)
        m = r * shape.basis
        p = (pose.position - reference) + r * shape.origin
    }

    /// Seen from a frame with these axes and origin.
    init(_ placed: PlacedConvex, in axes: simd_double3x3, p: SIMD3<Double>) {
        shape = placed.shape
        m = axes.transpose * placed.m
        self.p = p
    }

    var rounding: Double { shape.rounding }
    var isCurved: Bool { shape.kind == .cylinder }
    var largestFace: Int {
        switch shape.kind {
        case .sphere: 1
        case .capsule: 2
        case .box: 4
        case .cylinder: 16
        case .hull: shape.hull?.largestFace ?? 0
        }
    }

    /// Half the edges of a box around the shape, along its own axes. Nil for hulls.
    var cage: SIMD3<Double>? {
        let r = shape.radius
        switch shape.kind {
        case .box: return shape.half
        case .sphere: return SIMD3(repeating: r)
        case .cylinder: return SIMD3(r, shape.half.y, r)
        case .capsule: return SIMD3(r, shape.half.y + r, r)
        case .hull: return nil
        }
    }

    @inline(__always) func local(_ d: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(simd_dot(m.columns.0, d), simd_dot(m.columns.1, d), simd_dot(m.columns.2, d))
    }

    @inline(__always) func support(_ d: SIMD3<Double>) -> (point: SIMD3<Double>, id: Int32) {
        let h = shape.half
        switch shape.kind {
        case .sphere: return (p, 0)
        case .capsule: return simd_dot(m.columns.1, d) >= 0 ? (p + m.columns.1 * h.y, 1) : (p - m.columns.1 * h.y, 0)
        case .box:
            let l = local(d)
            let x = l.x >= 0, y = l.y >= 0, z = l.z >= 0
            return (p + m.columns.0 * (x ? h.x : -h.x) + m.columns.1 * (y ? h.y : -h.y) + m.columns.2 * (z ? h.z : -h.z),
                    (x ? 1 : 0) | (y ? 2 : 0) | (z ? 4 : 0))
        case .cylinder:
            let l = local(d), across = (l.x * l.x + l.z * l.z).squareRoot()
            let r = across > 1e-12 * abs(l.y) ? shape.radius / across : 0
            let q = r > 0 ? SIMD3(l.x * r, l.y >= 0 ? h.y : -h.y, l.z * r) : SIMD3(shape.radius, l.y >= 0 ? h.y : -h.y, 0)
            return (p + m * q, l.y >= 0 ? 1 : 0)
        case .hull:
            let i = shape.hull.unsafelyUnwrapped.support(local(d))
            return (p + m * shape.hull.unsafelyUnwrapped.vertices[i], Int32(truncatingIfNeeded: i))
        }
    }

    /// Lowest and highest offsets from `p` along each axis.
    var extent: (SIMD3<Double>, SIMD3<Double>) {
        let h = shape.half, r = shape.radius
        switch shape.kind {
        case .sphere: return (SIMD3(repeating: -r), SIMD3(repeating: r))
        case .capsule:
            let e = simd_abs(m.columns.1) * h.y + r
            return (-e, e)
        case .cylinder:
            let a = m.columns.1
            let across = simd_max(SIMD3(repeating: 1) - a * a, .zero).squareRoot()
            let e = simd_abs(a) * h.y + across * r
            return (-e, e)
        case .box:
            let e = simd_abs(m.columns.0) * h.x + simd_abs(m.columns.1) * h.y + simd_abs(m.columns.2) * h.z
            return (-e, e)
        case .hull:
            let hull = shape.hull.unsafelyUnwrapped, t = m.transpose
            var low = SIMD3<Double>.zero, high = SIMD3<Double>.zero
            for k in 0..<3 {
                high[k] = simd_dot(hull.vertices[hull.support(t[k])], t[k])
                low[k] = simd_dot(hull.vertices[hull.support(-t[k])], t[k])
            }
            return (low, high)
        }
    }

    func face(along d: SIMD3<Double>, _ frame: PhysicsContactFrame, _ out: UnsafeMutablePointer<PhysicsClipVertex>)
        -> (count: Int, normal: SIMD3<Double>) {
        let l = local(d), h = shape.half
        switch shape.kind {
        case .sphere: return (0, d)
        case .capsule:
            out[0] = frame.vertex(p - m.columns.1 * h.y, 0)
            out[1] = frame.vertex(p + m.columns.1 * h.y, 1)
            return (2, d)
        case .box:
            let a = simd_abs(l)
            let k = a.x >= a.y ? (a.x >= a.z ? 0 : 2) : (a.y >= a.z ? 1 : 2)
            let positive = l[k] >= 0, i = (k + 1) % 3, j = (k + 2) % 3
            let normal = positive ? m[k] : -m[k]
            let middle = p + normal * h[k], x = m[i] * h[i], y = m[j] * h[j]
            let base: UInt32 = positive ? 1 << UInt32(k) : 0, bi = UInt32(1) << UInt32(i), bj = UInt32(1) << UInt32(j)
            out[0] = frame.vertex(middle - x - y, base)
            out[2] = frame.vertex(middle + x + y, base | bi | bj)
            let right = frame.vertex(middle + x - y, base | bi), left = frame.vertex(middle - x + y, base | bj)
            (out[1], out[3]) = positive ? (right, left) : (left, right)
            return (4, normal)
        case .cylinder:
            let across = (l.x * l.x + l.z * l.z).squareRoot(), up = l.y >= 0
            if abs(l.y) >= across {
                for k in 0..<16 {
                    let c = Self.circle[up ? 15 - k : k]
                    out[k] = frame.vertex(p + m * SIMD3(c.x * shape.radius, up ? h.y : -h.y, c.y * shape.radius), UInt32(up ? 31 - k : k))
                }
                return (16, up ? m.columns.1 : -m.columns.1)
            }
            let side = SIMD3(l.x / across, 0, l.z / across), q = p + m * (side * shape.radius)
            out[0] = frame.vertex(q - m.columns.1 * h.y, 40)
            out[1] = frame.vertex(q + m.columns.1 * h.y, 41)
            return (2, m * side)
        case .hull:
            let hull = shape.hull.unsafelyUnwrapped
            let f = hull.face(along: l), start = Int(hull.starts[f]), count = Int(hull.starts[f + 1]) - start
            for k in 0..<count {
                let v = Int(hull.loops[start + k])
                out[k] = frame.vertex(p + m * hull.vertices[v], UInt32(v))
            }
            return (count, m * SIMD3(hull.planes[f].x, hull.planes[f].y, hull.planes[f].z))
        }
    }

    /// Clockwise from above, which is counterclockwise seen from below.
    private static let circle: [SIMD2<Double>] = (0..<16).map { SIMD2(cos(Double($0) * .pi / 8), sin(Double($0) * .pi / 8)) }

    /// The surface point nearest to the origin, relative to the origin. Exact outside and inside.
    func closestToOrigin(limit: Double) -> (point: SIMD3<Double>, normal: SIMD3<Double>, distance: Double)? {
        let x = -local(p), h = shape.half
        var q: SIMD3<Double>, n: SIMD3<Double>, distance: Double
        func away(_ from: SIMD3<Double>, _ otherwise: SIMD3<Double>) -> (SIMD3<Double>, Double) {
            let d = x - from, l = simd_length(d)
            return l > 1e-12 * (shape.reach + l) ? (d / l, l) : (otherwise, 0)
        }
        switch shape.kind {
        case .sphere, .capsule:
            let core = SIMD3(0, min(max(x.y, -h.y), h.y), 0)
            let (d, l) = away(core, shape.kind == .sphere ? [0, 1, 0] : [1, 0, 0])
            n = d
            q = core + n * shape.radius
            distance = l - shape.radius
        case .box:
            let c = simd_clamp(x, -h, h)
            let (d, l) = away(c, .zero)
            if l > 0 { (q, n, distance) = (c, d, l) } else {
                let gaps = h - simd_abs(x)
                let k = gaps.x <= gaps.y ? (gaps.x <= gaps.z ? 0 : 2) : (gaps.y <= gaps.z ? 1 : 2)
                n = .zero
                n[k] = x[k] < 0 ? -1 : 1
                q = x
                q[k] = n[k] * h[k]
                distance = -max(gaps[k], 0)
            }
        case .cylinder:
            let across = (x.x * x.x + x.z * x.z).squareRoot()
            let side = across > 1e-12 * shape.reach ? SIMD3(x.x / across, 0, x.z / across) : SIMD3(1, 0, 0)
            let c = side * min(across, shape.radius) + SIMD3(0, min(max(x.y, -h.y), h.y), 0)
            let (d, l) = away(c, .zero)
            if l > 0 { (q, n, distance) = (c, d, l) } else {
                let up = h.y - abs(x.y), out = shape.radius - across
                if up <= out {
                    n = [0, x.y < 0 ? -1 : 1, 0]
                    q = [x.x, n.y * h.y, x.z]
                    distance = -max(up, 0)
                } else {
                    n = side
                    q = side * shape.radius + SIMD3(0, x.y, 0)
                    distance = -max(out, 0)
                }
            }
        case .hull:
            let hull = shape.hull.unsafelyUnwrapped
            let (f, d) = hull.plane(at: x)
            if d > limit { return nil }
            n = SIMD3(hull.planes[f].x, hull.planes[f].y, hull.planes[f].z)
            q = x - n * d
            distance = d
            if d > 0, !hull.containsInFace(f, q) {
                let result = withUnsafeTemporaryAllocation(of: PhysicsSimplexPoint.self, capacity: 4) { s in
                    PhysicsGJK.distance(self, PhysicsPointSupport(point: .zero), guess: p, size: shape.reach, limit: limit, s.baseAddress!)
                }
                switch result {
                case .apart: return nil
                case .near(let normal, let distance, let a, _): return (a, normal, distance)
                case .overlap: break
                }
            }
        }
        if distance > limit { return nil }
        return (p + m * q, m * n, distance)
    }
}

/// Moving spheres against convex shapes.
enum PhysicsCast {
    /// Each step moves to the plane that touches the shape at its closest point, which a convex shape never crosses.
    /// `measure` gives distance and outward normal at a fraction of the motion.
    @inline(__always)
    static func advance(motion: SIMD3<Double>, radius: Double, size: Double, _ measure: (Double) -> (Double, SIMD3<Double>))
        -> (fraction: Double, normal: SIMD3<Double>)? {
        let length = simd_length(motion), tolerance = 1e-9 * size + 1e-12 * length
        var t = 0.0, normal = SIMD3<Double>.zero, gap = Double.infinity
        for step in 0..<64 {
            let (distance, n) = measure(t)
            gap = distance - radius
            // The direction from a point on the surface is noise, so the last good one stays.
            if step == 0 || distance > tolerance { normal = n }
            let speed = -simd_dot(motion, normal)
            // Sliding along a surface is not a hit.
            if speed <= 1e-9 * length { return nil }
            if gap <= tolerance { return (t, normal) }
            t += gap / speed
            if t > 1 { return nil }
        }
        return gap < 1e-4 * size ? (t, normal) : nil
    }
}
