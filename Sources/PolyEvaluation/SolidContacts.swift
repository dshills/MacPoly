import Foundation
import PolyCore
import simd

struct SolidContact {
    /// Unit direction from A toward B. Separate by moving B along normal.
    let normal: SIMD3<Double>
    let depth: Double
}

struct SolidBounds {
    let shape: RigidShape
    let center: SIMD3<Double>
    let basis: simd_double3x3
    let extent: SIMD3<Double>

    init(_ shape: RigidShape, _ state: SolidState, _ index: Int) {
        self.shape = shape
        center = state.positions[index]
        basis = state.rotations[index].toMatrix3x3()
        if shape.shape == .sphere {
            extent = SIMD3(repeating: shape.radius)
        } else {
            let x = simd_abs(basis.columns.0) * shape.half.x
            let y = simd_abs(basis.columns.1) * shape.half.y
            let z = simd_abs(basis.columns.2) * shape.half.z
            extent = x + y + z
        }
    }


    /// Principal moments for a uniform solid. Orientation rotates the impulse
    /// into body coordinates, then carries the angular change back into world space.
    var inertiaPerMass: SIMD3<Double> {
        if shape.shape == .sphere { return SIMD3(repeating: 0.4 * shape.radius * shape.radius) }
        let squared = shape.half * shape.half
        return SIMD3<Double>(squared.y + squared.z, squared.x + squared.z, squared.x + squared.y) / 3
    }

    func inverseInertia(_ torque: SIMD3<Double>) -> SIMD3<Double> {
        guard shape.invMass > 0 else { return .zero }
        let local = basis.transpose * torque
        return basis * ((local * shape.invMass) / inertiaPerMass)
    }

    /// Support point closest to the opposing centre. On a face, choose a
    /// point on the face itself rather than an arbitrary corner.
    func support(toward normal: SIMD3<Double>, near other: SIMD3<Double>) -> SIMD3<Double> {
        if shape.shape == .sphere { return center + normal * shape.radius }
        let axis = basis.transpose * normal
        var point = simd_clamp(basis.transpose * (other - center), -shape.half, shape.half)
        for i in 0..<3 where abs(axis[i]) > 1e-7 {
            point[i] = axis[i] > 0 ? shape.half[i] : -shape.half[i]
        }
        return center + basis * point
    }

    func sphere(_ point: SIMD3<Double>, radius: Double) -> SolidContact? {
        let delta = point - center
        if shape.shape == .sphere {
            let distance = simd_length(delta)
            let depth = shape.radius + radius - distance
            guard depth > 0 else { return nil }
            return .init(normal: distance < 1e-12 ? [0,1,0] : delta / distance, depth: depth)
        }
        let local = basis.transpose * delta
        let offset = local - simd_clamp(local, -shape.half, shape.half)
        let distance = simd_length(offset)
        if distance > 1e-12 {
            guard distance < radius else { return nil }
            return .init(normal: basis * (offset / distance), depth: radius - distance)
        }
        let depths = shape.half - simd_abs(local)
        let axis = (0..<3).min { depths[$0] < depths[$1] }!
        return .init(normal: local[axis] < 0 ? -basis[axis] : basis[axis], depth: radius + depths[axis])
    }

    func contact(_ other: SolidBounds) -> SolidContact? {
        if other.shape.shape == .sphere { return sphere(other.center, radius: other.shape.radius) }
        if shape.shape == .sphere {
            return other.sphere(center, radius: shape.radius).map { .init(normal: -$0.normal, depth: $0.depth) }
        }
        // Separating axis theorem for two oriented boxes. Checking only face
        // normals misses edge-edge separations on non-parallel boxes.
        let delta = other.center - center
        var minimum = Double.infinity
        var normal = SIMD3<Double>.zero
        func project(_ axis: SIMD3<Double>) -> Bool {
            let length = simd_length(axis)
            if length < 1e-10 { return true }
            let n = axis / length
            let rA = simd_dot(shape.half, simd_abs(basis.transpose * n))
            let rB = simd_dot(other.shape.half, simd_abs(other.basis.transpose * n))
            let d = simd_dot(delta, n)
            let depth = rA + rB - abs(d)
            if depth <= 0 { return false }
            if depth < minimum {
                minimum = depth
                normal = d < 0 ? -n : n
            }
            return true
        }
        for i in 0..<3 {
            if !project(basis[i]) || !project(other.basis[i]) { return nil }
            for j in 0..<3 where !project(simd_cross(basis[i], other.basis[j])) { return nil }
        }
        return .init(normal: normal, depth: minimum)
    }
}

extension SolidSolver {
    /// Resolve normal restitution and a Coulomb-limited tangential impulse at
    /// one representative contact. Ground is a stationary infinite-mass body.
    private func respond(_ state: inout SolidState, first i: Int, second j: Int?,
                         normal n: SIMD3<Double>, point: SIMD3<Double>) {
        let a = SolidBounds(shapes[i], state, i)
        let b = j.map { SolidBounds(shapes[$0], state, $0) }
        let ra = point - a.center
        let rb = point - (b?.center ?? point)
        let invMass = a.shape.invMass + (b?.shape.invMass ?? 0)
        func velocity(_ index: Int, _ arm: SIMD3<Double>) -> SIMD3<Double> {
            state.velocities[index] + simd_cross(state.angularVelocities[index], arm)
        }
        func effectiveMass(_ direction: SIMD3<Double>) -> Double {
            let ta = simd_cross(ra, direction)
            let tb = simd_cross(rb, direction)
            let spinA = simd_dot(ta, a.inverseInertia(ta))
            let spinB = b.map { simd_dot(tb, $0.inverseInertia(tb)) } ?? 0
            return 1 / (invMass + spinA + spinB)
        }
        func apply(_ vector: SIMD3<Double>) {
            state.velocities[i] -= vector * a.shape.invMass
            state.angularVelocities[i] -= a.inverseInertia(simd_cross(ra,vector))
            if let j, let b {
                state.velocities[j] += vector * b.shape.invMass
                state.angularVelocities[j] += b.inverseInertia(simd_cross(rb,vector))
            }
        }
        let normalSpeed = simd_dot((j.map { velocity($0, rb) } ?? .zero) - velocity(i, ra), n)
        if normalSpeed >= 0 { return }
        let restitution = normalSpeed < -0.35 ? min(a.shape.restitution, b?.shape.restitution ?? 1) : 0
        let magnitude = -(1 + restitution) * normalSpeed * effectiveMass(n)
        apply(n * magnitude)
        let relative = (j.map { velocity($0, rb) } ?? .zero) - velocity(i, ra)
        let tangent = relative - n * simd_dot(relative,n)
        let speed = simd_length(tangent)
        if speed > 1e-10 {
            let axis = tangent / speed
            let friction = sqrt(a.shape.friction * (b?.shape.friction ?? a.shape.friction))
            apply(-axis * min(friction * magnitude, speed * effectiveMass(axis)))
        }
    }

    func solveRigid(_ state: inout SolidState) throws {
        for _ in 0..<settings.iterations {
            try Task.checkCancellation()
            for joint in anchors {
                let i = joint.first, j = joint.second
                let a = shapes[i].invMass
                let b = j.map { shapes[$0].invMass } ?? 0
                let delta = state.positions[i] - (j.map { state.positions[$0] } ?? joint.anchor)
                let distance = simd_length(delta)
                let n = distance > 1e-12 ? delta / distance : SIMD3<Double>(0,1,0)
                let correction = n * ((distance - joint.distance) / (a + b))
                state.positions[i] -= correction * a
                if let j { state.positions[j] += correction * b }
                let relativeVelocity = state.velocities[i] - (j.map { state.velocities[$0] } ?? .zero)
                let removed = joint.distance > 0 ? n * simd_dot(relativeVelocity, n) : relativeVelocity
                state.velocities[i] -= removed * (a / (a + b))
                if let j { state.velocities[j] += removed * (b / (a + b)) }
            }
            if let ground = settings.groundY {
                for i in shapes.indices where !pins[i] {
                    let bound = SolidBounds(shapes[i], state, i)
                    let floor = ground + bound.extent.y
                    if state.positions[i].y < floor {
                        state.positions[i].y = floor
                        state.contacts += 1
                        let n = SIMD3<Double>(0,-1,0)
                        let corrected = SolidBounds(shapes[i], state, i)
                        let contact = corrected.support(toward: n, near: corrected.center)
                        respond(&state, first: i, second: nil, normal: n, point: contact)
                    }
                }
            }
            if shapes.count < 2 && anchors.isEmpty { return }
            let bounds = shapes.indices.map { SolidBounds(shapes[$0], state, $0) }
            let order = shapes.indices.sorted { i,j in
                let lo = bounds[i].center.x - bounds[i].extent.x
                let hi = bounds[j].center.x - bounds[j].extent.x
                return lo != hi ? lo < hi : i < j
            }
            var changed = false
            var candidates = 0
            for (offset, i) in order.enumerated() {
                let hi = bounds[i].center.x + bounds[i].extent.x
                for j in order[(offset + 1)...] {
                    if bounds[j].center.x - bounds[j].extent.x > hi { break }
                    let a = shapes[i], b = shapes[j]
                    let inv = a.invMass + b.invMass
                    if inv == 0 || a.group & b.group == 0 { continue }
                    let d = simd_abs(bounds[i].center - bounds[j].center)
                    let r = bounds[i].extent + bounds[j].extent
                    if d.y >= r.y || d.z >= r.z { continue }
                    candidates += 1
                    if candidates > 1_000_000 { throw SimulationCacheError("Reduce rigid overlap or separate collision groups.") }
                    state.broadPhasePairs += 1
                    guard let contact = SolidBounds(a, state, i).contact(SolidBounds(b, state, j)) else { continue }
                    changed = true
                    state.contacts += 1
                    let n = contact.normal
                    let correction = n * (contact.depth / inv)
                    state.positions[i] -= correction * a.invMass
                    state.positions[j] += correction * b.invMass
                    let first = SolidBounds(a, state, i)
                    let second = SolidBounds(b, state, j)
                    let pa = first.support(toward: n, near: second.center)
                    let pb = second.support(toward: -n, near: first.center)
                    let point = a.shape == .sphere ? pa : b.shape == .sphere ? pb : (pa + pb) * 0.5
                    respond(&state, first: i, second: j, normal: n, point: point)
                }
            }
            if !changed { return }
        }
    }
}
