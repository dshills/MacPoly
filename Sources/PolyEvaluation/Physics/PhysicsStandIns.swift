import Foundation
import PolyCore
import simd

// Stand-ins for the collision shapes, the rigid solver and the cloth solver, which are built on other branches.
// Points fall onto the floor and nothing else. Delete this file when the branches come together.

struct PhysicsSourceMesh: Sendable {
    var points: [SIMD3<Double>]
    var triangles: [SIMD3<Int32>]
}

enum PhysicsColliders {
    static func make(_ shape: ObjectPhysics.Shape, isObstacle: Bool, points: [SIMD3<Double>], triangles: [SIMD3<Int32>],
                     gameAsset: [CollisionShape], scale: SIMD3<Double>, sources: [ObjectID: PhysicsSourceMesh] = [:]) throws -> any PhysicsCollider {
        let low = points.reduce(points[0], simd_min), high = points.reduce(points[0], simd_max)
        return StandInCollider(center: (low + high) / 2, half: (high - low) / 2, height: nil)
    }

    static func ground(height: Double) -> any PhysicsCollider { StandInCollider(center: .zero, half: .zero, height: height) }
}

private struct StandInCollider: PhysicsCollider {
    let center: SIMD3<Double>
    let half: SIMD3<Double>
    let height: Double?

    var volume: Double { half.x * half.y * half.z * 8 }
    var inertiaPerMass: simd_double3x3 { matrix_identity_double3x3 }
    var isSurface: Bool { height != nil }

    func bounds(_ pose: PhysicsPose) -> PhysicsBounds {
        if let height { return .init(lower: [-1e12, -1e12, -1e12], upper: [1e12, height, 1e12]) }
        let m = simd_double3x3(pose.rotation), size = simd_abs(m.columns.0) * half.x + simd_abs(m.columns.1) * half.y + simd_abs(m.columns.2) * half.z
        return .init(lower: pose.position - size, upper: pose.position + size)
    }

    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold] { [] }

    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint? {
        guard let height, abs(point.y - height) <= limit else { return nil }
        return .init(position: [point.x, height, point.z], normal: [0, 1, 0], distance: point.y - height)
    }

    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)? { nil }
}

struct RigidJoint: Sendable {
    var settings: PhysicsJoint
    var first: Int
    var second: Int?
    var frameA: PhysicsPose
    var frameB: PhysicsPose
}

struct RigidWorld: Sendable {
    private var bodies: [PhysicsBody]
    private var targets: [PhysicsPose?]
    private let gravity: SIMD3<Double>
    private let floor: Double?
    private(set) var states: [PhysicsBodyState]
    private(set) var brokenJoints = Set<UUID>()

    init(bodies: [PhysicsBody], states: [PhysicsBodyState], joints: [RigidJoint], gravity: SIMD3<Double>, wind: SIMD3<Double>, iterations: Int) throws {
        self.bodies = bodies
        self.states = states
        self.gravity = gravity
        targets = bodies.map { _ in nil }
        floor = zip(bodies, states).first { $0.0.object == nil }.map { $0.0.collider.bounds($0.1.pose).upper.y }
    }

    mutating func move(_ body: Int, to pose: PhysicsPose) { targets[body] = pose }

    mutating func release(_ body: Int, inverseMass: Double) {
        bodies[body].inverseMass = inverseMass
        targets[body] = nil
    }

    mutating func step(_ dt: Double) throws {
        try Task.checkCancellation()
        for i in bodies.indices {
            if bodies[i].inverseMass == 0 {
                let target = targets[i] ?? states[i].pose
                states[i].velocity = (target.position - states[i].pose.position) / dt
                var turn = target.rotation * states[i].pose.rotation.inverse
                if turn.real < 0 { turn = simd_quatd(vector: -turn.vector) }
                states[i].angularVelocity = turn.angle > 1e-12 ? turn.axis * turn.angle / dt : .zero
                states[i].pose = target
                targets[i] = nil
                continue
            }
            guard !states[i].isAsleep else { continue }
            states[i].velocity += gravity * dt
            states[i].pose.position += states[i].velocity * dt
            let speed = simd_length(states[i].angularVelocity)
            if speed > 0 { states[i].pose.rotation = simd_quatd(angle: speed * dt, axis: states[i].angularVelocity / speed) * states[i].pose.rotation }
            if let floor {
                let depth = floor - bodies[i].collider.bounds(states[i].pose).lower.y
                if depth > 0 { states[i].pose.position.y += depth; states[i].velocity = .zero; states[i].angularVelocity = .zero }
            }
        }
    }
}

struct ClothObstacle: Sendable {
    var collider: any PhysicsCollider
    var start: PhysicsPose
    var end: PhysicsPose
    var friction: Double
    var groups: UInt32
}

struct ClothBody: Sendable {
    private(set) var positions: [SIMD3<Double>]
    private var velocities: [SIMD3<Double>]
    private let pinned: [Int]
    private let thickness: Double

    init(name: String, positions: [SIMD3<Double>], faces: [[Int]], isSoft: Bool, settings: ObjectPhysics, pinned: [Int], iterations: Int) throws {
        self.positions = positions
        self.pinned = pinned
        thickness = settings.fabric.thickness
        velocities = positions.map { _ in .zero }
    }

    mutating func step(_ dt: Double, obstacles: [ClothObstacle], pinTargets: [SIMD3<Double>], gravity: SIMD3<Double>, wind: SIMD3<Double>) throws {
        try Task.checkCancellation()
        for i in positions.indices {
            velocities[i] += gravity * dt
            positions[i] += velocities[i] * dt
            for obstacle in obstacles {
                guard let hit = obstacle.collider.closest(to: positions[i], obstacle.end, limit: 1), hit.distance < thickness else { continue }
                positions[i] += hit.normal * (thickness - hit.distance)
                velocities[i] = .zero
            }
        }
        for (index, target) in zip(pinned, pinTargets) {
            positions[index] = target
            velocities[index] = .zero
        }
    }
}
