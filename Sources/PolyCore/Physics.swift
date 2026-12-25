import Foundation
import simd

// Authored physics. Nothing here moves an object by itself: PolyEvaluation solves it and stores the
// result as ordinary keys (rigid bodies) and as `MeshMotion` (cloth and soft bodies).

/// How one mesh object takes part in the physics of its scene.
public struct ObjectPhysics: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Falls, collides and is moved by joints.
        case rigid
        /// Pushes others and is never pushed. Follows its own keys, constraints and parents.
        case obstacle
        case cloth
        /// Keeps its volume. Needs a closed mesh.
        case soft
    }

    public enum Shape: String, Codable, CaseIterable, Sendable {
        /// A hull for bodies that move, the exact surface for obstacles.
        case automatic
        case box, sphere
        /// Along the longest side of the local bounds.
        case capsule, cylinder
        case hull
        /// Exact triangles. Obstacles only.
        case mesh
        /// The shapes authored in the object's Game Asset section, joined into one body.
        case gameAsset
    }

    public var kind: Kind
    public var isEnabled: Bool
    public var shape: Shape
    /// Kilograms. Ignored for obstacles. For cloth and soft bodies the mass of the whole object.
    public var mass: Double
    public var friction: Double
    public var bounce: Double
    /// Fraction of velocity lost per second.
    public var linearDamping: Double
    public var angularDamping: Double
    /// World space, metres per second and radians per second, at the moment of release.
    public var velocity: SIMD3<Double>
    public var angularVelocity: SIMD3<Double>
    /// Stays still until something touches it.
    public var startsAsleep: Bool
    /// Follows its keys until this frame, then falls with the velocity it has. Nil releases at the first frame.
    public var releaseFrame: Int?
    /// Two objects collide when they share a bit.
    public var collisionGroups: UInt32
    /// Cloth and soft bodies.
    public var fabric: PhysicsFabric

    public init(kind: Kind = .rigid, isEnabled: Bool = true, shape: Shape = .automatic, mass: Double = 1,
                friction: Double = 0.5, bounce: Double = 0.1, linearDamping: Double = 0.02, angularDamping: Double = 0.05,
                velocity: SIMD3<Double> = .zero, angularVelocity: SIMD3<Double> = .zero, startsAsleep: Bool = false,
                releaseFrame: Int? = nil, collisionGroups: UInt32 = 1, fabric: PhysicsFabric = .init()) {
        self.kind = kind
        self.isEnabled = isEnabled
        self.shape = shape
        self.mass = mass
        self.friction = friction
        self.bounce = bounce
        self.linearDamping = linearDamping
        self.angularDamping = angularDamping
        self.velocity = velocity
        self.angularVelocity = angularVelocity
        self.startsAsleep = startsAsleep
        self.releaseFrame = releaseFrame
        self.collisionGroups = collisionGroups
        self.fabric = fabric
    }

    public static let massRange = 1e-4...1e9

    public var isDeformable: Bool { kind == .cloth || kind == .soft }

    func validate(owner: ObjectID, in snapshot: DocumentSnapshot) throws {
        guard let object = snapshot.objects[owner] else { throw PolyCoreError.objectNotFound(owner) }
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("‘\(object.name)’: " + message) }
        guard object.kind.meshData != nil else { throw fail("Physics needs a mesh object.") }
        try validateValues(fail)
        guard shape != .gameAsset || object.gameAsset?.collisions.isEmpty == false else {
            throw fail("Add collision shapes in Game Asset first, or choose another shape.")
        }
    }

    /// Everything that does not depend on the object it belongs to.
    func validateValues(_ fail: (String) -> PolyCoreError) throws {
        guard Self.massRange.contains(mass) else { throw fail("Mass must be from 0.0001 to 1,000,000,000 kg.") }
        guard (0...10).contains(friction), (0...1).contains(bounce) else {
            throw fail("Friction must be from 0 to 10 and bounce from 0 to 1.")
        }
        guard (0...1).contains(linearDamping), (0...1).contains(angularDamping) else { throw fail("Damping must be from 0 to 1.") }
        guard velocity.isFinite, angularVelocity.isFinite, simd_length(velocity) <= 1e5, simd_length(angularVelocity) <= 1e4 else {
            throw fail("The starting speed is too high.")
        }
        guard kind == .obstacle || shape != .mesh else {
            throw fail("Only obstacles can use the exact surface. Choose Hull for something that moves.")
        }
        if let releaseFrame, !(-1_000_000...1_000_000).contains(releaseFrame) { throw fail("The release frame is out of range.") }
        do { try fabric.validate() } catch { throw fail(error.localizedDescription) }
    }
}

/// Fabric and jelly settings. Stiffnesses run from 0, loose, to 1, as firm as the solver allows.
public struct PhysicsFabric: Codable, Hashable, Sendable {
    public var stretch: Double
    public var shear: Double
    public var bend: Double
    /// Fraction of internal motion lost per second.
    public var damping: Double
    /// Metres kept between the surface and anything it touches.
    public var thickness: Double
    public var selfCollision: Bool
    /// How strongly wind and air catch the surface.
    public var airDrag: Double
    /// Soft bodies only. 1 keeps the starting volume. Above 1 inflates it.
    public var volume: Double
    /// Base mesh vertices that hold their place, or follow `pinTarget`.
    public var pinnedVertexIDs: [UInt64]
    /// Pinned points move with this object. Nil keeps them on the cloth's own animated transform.
    public var pinTarget: ObjectID?

    public init(stretch: Double = 0.95, shear: Double = 0.6, bend: Double = 0.1, damping: Double = 0.1, thickness: Double = 0.01,
                selfCollision: Bool = true, airDrag: Double = 0.2, volume: Double = 1, pinnedVertexIDs: [UInt64] = [],
                pinTarget: ObjectID? = nil) {
        self.stretch = stretch
        self.shear = shear
        self.bend = bend
        self.damping = damping
        self.thickness = thickness
        self.selfCollision = selfCollision
        self.airDrag = airDrag
        self.volume = volume
        self.pinnedVertexIDs = pinnedVertexIDs
        self.pinTarget = pinTarget
    }

    func validate() throws {
        guard [stretch, shear, bend, damping].allSatisfy((0...1).contains) else {
            throw PolyCoreError.invalidOperation("Fabric stiffness and damping must be from 0 to 1.")
        }
        guard (1e-5...10).contains(thickness), (0...10).contains(airDrag), (0.05...20).contains(volume) else {
            throw PolyCoreError.invalidOperation("Check the fabric thickness, air drag and volume.")
        }
        guard pinnedVertexIDs.count <= 500_000, zip(pinnedVertexIDs, pinnedVertexIDs.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw PolyCoreError.invalidOperation("Pinned points must be unique and in ascending order.")
        }
    }

    public enum Preset: String, CaseIterable, Codable, Sendable { case cotton, silk, denim, leather, rubber, jelly }

    /// Keeps pins, thickness and volume.
    public func applying(_ preset: Preset) -> Self {
        var v = self
        switch preset {
        case .cotton: (v.stretch, v.shear, v.bend, v.damping, v.airDrag) = (0.95, 0.6, 0.1, 0.1, 0.2)
        case .silk: (v.stretch, v.shear, v.bend, v.damping, v.airDrag) = (0.92, 0.35, 0.02, 0.05, 0.45)
        case .denim: (v.stretch, v.shear, v.bend, v.damping, v.airDrag) = (0.98, 0.85, 0.4, 0.2, 0.1)
        case .leather: (v.stretch, v.shear, v.bend, v.damping, v.airDrag) = (0.99, 0.95, 0.7, 0.35, 0.05)
        case .rubber: (v.stretch, v.shear, v.bend, v.damping, v.airDrag) = (0.6, 0.6, 0.3, 0.15, 0.05)
        case .jelly: (v.stretch, v.shear, v.bend, v.damping, v.airDrag) = (0.35, 0.35, 0.1, 0.1, 0.02)
        }
        return v
    }
}

/// Holds two bodies together, or one body to a point in the world.
///
/// The frame sits in the first object's local space, so a joint follows its object when that is moved before
/// solving. Its translation includes the object's scale, its rotation does not. The joint axis is the frame's X:
/// hinges turn about it and sliders move along it.
public struct PhysicsJoint: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case fixed, hinge, ball, slider, spring, distance
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var isEnabled: Bool
    public var first: ObjectID
    /// Nil attaches the first object to the world.
    public var second: ObjectID?
    public var position: SIMD3<Double>
    public var rotation: Quatd
    /// Spring and distance joints only: where they hold the second object, in its local space with its scale, or in
    /// the world without a second object. Nil is the second object's centre of mass, or in the world the place that
    /// `position` starts from. The other kinds hold both bodies at `position`.
    public var secondPosition: SIMD3<Double>?
    /// Hinge: radians about the axis. Slider and distance: metres. Ball: the upper value is the cone half angle in
    /// radians. Nil is free, and for a distance joint keeps the starting length.
    public var lowerLimit: Double?
    public var upperLimit: Double?
    /// Hinge: radians per second. Slider: metres per second. Nil has no motor.
    public var motorSpeed: Double?
    /// The most torque (N·m) or force (N) the motor may use.
    public var motorStrength: Double
    /// Spring joints: N/m and N·s/m.
    public var springStiffness: Double
    public var springDamping: Double
    /// Newtons. The joint is gone for the rest of the run once the force on it passes this. Nil never breaks.
    public var breakForce: Double?
    /// Whether the two joined objects still collide with each other.
    public var connectedCollide: Bool

    public init(id: UUID = UUID(), name: String, kind: Kind, isEnabled: Bool = true, first: ObjectID, second: ObjectID? = nil,
                position: SIMD3<Double> = .zero, rotation: Quatd = .identity, secondPosition: SIMD3<Double>? = nil, lowerLimit: Double? = nil, upperLimit: Double? = nil,
                motorSpeed: Double? = nil, motorStrength: Double = 100, springStiffness: Double = 100, springDamping: Double = 5,
                breakForce: Double? = nil, connectedCollide: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
        self.first = first
        self.second = second
        self.position = position
        self.rotation = rotation
        self.secondPosition = secondPosition
        self.lowerLimit = lowerLimit
        self.upperLimit = upperLimit
        self.motorSpeed = motorSpeed
        self.motorStrength = motorStrength
        self.springStiffness = springStiffness
        self.springDamping = springDamping
        self.breakForce = breakForce
        self.connectedCollide = connectedCollide
    }

    func validate(in snapshot: DocumentSnapshot) throws {
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("Joint ‘\(name)’: " + message) }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 160 else {
            throw PolyCoreError.invalidOperation("Give the joint a name of up to 160 characters.")
        }
        guard first != second else { throw fail("Choose two different objects.") }
        for id in [first, second].compactMap({ $0 }) where snapshot.objects[id]?.kind.meshData == nil {
            throw fail("Join existing mesh objects.")
        }
        guard position.isFinite, simd_length(position) <= 1e9, rotation.isFinite, abs(rotation.length - 1) < 1e-6,
              secondPosition.map({ $0.isFinite && simd_length($0) <= 1e9 }) ?? true else {
            throw fail("Its position or direction is not valid.")
        }
        for limit in [lowerLimit, upperLimit].compactMap({ $0 }) where !(limit.isFinite && abs(limit) <= 1e6) {
            throw fail("A limit is out of range.")
        }
        if let lowerLimit, let upperLimit, lowerLimit > upperLimit { throw fail("The lower limit is above the upper limit.") }
        guard secondPosition == nil || kind == .spring || kind == .distance else {
            throw fail("Only springs and distance joints have a second attachment point.")
        }
        switch kind {
        case .hinge:
            guard abs(lowerLimit ?? 0) <= .pi, abs(upperLimit ?? 0) <= .pi else { throw fail("Hinge limits stay within half a turn each way.") }
        case .ball: guard (0...Double.pi).contains(upperLimit ?? 0) else { throw fail("A ball joint swings from 0 to 180 degrees.") }
        case .distance: guard (lowerLimit ?? 0) >= 0, (upperLimit ?? 0) >= 0 else { throw fail("A length cannot be negative.") }
        default: break
        }
        guard abs(motorSpeed ?? 0) <= 1e4, (0...1e12).contains(motorStrength), (0...1e12).contains(springStiffness),
              (0...1e12).contains(springDamping), (1e-6...1e12).contains(breakForce ?? 1) else {
            throw fail("Check the motor, spring and breaking force.")
        }
    }
}

public struct PhysicsWorld: Codable, Hashable, Sendable {
    /// Metres per second squared.
    public var gravity: SIMD3<Double>
    /// The speed of the air, in metres per second.
    public var wind: SIMD3<Double>
    /// Height of an endless floor. Nil has none.
    public var groundHeight: Double?
    /// Frame the solver starts from, with every body at its authored or animated place.
    public var startFrame: Int
    public var endFrame: Int
    public var substeps: Int
    public var iterations: Int
    public var timeScale: Double

    public init(gravity: SIMD3<Double> = [0, -9.81, 0], wind: SIMD3<Double> = .zero, groundHeight: Double? = 0, startFrame: Int = 0,
                endFrame: Int = 119, substeps: Int = 8, iterations: Int = 8, timeScale: Double = 1) {
        self.gravity = gravity
        self.wind = wind
        self.groundHeight = groundHeight
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.substeps = substeps
        self.iterations = iterations
        self.timeScale = timeScale
    }

    public static let maximumFrames = 10_000

    func validate() throws {
        guard gravity.isFinite, wind.isFinite, simd_length(gravity) <= 1e4, simd_length(wind) <= 1e4, abs(groundHeight ?? 0) <= 1e9 else {
            throw PolyCoreError.invalidOperation("Check the gravity, wind and floor height.")
        }
        guard (-1_000_000...1_000_000).contains(startFrame), endFrame > startFrame, endFrame <= 2_000_000, endFrame - startFrame < Self.maximumFrames else {
            throw PolyCoreError.invalidOperation("Choose from 2 to 10,000 physics frames.")
        }
        guard (1...64).contains(substeps), (1...64).contains(iterations), (0.001...100).contains(timeScale) else {
            throw PolyCoreError.invalidOperation("Check the physics steps and time scale.")
        }
    }
}

/// Where the last run was written, so that a new run replaces it and a changed scene can be told apart.
public struct PhysicsResult: Codable, Hashable, Sendable {
    /// The clip that holds the solved keys.
    public var clipID: ClipID
    /// The clip that animated obstacles and bodies before their release. Nil when nothing was animated.
    public var sourceClipID: ClipID?
    /// Digest of everything the solver read. A different digest means the result is out of date.
    public var inputs: String

    public init(clipID: ClipID, sourceClipID: ClipID? = nil, inputs: String) {
        self.clipID = clipID
        self.sourceClipID = sourceClipID
        self.inputs = inputs
    }
}

public struct ScenePhysics: Codable, Hashable, Sendable {
    public var world: PhysicsWorld
    public var joints: [PhysicsJoint]
    public var result: PhysicsResult?

    public init(world: PhysicsWorld = .init(), joints: [PhysicsJoint] = [], result: PhysicsResult? = nil) {
        self.world = world
        self.joints = joints
        self.result = result
    }

    public static let maximumJoints = 10_000

    func validate(in snapshot: DocumentSnapshot) throws {
        try world.validate()
        guard joints.count <= Self.maximumJoints, Set(joints.map(\.id)).count == joints.count else {
            throw PolyCoreError.invalidOperation("Use at most 10,000 joints, each with its own ID.")
        }
        for joint in joints { try joint.validate(in: snapshot) }
        if let result {
            guard snapshot.clips[result.clipID] != nil else { throw PolyCoreError.clipNotFound(result.clipID) }
            guard result.inputs.utf8.count <= 128 else { throw PolyCoreError.invalidOperation("Invalid physics result.") }
        }
    }
}

extension DocumentSnapshot {
    /// The motion that plays on an object with this clip. Other clips show the mesh as authored.
    public func meshMotion(for object: ObjectID, clipID: ClipID?) -> MeshMotion? {
        guard let clipID, physics?.result?.clipID == clipID else { return nil }
        return meshMotions[object]
    }

    public func validatePhysics() throws {
        for (id, object) in objects { try object.physics?.validate(owner: id, in: self) }
        for (id, object) in objects {
            guard let target = object.physics?.fabric.pinTarget else { continue }
            guard target != id, objects[target] != nil else {
                throw PolyCoreError.invalidOperation("‘\(object.name)’: Choose another existing object to hold the pinned points.")
            }
        }
        try physics?.validate(in: self)
        guard meshMotions.isEmpty || physics?.result != nil else { throw PolyCoreError.invalidOperation("Mesh motion has no physics result.") }
        for id in meshMotions.keys where objects[id]?.kind.meshData == nil {
            throw PolyCoreError.invalidOperation("Mesh motion needs a mesh object.")
        }
    }

    public var usesPhysics: Bool { physics != nil || !meshMotions.isEmpty || objects.values.contains { $0.physics != nil } }

    mutating func setPhysicsResult(_ bake: PhysicsBake?) throws {
        let old = physics?.result
        if let bake {
            // Only a clip that physics made may be replaced.
            guard clips[bake.clip.id] == nil || bake.clip.id == old?.clipID else {
                throw PolyCoreError.duplicateIdentifier(bake.clip.id.uuidString)
            }
            guard bake.sourceClipID != bake.clip.id, bake.sourceClipID.map({ clips[$0] != nil }) ?? true else {
                throw PolyCoreError.invalidOperation("The clip that physics started from is missing.")
            }
            for (id, motion) in bake.motions {
                guard let meshID = objects[id]?.kind.meshData?.meshID, let mesh = meshes[meshID], motion.matches(mesh) else {
                    throw PolyCoreError.invalidOperation("The mesh changed while physics was running. Run it again.")
                }
            }
        }
        if let old, old.clipID != bake?.clip.id {
            clips[old.clipID] = nil
            if renderSettings.activeClipID == old.clipID {
                renderSettings.activeClipID = old.sourceClipID.flatMap { clips[$0]?.id }
            }
        }
        meshMotions = bake?.motions ?? [:]
        guard let bake else { physics?.result = nil; return }
        clips[bake.clip.id] = bake.clip
        renderSettings.activeClipID = bake.clip.id
        if physics == nil { physics = ScenePhysics() }
        physics?.result = PhysicsResult(clipID: bake.clip.id, sourceClipID: bake.sourceClipID, inputs: bake.inputs)
    }

    /// Drops references to objects and clips that no longer exist.
    mutating func prunePhysics() {
        guard usesPhysics else { return }
        for (id, object) in objects {
            if let target = object.physics?.fabric.pinTarget, objects[target] == nil { objects[id]?.physics?.fabric.pinTarget = nil }
        }
        physics?.joints.removeAll { joint in objects[joint.first] == nil || joint.second.map { objects[$0] == nil } ?? false }
        if let result = physics?.result {
            if clips[result.clipID] == nil {
                physics?.result = nil
                meshMotions = [:]
            } else if let source = result.sourceClipID, clips[source] == nil { physics?.result?.sourceClipID = nil }
        }
        meshMotions = meshMotions.filter { objects[$0.key]?.kind.meshData != nil }
    }
}
