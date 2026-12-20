import Foundation
import PolyCore
import simd

public enum SolidMode: String, Codable, CaseIterable, Sendable {
    case rigid, cloth, soft, particles, groom
}

public enum SolidShape: String, Codable, CaseIterable, Sendable { case box, sphere }

/// Distances are in metres. A nil second object constrains the first body
/// centre to a sphere around a fixed world anchor.
public struct SolidJoint: Sendable, Codable {
    public var first: ObjectID
    public var second: ObjectID?
    public var anchor: SIMD3<Double>
    public var distance: Double
    public init(first: ObjectID, second: ObjectID? = nil, anchor: SIMD3<Double> = .zero, distance: Double) {
        self.first = first
        self.second = second
        self.anchor = anchor
        self.distance = distance
    }
}

/// Frame n specifies the end of transition n. Missing keys hold the previous
/// position. A new key has no effect on earlier frames.
public struct ColliderKey: Sendable, Codable {
    public var frame: Int
    public var object: ObjectID
    public var translation: SIMD3<Double>
    public init(_ object: ObjectID, frame: Int, translation: SIMD3<Double>) {
        self.object = object
        self.frame = frame
        self.translation = translation
    }
}

public struct SolidSettings: Sendable, Codable {
    public var gravity: SIMD3<Double>
    /// Uniform field acceleration, in metres per second squared.
    public var wind: SIMD3<Double>
    public var groundY: Double?
    /// Fraction of velocity lost per second.
    public var damping: Double
    public var stiffness: Double
    public var iterations: Int
    public var selfCollision: Bool
    public var pinTopFraction: Double
    public var thickness: Double
    public var seed: UInt64
    public var pinnedVertexIDs: [UInt64] = []
    public var joints: [SolidJoint] = []
    public var radialForce: Double = 0
    public var vortexForce: Double = 0
    public var fieldOrigin: SIMD3<Double> = .zero
    public var collisionGroup: UInt32 = .max
    public var angularDamping: Double = 0.05
    public var ejectionSpeed: Double = 0.25

    public init(gravity: SIMD3<Double> = [0,-9.81,0], wind: SIMD3<Double> = .zero, groundY: Double? = 0,
                damping: Double = 0.01, stiffness: Double = 0.92, iterations: Int = 8,
                selfCollision: Bool = true, pinTopFraction: Double = 0.05, thickness: Double = 0.01,
                seed: UInt64 = 0) {
        self.gravity = gravity
        self.wind = wind
        self.groundY = groundY
        self.damping = damping
        self.stiffness = stiffness
        self.iterations = iterations
        self.selfCollision = selfCollision
        self.pinTopFraction = pinTopFraction
        self.thickness = thickness
        self.seed = seed
    }

    func validate() throws {
        guard (1...64).contains(iterations), (0...1).contains(stiffness), (0...1).contains(damping),
              (0...1).contains(angularDamping), (0...1).contains(pinTopFraction), (1e-6...100).contains(thickness),
              (0...1e6).contains(ejectionSpeed), abs(groundY ?? 0) <= 1e9,
              gravity.bounded, wind.bounded, fieldOrigin.bounded, abs(radialForce) <= 1e8, abs(vortexForce) <= 1e8,
              joints.count <= 100_000 else {
            throw SimulationCacheError("Invalid forces, pin fraction, iteration count, contact thickness or damping.")
        }
    }

    func acceleration(at point: SIMD3<Double>) -> SIMD3<Double> {
        if radialForce == 0 && vortexForce == 0 { return gravity + wind }
        let delta = point - fieldOrigin
        let radial = delta * (1 / max(1, simd_length(delta)))
        let tangent = SIMD3<Double>(radial.z, 0, -radial.x)
        return gravity + wind + radial * radialForce + tangent * vortexForce
    }
}

extension SIMD3 where Scalar == Double {
    var bounded: Bool { abs(x) <= 1e12 && abs(y) <= 1e12 && abs(z) <= 1e12 }
    func transformed(_ matrix: simd_double4x4) -> Self {
        let v = matrix * SIMD4<Double>(self, 1)
        return [v.x,v.y,v.z]
    }
}

/// Rigid centres first, followed by particles in stable mesh or strand order.
/// No references to the scene are retained in a checkpoint.
public struct SolidState: Sendable, Codable, Equatable {
    public internal(set) var frame: Int = 0
    public internal(set) var positions: [SIMD3<Double>]
    public internal(set) var velocities: [SIMD3<Double>]
    public internal(set) var rotations: [Quatd]
    public internal(set) var angularVelocities: [SIMD3<Double>]
    public internal(set) var contacts = 0
    public internal(set) var broadPhasePairs = 0
    public internal(set) var maxPinDrift: Double = 0
    public internal(set) var volume: Double = 0
    public internal(set) var kineticEnergy: Double = 0
}

struct RigidShape: Sendable, Codable {
    let object: ObjectID?
    let shape: SolidShape
    let half: SIMD3<Double>
    let centerOffset: SIMD3<Double>
    let invMass: Double
    let restitution: Double
    let friction: Double
    let group: UInt32
    var radius: Double { max(half.x, max(half.y, half.z)) }
}

struct SolidLink: Sendable {
    let first, second: Int
    let rest: Double
    let strength: Double
}

struct SolidAnchor: Sendable {
    let first: Int
    let second: Int?
    let anchor: SIMD3<Double>
    let distance: Double
}
