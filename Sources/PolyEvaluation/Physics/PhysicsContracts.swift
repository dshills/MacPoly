import Foundation
import PolyCore
import simd

// What the parts of the physics engine expect of each other. Distances are metres, angles radians, masses kilograms.

/// Places a body in the world. The origin is its centre of mass and scale is already part of the shape.
struct PhysicsPose: Hashable, Sendable {
    var position: SIMD3<Double> = .zero
    var rotation: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)

    func point(_ local: SIMD3<Double>) -> SIMD3<Double> { position + rotation.act(local) }
    func local(_ point: SIMD3<Double>) -> SIMD3<Double> { rotation.inverse.act(point - position) }
}

struct PhysicsBounds: Hashable, Sendable {
    var lower: SIMD3<Double>
    var upper: SIMD3<Double>

    func overlaps(_ other: Self) -> Bool { all(lower .<= other.upper) && all(other.lower .<= upper) }
    func union(_ other: Self) -> Self { .init(lower: simd_min(lower, other.lower), upper: simd_max(upper, other.upper)) }
    func expanded(by margin: Double) -> Self { .init(lower: lower - margin, upper: upper + margin) }
}

struct PhysicsContactPoint: Hashable, Sendable {
    /// World space, halfway between the two surfaces.
    var position: SIMD3<Double>
    /// Positive when the shapes overlap, negative for a gap inside the margin.
    var depth: Double
    /// The same touching features give the same value from step to step, so that the solver can reuse its impulses.
    var feature: UInt64
}

/// Up to four points that share a normal. Concave shapes give several manifolds.
struct PhysicsManifold: Hashable, Sendable {
    /// Unit length, from the first shape toward the second.
    var normal: SIMD3<Double>
    var points: [PhysicsContactPoint]
}

struct PhysicsSurfacePoint: Hashable, Sendable {
    var position: SIMD3<Double>
    /// Outward, unit length.
    var normal: SIMD3<Double>
    /// Negative inside. Open surfaces are never negative.
    var distance: Double
}

/// An immutable collision shape about its centre of mass. The collision part provides the implementations.
protocol PhysicsCollider: Sendable {
    /// From the object's origin to the centre of mass, in the object's rotated frame with its scale applied.
    var center: SIMD3<Double> { get }
    var volume: Double { get }
    /// Inertia tensor of a uniform solid of this shape divided by its mass.
    var inertiaPerMass: simd_double3x3 { get }
    /// Exact triangles or an endless plane. These never move because something hit them.
    var isSurface: Bool { get }
    func bounds(_ pose: PhysicsPose) -> PhysicsBounds
    /// Contacts closer than `margin`. The order of the two shapes only flips the normal.
    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold]
    /// The closest surface point no further than `limit` from a world point. Nil when there is none.
    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint?
    /// First hit of a sphere of `radius` that moves by `motion`. The fraction runs from 0 to 1.
    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)?
}

/// A solid that takes part in a run, with its collision shape ready.
struct PhysicsBody: Sendable {
    var object: ObjectID?
    var collider: any PhysicsCollider
    /// Zero for bodies that nothing can push.
    var inverseMass: Double
    var friction: Double
    var bounce: Double
    var linearDamping: Double
    var angularDamping: Double
    var groups: UInt32
    var startsAsleep: Bool
}

struct PhysicsBodyState: Hashable, Sendable {
    var pose: PhysicsPose
    var velocity: SIMD3<Double> = .zero
    var angularVelocity: SIMD3<Double> = .zero
    var isAsleep = false
}
