import Foundation
import simd
import PolyCore
@testable import PolyEvaluation

/// Exact shapes about their centre for the solver's own tests, apart from the shapes that ship.
enum TestShape: PhysicsCollider {
    case box(SIMD3<Double>)
    case sphere(Double)
    /// Endless, facing up, at the height of its pose.
    case floor

    var center: SIMD3<Double> { .zero }

    var volume: Double {
        switch self {
        case .box(let h): 8 * h.x * h.y * h.z
        case .sphere(let r): 4 / 3 * .pi * r * r * r
        case .floor: 0
        }
    }

    var inertiaPerMass: simd_double3x3 {
        switch self {
        case .box(let h): simd_double3x3(diagonal: SIMD3(h.y * h.y + h.z * h.z, h.x * h.x + h.z * h.z, h.x * h.x + h.y * h.y) / 3)
        case .sphere(let r): simd_double3x3(diagonal: SIMD3(repeating: 0.4 * r * r))
        case .floor: simd_double3x3()
        }
    }

    var isSurface: Bool { if case .floor = self { true } else { false } }

    func bounds(_ pose: PhysicsPose) -> PhysicsBounds {
        switch self {
        case .box(let h):
            let m = simd_double3x3(pose.rotation)
            let e = simd_abs(m[0]) * h.x + simd_abs(m[1]) * h.y + simd_abs(m[2]) * h.z
            return PhysicsBounds(lower: pose.position - e, upper: pose.position + e)
        case .sphere(let r): return PhysicsBounds(lower: pose.position - r, upper: pose.position + r)
        case .floor:
            let big = Double.infinity
            return PhysicsBounds(lower: [-big, -big, -big], upper: [big, pose.position.y, big])
        }
    }

    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold] {
        guard let other = other as? TestShape else { return [] }
        switch (self, other) {
        case (.floor, .floor): return []
        case (.floor, _): return Self.flipped(other.contacts(otherPose, with: self, pose, margin: margin))
        case (.sphere(let r), .floor):
            let gap = pose.position.y - r - otherPose.position.y
            guard gap < margin else { return [] }
            return [.init(normal: [0, -1, 0], points: [.init(position: [pose.position.x, otherPose.position.y + gap / 2, pose.position.z], depth: -gap, feature: 1)])]
        case (.box(let h), .floor):
            let m = simd_double3x3(pose.rotation)
            var points = [PhysicsContactPoint]()
            for i in 0..<8 {
                let c = pose.position + m * (h * SIMD3(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1))
                let gap = c.y - otherPose.position.y
                if gap < margin { points.append(.init(position: [c.x, otherPose.position.y + gap / 2, c.z], depth: -gap, feature: UInt64(i))) }
            }
            return points.isEmpty ? [] : [.init(normal: [0, -1, 0], points: Self.reduced(points, [0, -1, 0]))]
        case (.sphere(let r), .sphere(let s)):
            let d = otherPose.position - pose.position, l = simd_length(d), gap = l - r - s
            guard gap < margin else { return [] }
            let n = l > 1e-12 ? d / l : [0, 1, 0]
            return [.init(normal: n, points: [.init(position: pose.position + n * (r + gap / 2), depth: -gap, feature: 1)])]
        case (.sphere(let r), .box):
            guard let c = other.closest(to: pose.position, otherPose, limit: r + margin) else { return [] }
            let gap = c.distance - r
            return [.init(normal: -c.normal, points: [.init(position: c.position + c.normal * (gap / 2), depth: -gap, feature: 1)])]
        case (.box, .sphere): return Self.flipped(other.contacts(otherPose, with: self, pose, margin: margin))
        case (.box(let ha), .box(let hb)): return Self.boxes(pose, ha, otherPose, hb, margin)
        }
    }

    private static func flipped(_ list: [PhysicsManifold]) -> [PhysicsManifold] { list.map { .init(normal: -$0.normal, points: $0.points) } }

    private static func reduced(_ points: [PhysicsContactPoint], _ n: SIMD3<Double>) -> [PhysicsContactPoint] {
        guard points.count > 4 else { return points }
        var rest = points, kept = [PhysicsContactPoint]()
        func take(_ score: (PhysicsContactPoint) -> Double) {
            guard let best = rest.indices.max(by: { score(rest[$0]) < score(rest[$1]) }) else { return }
            kept.append(rest.remove(at: best))
        }
        take { $0.depth }
        let a = kept[0].position
        take { simd_distance_squared($0.position, a) }
        let b = kept[1].position
        take { simd_dot(simd_cross(b - a, $0.position - a), n) }
        take { -simd_dot(simd_cross(b - a, $0.position - a), n) }
        return kept
    }

    private static func boxes(_ pa: PhysicsPose, _ ha: SIMD3<Double>, _ pb: PhysicsPose, _ hb: SIMD3<Double>, _ margin: Double) -> [PhysicsManifold] {
        let a = simd_double3x3(pa.rotation), b = simd_double3x3(pb.rotation), d = pb.position - pa.position
        func reach(_ m: simd_double3x3, _ h: SIMD3<Double>, _ n: SIMD3<Double>) -> Double {
            abs(simd_dot(m[0], n)) * h.x + abs(simd_dot(m[1], n)) * h.y + abs(simd_dot(m[2], n)) * h.z
        }
        var best = -Double.infinity, normal = SIMD3<Double>.zero, kind = 0
        for k in 0..<15 {
            var n = k < 3 ? a[k] : k < 6 ? b[k - 3] : simd_cross(a[(k - 6) / 3], b[(k - 6) % 3])
            let l = simd_length(n)
            if l < 1e-6 { continue }
            n /= l
            if simd_dot(n, d) < 0 { n = -n }
            let gap = simd_dot(n, d) - reach(a, ha, n) - reach(b, hb, n)
            if gap >= margin { return [] }
            // Faces win nearly equal edges, and the first box wins nearly equal faces, so the choice does not flicker.
            if gap > best + (k < 6 ? 1e-5 : 1e-4) { (best, normal, kind) = (gap, n, k) }
        }
        func support(_ m: simd_double3x3, _ h: SIMD3<Double>, _ p: SIMD3<Double>, _ n: SIMD3<Double>) -> SIMD3<Double> {
            var r = p
            for k in 0..<3 { r += m[k] * (simd_dot(m[k], n) >= 0 ? h[k] : -h[k]) }
            return r
        }
        if kind >= 6 {
            let i = (kind - 6) / 3, j = (kind - 6) % 3
            let p = support(a, ha, pa.position, normal), q = support(b, hb, pb.position, -normal)
            // Closest points of the two edge lines.
            let r = p - q, u = a[i], v = b[j], c = simd_dot(u, v), e = 1 - c * c
            let s = (c * simd_dot(v, r) - simd_dot(u, r)) / e, t = (simd_dot(v, r) - c * simd_dot(u, r)) / e
            return [.init(normal: normal, points: [.init(position: (p + u * s + q + v * t) / 2, depth: -best, feature: UInt64(100 + kind))])]
        }
        let isA = kind < 3
        let (rm, rh, rp, im, ih, ip) = isA ? (a, ha, pa.position, b, hb, pb.position) : (b, hb, pb.position, a, ha, pa.position)
        let n = isA ? normal : -normal, axis = kind % 3
        var face = 0
        for k in 1..<3 where abs(simd_dot(im[k], n)) > abs(simd_dot(im[face], n)) { face = k }
        let center = ip - im[face] * (simd_dot(im[face], n) > 0 ? ih[face] : -ih[face])
        let u = im[(face + 1) % 3] * ih[(face + 1) % 3], v = im[(face + 2) % 3] * ih[(face + 2) % 3]
        var polygon: [(SIMD3<Double>, UInt64)] = [(center + u + v, 1), (center - u + v, 2), (center - u - v, 3), (center + u - v, 4)]
        for k in 0..<3 where k != axis {
            for side in [1.0, -1.0] {
                let m = rm[k] * side, limit = simd_dot(m, rp) + rh[k]
                var next = [(SIMD3<Double>, UInt64)]()
                for i in polygon.indices {
                    let (p, f) = polygon[i], (q, g) = polygon[(i + 1) % polygon.count]
                    let x = simd_dot(m, p) - limit, y = simd_dot(m, q) - limit
                    if x <= 0 { next.append((p, f)) }
                    if x * y < 0 { next.append((p + (q - p) * (x / (x - y)), f &* 31 &+ g &* 7 &+ UInt64(k * 2) &+ (side > 0 ? 1 : 0) &+ 1000)) }
                }
                polygon = next
            }
        }
        let top = simd_dot(n, rp) + rh[axis]
        var points = [PhysicsContactPoint]()
        for (p, f) in polygon {
            let gap = simd_dot(n, p) - top
            if gap < margin { points.append(.init(position: p - n * (gap / 2), depth: -gap, feature: f &* 16 &+ UInt64(kind))) }
        }
        if points.isEmpty {
            let p = support(im, ih, ip, -n)
            points = [.init(position: p - n * (best / 2), depth: -best, feature: 99)]
        }
        return [.init(normal: normal, points: reduced(points, normal))]
    }

    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint? {
        let result: PhysicsSurfacePoint
        switch self {
        case .floor: result = .init(position: [point.x, pose.position.y, point.z], normal: [0, 1, 0], distance: point.y - pose.position.y)
        case .sphere(let r):
            let d = point - pose.position, l = simd_length(d), n = l > 1e-12 ? d / l : [0, 1, 0]
            result = .init(position: pose.position + n * r, normal: n, distance: l - r)
        case .box(let h):
            let p = pose.local(point), c = simd_clamp(p, -h, h), l = simd_distance(p, c)
            if l > 1e-12 {
                result = .init(position: pose.point(c), normal: pose.rotation.act((p - c) / l), distance: l)
            } else {
                let room = h - simd_abs(p)
                let k = room.x <= room.y && room.x <= room.z ? 0 : room.y <= room.z ? 1 : 2
                var n = SIMD3<Double>.zero, q = p
                n[k] = p[k] < 0 ? -1 : 1
                q[k] = n[k] * h[k]
                result = .init(position: pose.point(q), normal: pose.rotation.act(n), distance: -room[k])
            }
        }
        return result.distance <= limit ? result : nil
    }

    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)? {
        let length = simd_length(motion)
        var t = 0.0
        for _ in 0..<200 {
            guard let hit = closest(to: start + motion * t, pose, limit: .infinity) else { return nil }
            if hit.distance <= radius + 1e-9 { return (t, hit.normal) }
            guard length > 0 else { return nil }
            t += max((hit.distance - radius) / length, 1e-9)
            if t > 1 { return nil }
        }
        return (min(t, 1), [0, 1, 0])
    }
}

extension PhysicsBody {
    static func test(_ shape: TestShape, mass: Double = 1, friction: Double = 0.5, bounce: Double = 0, damping: Double = 0,
                     groups: UInt32 = 1, asleep: Bool = false) -> PhysicsBody {
        PhysicsBody(object: nil, collider: shape, inverseMass: mass > 0 ? 1 / mass : 0, friction: friction, bounce: bounce,
                    linearDamping: damping, angularDamping: damping, groups: groups, startsAsleep: asleep)
    }
}

extension PhysicsBodyState {
    static func at(_ x: Double, _ y: Double, _ z: Double = 0, turn: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1),
                   velocity: SIMD3<Double> = .zero, spin: SIMD3<Double> = .zero) -> PhysicsBodyState {
        PhysicsBodyState(pose: .init(position: [x, y, z], rotation: turn), velocity: velocity, angularVelocity: spin)
    }
}

extension RigidWorld {
    static let earth = SIMD3<Double>(0, -9.81, 0)

    static func test(_ parts: [(PhysicsBody, PhysicsBodyState)], joints: [RigidJoint] = [], gravity: SIMD3<Double> = earth,
                     wind: SIMD3<Double> = .zero, iterations: Int = 8) throws -> RigidWorld {
        try RigidWorld(bodies: parts.map(\.0), states: parts.map(\.1), joints: joints, gravity: gravity, wind: wind, iterations: iterations)
    }

    /// 24 frames a second with 8 steps, as the document's default.
    mutating func run(seconds: Double, dt: Double = 1.0 / 192, _ each: (inout RigidWorld, Double) -> Void = { _, _ in }) throws {
        for index in 1...max(Int((seconds / dt).rounded()), 1) {
            try step(dt)
            each(&self, Double(index) * dt)
        }
    }

    /// Kinetic energy and energy of height.
    var energy: Double {
        var sum = 0.0
        for (index, state) in states.enumerated() where bodies[index].inverseMass > 0 {
            let mass = 1 / bodies[index].inverseMass
            let r = simd_double3x3(state.pose.rotation), inertia = r * bodies[index].collider.inertiaPerMass * r.transpose
            sum += mass * (0.5 * simd_length_squared(state.velocity) + 0.5 * simd_dot(state.angularVelocity, inertia * state.angularVelocity)
                - simd_dot(gravity, state.pose.position))
        }
        return sum
    }
}
