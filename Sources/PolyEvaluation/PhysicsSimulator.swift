import Foundation
import simd
import PolyCore
import PolyGeometry

// MARK: - V2.0 Deterministic Rigid-Body & Cloth Physics Simulation

public struct RigidBodyConfig: Sendable, Hashable, Codable {
    public var objectID: ObjectID
    public var mass: Double
    public var restitution: Double
    public var friction: Double
    public var initialVelocity: SIMD3<Double>
    public var initialAngularVelocity: SIMD3<Double>
    public var isStatic: Bool
    public var shape: SolidShape? = nil
    public var collisionGroup: UInt32? = nil

    public init(
        objectID: ObjectID,
        mass: Double = 1.0,
        restitution: Double = 0.35,
        friction: Double = 0.55,
        initialVelocity: SIMD3<Double> = .zero,
        initialAngularVelocity: SIMD3<Double> = .zero,
        isStatic: Bool = false
    ) {
        self.objectID = objectID
        self.mass = max(1e-3, mass)
        self.restitution = max(0.0, min(1.0, restitution))
        self.friction = max(0.0, min(1.0, friction))
        self.initialVelocity = initialVelocity
        self.initialAngularVelocity = initialAngularVelocity
        self.isStatic = isStatic
    }
}

public struct RigidBodySimulationOptions: Sendable, Hashable, Codable {
    public var gravity: SIMD3<Double>
    public var groundY: Double?
    public var frameCount: Int
    public var fps: Int
    public var substepsPerFrame: Int
    public var linearDamping: Double
    public var angularDamping: Double
    public var clipName: String

    public init(
        gravity: SIMD3<Double> = SIMD3<Double>(0, -9.81, 0),
        groundY: Double? = 0.0,
        frameCount: Int = 60,
        fps: Int = 24,
        substepsPerFrame: Int = 10,
        linearDamping: Double = 0.02,
        angularDamping: Double = 0.05,
        clipName: String = "PhysicsSim"
    ) {
        self.gravity = gravity
        self.groundY = groundY
        self.frameCount = max(2, min(600, frameCount))
        self.fps = max(1, min(120, fps))
        self.substepsPerFrame = max(1, min(32, substepsPerFrame))
        self.linearDamping = max(0.0, min(0.95, linearDamping))
        self.angularDamping = max(0.0, min(0.95, angularDamping))
        self.clipName = clipName
    }
}

public struct RigidBodyBakeResult: Sendable {
    public let clip: AnimationClip
    public let dynamicObjectCount: Int
    public let totalCollisionContacts: Int
    public var failure: String? = nil
    public let finalPositions: [ObjectID: SIMD3<Double>]
}

public struct ClothSimulationOptions: Sendable, Hashable, Codable {
    public var gravity: SIMD3<Double>
    public var wind: SIMD3<Double>
    public var steps: Int
    public var dt: Double
    public var constraintIterations: Int
    public var stiffness: Double
    public var damping: Double
    public var groundY: Double?
    /// Optional fraction [0, 1] of top-Y vertices to pin automatically (e.g. 0.05 pins top edge).
    public var pinTopFraction: Double
    public var pinnedVertexIDs: Set<UInt64>

    public init(
        gravity: SIMD3<Double> = SIMD3<Double>(0, -9.81, 0),
        wind: SIMD3<Double> = .zero,
        steps: Int = 90,
        dt: Double = 1.0 / 60.0,
        constraintIterations: Int = 8,
        stiffness: Double = 0.92,
        damping: Double = 0.985,
        groundY: Double? = 0.0,
        pinTopFraction: Double = 0.05,
        pinnedVertexIDs: Set<UInt64> = []
    ) {
        self.gravity = gravity
        self.wind = wind
        self.steps = max(1, min(600, steps))
        self.dt = max(1e-4, min(0.05, dt))
        self.constraintIterations = max(1, min(32, constraintIterations))
        self.stiffness = max(0.05, min(1.0, stiffness))
        self.damping = max(0.5, min(1.0, damping))
        self.groundY = groundY
        self.pinTopFraction = max(0.0, min(0.5, pinTopFraction))
        self.pinnedVertexIDs = pinnedVertexIDs
    }
}

public struct ClothSimulationResult: Sendable {
    public let drapedMesh: MeshHandle
    public let pinnedVertexCount: Int
    public let maxDisplacementMeters: Double
    public let meanDisplacementMeters: Double
}

public enum PhysicsSimulator {
    /// Preserve the existing nonthrowing Swift API, including explicit failure
    /// reporting for callers that cannot present a thrown error.
    public static func simulateRigidBodies(
        snapshot: DocumentSnapshot, bodies: [RigidBodyConfig],
        options: RigidBodySimulationOptions = RigidBodySimulationOptions()
    ) -> RigidBodyBakeResult {
        do { return try bakeRigidBodies(snapshot: snapshot, bodies: bodies, options: options) }
        catch {
            let empty = AnimationClip(name: options.clipName, fps: 24, startFrame: 0, endFrame: 1, tracks: [])
            return .init(clip: empty, dynamicObjectCount: 0, totalCollisionContacts: 0,
                         failure: error.localizedDescription, finalPositions: [:])
        }
    }

    public static func bakeRigidBodies(
        snapshot: DocumentSnapshot, bodies: [RigidBodyConfig],
        options: RigidBodySimulationOptions = RigidBodySimulationOptions()
    ) throws -> RigidBodyBakeResult {
        guard (2...600).contains(options.frameCount), (1...120).contains(options.fps),
              (1...32).contains(options.substepsPerFrame), bodies.count <= 1_000_000 / options.frameCount else {
            throw SimulationCacheError("Check frame range, rate, substeps and track count.")
        }
        var settings = SolidSettings(gravity: options.gravity, groundY: options.groundY, damping: options.linearDamping)
        settings.angularDamping = options.angularDamping
        let solver = try SolidSolver(snapshot: snapshot, objectIDs: bodies.map(\.objectID),
                                     mode: .rigid, settings: settings, bodies: bodies)
        var state = solver.initialState()
        var translation = [[Keyframe]](repeating: [], count: bodies.count)
        var rotation = [[Keyframe]](repeating: [], count: bodies.count)
        for frame in 0..<options.frameCount {
            if frame > 0 {
                try solver.step(&state, clock: SimulationClock(frame: frame, fps: Double(options.fps),
                                                              substeps: options.substepsPerFrame))
            }
            let tick = TimeClock.frameToTicks(frame: frame, fps: options.fps)
            for i in bodies.indices where !bodies[i].isStatic {
                let pose = solver.transform(state, index: i)
                translation[i].append(.init(tick: tick, value: .vec3(pose.translation), interpolation: .linear))
                rotation[i].append(.init(tick: tick, value: .quat(pose.rotation), interpolation: .linear))
            }
        }
        var tracks = [AnimationTrack]()
        var final = [ObjectID: SIMD3<Double>]()
        for (i, body) in bodies.enumerated() {
            final[body.objectID] = solver.transform(state, index: i).translation
            if !body.isStatic {
                tracks.append(.init(target: .objectTranslation(body.objectID), keyframes: translation[i]))
                tracks.append(.init(target: .objectRotation(body.objectID), keyframes: rotation[i]))
            }
        }
        let clip = AnimationClip(name: options.clipName, fps: options.fps, startFrame: 0,
                                 endFrame: options.frameCount - 1, tracks: tracks)
        return .init(clip: clip, dynamicObjectCount: tracks.count / 2, totalCollisionContacts: state.contacts,
                     finalPositions: final)
    }

    public static func simulateClothDrape(
        mesh: MeshHandle,
        worldMatrix: simd_double4x4 = matrix_identity_double4x4,
        obstacleSpheres: [(centerWorld: SIMD3<Double>, radius: Double)] = [],
        options: ClothSimulationOptions = ClothSimulationOptions()
    ) throws -> ClothSimulationResult {
        guard (1...600).contains(options.steps), (0.0001...0.05).contains(options.dt),
              (0...1).contains(options.damping), obstacleSpheres.count <= 4096 else {
            throw SimulationCacheError("Invalid cloth steps, damping or obstacle count.")
        }
        var snapshot = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Cloth", collectionID: snapshot.rootCollectionID,
            transform: try Transform.decompose(matrix: worldMatrix), kind: .mesh(.init(meshID: mesh.meshID)))
        snapshot.objects[object.id] = object
        snapshot.meshes[mesh.meshID] = mesh
        var settings = SolidSettings(gravity: options.gravity, wind: options.wind, groundY: options.groundY,
            damping: 1 - pow(options.damping, 1 / options.dt), stiffness: options.stiffness,
            iterations: options.constraintIterations, pinTopFraction: options.pinTopFraction, thickness: 0.004)
        settings.pinnedVertexIDs = options.pinnedVertexIDs.sorted()
        var solver = try SolidSolver(snapshot: snapshot, objectIDs: [object.id], mode: .cloth, settings: settings)
        solver.sphereObstacles = try obstacleSpheres.map { center, radius in
            guard center.bounded && (0...1e9).contains(radius) else { throw SimulationCacheError("Invalid cloth obstacle.") }
            return SIMD4<Double>(center, radius)
        }
        var state = solver.initialState()
        for step in 1...options.steps {
            try solver.step(&state, clock: SimulationClock(frame: step, fps: 1 / options.dt))
        }
        guard case .replaceMesh(_, let draped, _, _) = try solver.commands(for: state).first else {
            throw SimulationCacheError("Could not build the draped mesh.")
        }
        let displacement = zip(state.positions, solver.initial.positions).map { simd_distance($0, $1) }
        return .init(drapedMesh: draped, pinnedVertexCount: solver.pins.filter { $0 }.count,
                     maxDisplacementMeters: displacement.max() ?? 0,
                     meanDisplacementMeters: displacement.reduce(0,+) / Double(displacement.count))
    }
}
