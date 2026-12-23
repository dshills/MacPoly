import Foundation
import PolyCore
import simd

// A stand-in for the cloth solver, which is built on another branch. Points fall and stop on obstacles, and nothing else.
// Delete this file when that branch comes in.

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
