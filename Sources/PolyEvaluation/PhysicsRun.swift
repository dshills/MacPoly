import Foundation
import PolyCore
import PolyGeometry
import simd

/// Something that stops physics from running, or that an artist should know first.
public struct PhysicsProblem: Hashable, Sendable {
    public var objectID: ObjectID?
    public var message: String
    /// A warning lets the run go ahead.
    public var isWarning: Bool

    public init(objectID: ObjectID? = nil, message: String, isWarning: Bool = false) {
        self.objectID = objectID
        self.message = message
        self.isWarning = isWarning
    }
}

/// Turns the physics settings of a document into keys and mesh motion.
public enum PhysicsRun {
    public enum Status: Hashable, Sendable {
        /// No enabled object can move.
        case empty
        case neverRun
        case current
        /// Something the run depends on has changed.
        case outOfDate
    }

    /// Cheap enough to call when the document changes, on a background thread.
    public static func status(of snapshot: DocumentSnapshot) -> Status {
        let result = snapshot.physics?.result
        let setup = PhysicsSetup(snapshot, sourceClipID: result?.sourceClipID)
        guard !setup.isEmpty else { return .empty }
        guard let result else { return .neverRun }
        return (try? setup.digest()) == result.inputs ? .current : .outOfDate
    }

    public static func problems(in snapshot: DocumentSnapshot) -> [PhysicsProblem] {
        PhysicsSetup(snapshot, sourceClipID: PhysicsSetup.sourceClipID(nil, in: snapshot)).problems()
    }

    /// Solves every frame. Runs synchronously, stops when its task is cancelled and never changes the document:
    /// commit the result with `DocumentCommand.setPhysicsResult`. `sourceClipID` animates obstacles and bodies before
    /// their release. Nil uses the clip the last run started from, or the active clip.
    /// - Parameter progress: From 0 to 1, on the calling thread.
    public static func bake(_ snapshot: DocumentSnapshot, sourceClipID: ClipID? = nil,
                            progress: (Double) -> Void = { _ in }) throws -> PhysicsBake {
        if let sourceClipID, snapshot.clips[sourceClipID] == nil { throw PolyCoreError.clipNotFound(sourceClipID) }
        let setup = PhysicsSetup(snapshot, sourceClipID: PhysicsSetup.sourceClipID(sourceClipID, in: snapshot))
        guard !setup.isEmpty else { throw SimulationCacheError("Nothing can move yet. Make an object rigid, cloth or soft first.") }
        if let problem = setup.problems().first(where: { !$0.isWarning }) { throw SimulationCacheError(problem.message) }
        try Task.checkCancellation()
        var run = try PhysicsRunner(setup)
        return try run.bake(progress)
    }
}

/// One solid of a run, and how to get from its body back to its object.
struct PhysicsSolid {
    let id: ObjectID
    let settings: ObjectPhysics
    /// Takes the mesh to the frame its body turns with: scale, mirroring and skew.
    let basis: simd_double3x3
    let collider: any PhysicsCollider
    let radius: Double
    /// The object's scale at the first frame.
    let scale: SIMD3<Double>
    /// Follows its keys up to and including this frame. Nil never lets go.
    let heldUntil: Int?

    var isRigid: Bool { settings.kind == .rigid }
    func isHeld(at frame: Int) -> Bool { heldUntil.map { frame <= $0 } ?? true }

    /// A right-handed frame that turns with the object, whatever its scale and mirroring.
    static func rotation(of world: simd_double4x4) -> simd_double3x3? {
        let m = world.upperLeft3x3
        guard let y = m.columns.1.normalized(), let z = (m.columns.2 - y * simd_dot(m.columns.2, y)).normalized() else { return nil }
        return simd_double3x3(columns: (simd_cross(y, z), y, z))
    }

    func pose(_ world: simd_double4x4) -> PhysicsPose {
        let turn = Self.rotation(of: world) ?? matrix_identity_double3x3
        return PhysicsPose(position: world.columns.3.xyz + turn * collider.center, rotation: simd_quatd(turn))
    }

    func world(_ pose: PhysicsPose) -> simd_double4x4 {
        let m = simd_double3x3(pose.rotation) * basis, origin = pose.position - pose.rotation.act(collider.center)
        return simd_double4x4(columns: (SIMD4(m.columns.0, 0), SIMD4(m.columns.1, 0), SIMD4(m.columns.2, 0), SIMD4(origin, 1)))
    }

    /// The object's own transform for a solved pose. `placed` is where the source clip has it, which gives its parent's place.
    func local(_ pose: PhysicsPose, placed world: simd_double4x4, by own: Transform) -> Transform {
        let parent = world * own.matrix.inverse, solved = parent.inverse * self.world(pose)
        let turn = solved.upperLeft3x3 * simd_double3x3(diagonal: 1 / scale)
        // Rounding leaves the axes a little off square.
        let x = simd_normalize(turn.columns.0), y = simd_normalize(turn.columns.1 - x * simd_dot(x, turn.columns.1))
        return Transform(translation: solved.columns.3.xyz, rotation: Quatd(simd_quatd(simd_double3x3(columns: (x, y, simd_cross(x, y))))), scale: own.scale)
    }
}

/// Cloth or a soft body, and what holds its pinned points.
private struct PhysicsDeformable {
    let id: ObjectID
    let mesh: MeshHandle
    /// The authored points, which its keys carry until it is released.
    let rest: [SIMD3<Double>]
    let pinned: [Int]
    let holder: ObjectID
    let heldUntil: Int
    var body: ClothBody
    /// Places of the pinned points relative to `holder`.
    var pins: [SIMD3<Double>]
    var recorder: MeshMotion.Recorder
}

struct PhysicsRunner {
    private let setup: PhysicsSetup
    private let inputs: String
    private var sampler: PhysicsSampler
    private let isAnimated: Bool
    /// Objects that ride on solved bodies. Everything else can be sampled before solving.
    private let carried: Set<ObjectID>
    private let start: PhysicsSampler.Sample
    private(set) var solids = [PhysicsSolid]()
    private(set) var states = [PhysicsBodyState]()
    private(set) var joints = [RigidJoint]()
    private(set) var bodies = [PhysicsBody]()
    private var deformables = [PhysicsDeformable]()

    private static let maximumKeys = 5_000_000

    init(_ setup: PhysicsSetup) throws {
        self.setup = setup
        inputs = try setup.digest()
        let world = setup.world, placing = setup.placing
        sampler = PhysicsSampler(setup.trimmed(to: placing), clipID: setup.source?.id)
        isAnimated = setup.isAnimated(placing)
        carried = setup.carried
        start = try sampler.sample(setup.tick(world.startFrame))
        let frames = world.endFrame - world.startFrame + 1
        guard setup.rigid.count <= Self.maximumKeys / frames else {
            throw SimulationCacheError("This is too much motion to keep. Use fewer frames or fewer rigid objects.")
        }

        let reader = try PhysicsShapeReader(setup), places = try setup.borrowedPlaces()
        for id in setup.solids {
            try Task.checkCancellation()
            let object = setup.object(id), settings = setup.physics(id)
            guard let place = start.worlds[id], let own = start.locals[id], let turn = PhysicsSolid.rotation(of: place) else {
                throw SimulationCacheError("‘\(object.name)’ has no valid place at the first physics frame. Reset its transform.")
            }
            let basis = turn.transpose * place.upperLeft3x3
            let shape = try reader.shape(of: id, scaledBy: basis, name: object.name)
            let assets = settings.shape == .gameAsset ? object.gameAsset?.collisions ?? [] : []
            var sources = [ObjectID: PhysicsSourceMesh]()
            for source in setup.borrowed(by: id) {
                let relative = place.inverse * (places[source] ?? matrix_identity_double4x4)
                guard relative.isFinite else { throw SimulationCacheError("‘\(object.name)’ has no size along one axis. Scale it up, or turn its physics off.") }
                sources[source] = try reader.source(source, in: relative, name: setup.object(source).name)
            }
            let collider: any PhysicsCollider
            do {
                collider = try PhysicsColliders.make(settings.shape, isObstacle: settings.kind == .obstacle, points: shape.points,
                    triangles: shape.triangles, gameAsset: assets, scale: [basis.columns.0.x, basis.columns.1.y, basis.columns.2.z], sources: sources)
            } catch let error as SimulationCacheError {
                throw Self.naming(object.name, error)
            }
            let isFree = settings.kind == .rigid && (settings.releaseFrame ?? Int.min) <= world.startFrame
            let solid = PhysicsSolid(id: id, settings: settings, basis: basis, collider: collider,
                                     radius: shape.points.map { simd_length($0) }.max() ?? 0, scale: own.scale,
                                     heldUntil: settings.kind == .obstacle ? nil : settings.releaseFrame.flatMap { $0 > world.startFrame ? $0 : nil } ?? world.startFrame)
            solids.append(solid)
            bodies.append(PhysicsBody(object: id, collider: collider, inverseMass: isFree ? 1 / settings.mass : 0, friction: settings.friction,
                                      bounce: settings.bounce, linearDamping: settings.linearDamping, angularDamping: settings.angularDamping,
                                      groups: settings.collisionGroups, startsAsleep: isFree && settings.startsAsleep))
            var state = PhysicsBodyState(pose: solid.pose(place), isAsleep: isFree && settings.startsAsleep)
            if isFree { (state.velocity, state.angularVelocity) = (settings.velocity, settings.angularVelocity) }
            states.append(state)
        }
        try addStartingSpeeds()
        for (index, solid) in solids.enumerated() {
            // Something that is held at first has to be fit to move as well.
            var body = bodies[index]
            if solid.isRigid { body.inverseMass = 1 / solid.settings.mass }
            if let problem = RigidWorld.problem(with: body, states[index]) {
                throw SimulationCacheError("‘\(setup.object(solid.id).name)’: " + problem)
            }
        }
        if let height = world.groundHeight {
            bodies.append(PhysicsBody(object: nil, collider: PhysicsColliders.ground(height: height), inverseMass: 0, friction: 0.5, bounce: 0,
                                      linearDamping: 0, angularDamping: 0, groups: .max, startsAsleep: false))
            states.append(PhysicsBodyState(pose: PhysicsPose()))
        }
        let indices = Dictionary(uniqueKeysWithValues: solids.enumerated().map { ($1.id, $0) })
        for joint in setup.joints {
            guard let first = indices[joint.first], joint.second == nil || indices[joint.second!] != nil else { continue }
            joints.append(ends(of: joint, first: first, second: joint.second.flatMap { indices[$0] }))
        }
        for group in setup.bonds {
            for bond in group.bonds {
                guard let a = indices[bond.a], let b = indices[bond.b] else { continue }
                joints.append(hold(a, b, area: bond.area, strength: group.strength))
            }
        }
        for id in setup.deformables { deformables.append(try deformable(id, frameCount: frames)) }
    }

    /// Two pieces of a shattered object.
    private func hold(_ a: Int, _ b: Int, area: Double, strength: Double) -> RigidJoint {
        let middle = (states[a].pose.position + states[b].pose.position) / 2
        func frame(_ index: Int) -> PhysicsPose {
            PhysicsPose(position: states[index].pose.local(middle), rotation: states[index].pose.rotation.inverse)
        }
        return RigidJoint(settings: PhysicsJoint(name: "Bond", kind: .fixed, first: solids[a].id, second: solids[b].id, breakForce: strength * area),
                          first: a, second: b, frameA: frame(a), frameB: frame(b), bond: area)
    }

    /// A body released at the very first frame keeps the speed its keys gave it on the way there.
    private mutating func addStartingSpeeds() throws {
        guard isAnimated, solids.contains(where: { $0.isRigid && $0.settings.releaseFrame == setup.world.startFrame }) else { return }
        let frame = setup.world.startFrame, now = setup.tick(frame), step = max(1, (now - setup.tick(frame - 1)) / Int64(setup.world.substeps))
        let before = try sampler.sample(now - step), dt = TimeClock.ticksToSeconds(step) * setup.world.timeScale
        for (index, solid) in solids.enumerated() where solid.isRigid && solid.settings.releaseFrame == frame {
            guard let world = before.worlds[solid.id] else { continue }
            let old = solid.pose(world), new = states[index].pose
            states[index].velocity += (new.position - old.position) / dt
            states[index].angularVelocity += Self.spin(from: old.rotation, to: new.rotation, in: dt)
        }
    }

    /// A joint frame moves with its first object until the run starts. Where it is then decides both ends.
    private func ends(of joint: PhysicsJoint, first: Int, second: Int?) -> RigidJoint {
        let world = start.worlds[joint.first]!, turn = states[first].pose.rotation
        let place = world * SIMD4(joint.position, 1)
        let anchor = PhysicsPose(position: place.xyz, rotation: turn * simd_quatd(joint.rotation))
        func relative(_ pose: PhysicsPose, to index: Int) -> PhysicsPose {
            let body = states[index].pose
            return PhysicsPose(position: body.local(pose.position), rotation: (body.rotation.inverse * pose.rotation).normalized)
        }
        var other = anchor
        if joint.kind == .spring || joint.kind == .distance {
            // These run between two places. Without a second one they reach for the centre of mass, or start at no length in the world.
            if let point = joint.secondPosition {
                other.position = joint.second.map { (start.worlds[$0]! * SIMD4(point, 1)).xyz } ?? point
            } else if let second {
                other.position = states[second].pose.position
            }
        }
        return RigidJoint(settings: joint, first: first, second: second, frameA: relative(anchor, to: first),
                          frameB: second.map { relative(other, to: $0) } ?? other)
    }

    private mutating func deformable(_ id: ObjectID, frameCount: Int) throws -> PhysicsDeformable {
        try Task.checkCancellation()
        let object = setup.object(id), settings = setup.physics(id), first = setup.world.startFrame
        guard let mesh = object.kind.meshData.flatMap({ setup.snapshot.meshes[$0.meshID] }) else {
            throw SimulationCacheError("‘\(object.name)’ has no mesh. Give it a mesh, or turn its physics off.")
        }
        defer { withExtendedLifetime(mesh) {} }
        var before: (PhysicsSampler.Sample, Double)?
        if isAnimated, settings.releaseFrame == first {
            // Like a rigid body, it keeps the speed that its keys gave it on the way to the first frame.
            let now = setup.tick(first), step = max(1, (now - setup.tick(first - 1)) / Int64(setup.world.substeps))
            before = (try sampler.sample(now - step), TimeClock.ticksToSeconds(step) * setup.world.timeScale)
        }
        var indices = [UInt64: Int](minimumCapacity: mesh.vertexCount)
        for (index, vertex) in mesh.vertices.enumerated() { indices[vertex.id] = index }
        let rest = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        let pinned = settings.fabric.pinnedVertexIDs.compactMap { indices[$0] }.sorted(), holder = settings.fabric.pinTarget ?? id
        // Building it now reports a mesh that cannot be solved before the run starts.
        let (body, pins) = try cloth(id, mesh, rest, pinned: pinned, holder: holder, at: start, before: before)
        return PhysicsDeformable(id: id, mesh: mesh, rest: rest, pinned: pinned, holder: holder, heldUntil: settings.releaseFrame ?? first, body: body, pins: pins,
                                 recorder: try MeshMotion.Recorder(mesh: mesh, frameCount: frameCount))
    }

    /// A cloth as it is let go, with the speed that its keys gave it since the sample `before`, some seconds earlier.
    private func cloth(_ id: ObjectID, _ mesh: MeshHandle, _ rest: [SIMD3<Double>], pinned: [Int], holder: ObjectID, at sample: PhysicsSampler.Sample,
                       before: (sample: PhysicsSampler.Sample, seconds: Double)?) throws -> (ClothBody, [SIMD3<Double>]) {
        defer { withExtendedLifetime(mesh) {} }
        let object = setup.object(id)
        var settings = setup.physics(id)
        guard let place = sample.worlds[id], let turn = PhysicsSolid.rotation(of: place) else {
            throw SimulationCacheError("‘\(object.name)’ has no valid place when it starts to move. Reset its transform.")
        }
        guard let hold = sample.worlds[holder], hold.inverse.isFinite else {
            throw SimulationCacheError("‘\(object.name)’ is pinned to an object that is missing or has no size. Choose another.")
        }
        let points = rest.map { $0.transformed(place) }, corners = mesh.corners
        var indices = [UInt64: Int](minimumCapacity: rest.count)
        for (index, vertex) in mesh.vertices.enumerated() { indices[vertex.id] = index }
        let isMirrored = simd_determinant(place.upperLeft3x3) < 0
        let faces = mesh.faces.map { face -> [Int] in
            let ring = (0..<Int(face.cornerCount)).compactMap { indices[corners[Int(face.cornerStart) + $0].vertexID] }
            return isMirrored ? Array(ring.reversed()) : ring
        }
        if let before, before.seconds > 0, let old = before.sample.worlds[id], let oldTurn = PhysicsSolid.rotation(of: old) {
            // The middle of the surface, which the solver turns it about.
            var area = 0.0, middle = SIMD3<Double>.zero
            for face in faces where face.count > 2 {
                for k in 1..<face.count - 1 {
                    let a = points[face[0]], b = points[face[k]], c = points[face[k + 1]], size = simd_length(simd_cross(b - a, c - a))
                    area += size
                    middle += (a + b + c) / 3 * size
                }
            }
            middle = area > 0 ? middle / area : place.columns.3.xyz
            settings.velocity += (middle - middle.transformed(place.inverse).transformed(old)) / before.seconds
            settings.angularVelocity += Self.spin(from: simd_quatd(oldTurn), to: simd_quatd(turn), in: before.seconds)
        }
        let inverse = hold.inverse
        do {
            let body = try ClothBody(name: object.name, positions: points, faces: faces, isSoft: settings.kind == .soft, settings: settings,
                                     pinned: pinned, iterations: setup.world.iterations)
            return (body, pinned.map { points[$0].transformed(inverse) })
        } catch let error as SimulationCacheError {
            throw Self.naming(object.name, error)
        }
    }

    private static func spin(from old: simd_quatd, to new: simd_quatd, in seconds: Double) -> SIMD3<Double> {
        var turn = new * old.inverse
        if turn.real < 0 { turn = simd_quatd(vector: -turn.vector) }
        return turn.angle > 1e-12 ? turn.axis * turn.angle / seconds : .zero
    }

    /// Moves one cloth by a substep. The solver takes at most about two thirds of a second at once.
    private mutating func drape(_ index: Int, _ dt: Double, from start: PhysicsSampler.Sample, to end: PhysicsSampler.Sample, _ old: [PhysicsPose], _ new: [PhysicsPose],
                                forces: ClothBody.Forces?) throws {
        let holder = deformables[index].holder, world = setup.world
        guard let a = start.worlds[holder], let b = end.worlds[holder] else { return }
        let pieces = max(1, Int((dt / 0.5).rounded(.up)))
        func between(_ i: Int, _ t: Double) -> PhysicsPose {
            t <= 0 ? old[i] : t >= 1 ? new[i] : PhysicsPose(position: simd_mix(old[i].position, new[i].position, .init(repeating: t)),
                                                            rotation: simd_slerp(old[i].rotation, new[i].rotation, t))
        }
        let pins = deformables[index].pins.map { ($0.transformed(a), $0.transformed(b)) }
        for piece in 0..<pieces {
            let from = Double(piece) / Double(pieces), to = Double(piece + 1) / Double(pieces)
            let obstacles = bodies.indices.map {
                ClothObstacle(collider: bodies[$0].collider, start: between($0, from), end: between($0, to), friction: bodies[$0].friction, groups: bodies[$0].groups)
            }
            try deformables[index].body.step(dt / Double(pieces), obstacles: obstacles,
                                             pinTargets: pins.map { piece == pieces - 1 ? $0.1 : simd_mix($0.0, $0.1, .init(repeating: to)) },
                                             gravity: world.gravity, wind: world.wind, forces: forces)
        }
    }

    /// Sweep and prune. Keep the order deterministic even when bounds coincide.
    private mutating func couple(_ active: [Int], _ previous: [[SIMD3<Double>]]) throws {
        // A load can push the middle sheet through a third one in the same substep.
        // Revisit stacks after the other pairs have taken their share of the load.
        let passes = active.count > 2 ? min(3, setup.world.iterations) : 1
        for _ in 0..<passes {
            let boxes = active.map { (index: $0, bounds: deformables[$0].body.sweptBounds(from: previous[$0])) }
                .sorted { $0.bounds.lower.x < $1.bounds.lower.x }
            var overlaps = 0
            for (offset, a) in boxes.enumerated() {
                try Task.checkCancellation()
                for b in boxes.dropFirst(offset + 1) {
                    if b.bounds.lower.x > a.bounds.upper.x { break }
                    guard a.bounds.overlaps(b.bounds) else { continue }
                    overlaps += 1
                    // These are distinct elements. Avoid copying either body's mutable buffers.
                    try deformables.withUnsafeMutableBufferPointer { bodies in
                        let p = bodies.baseAddress!
                        try p[a.index].body.couple(with: &p[b.index].body, from: previous[a.index], otherFrom: previous[b.index])
                    }
                }
            }
            if overlaps < 2 { break }
        }
    }

    // MARK: Solving

    mutating func bake(_ progress: (Double) -> Void) throws -> PhysicsBake {
        let world = setup.world
        progress(0)
        var motions = solids.enumerated().filter { $0.element.isRigid }.map { index, solid in
            (index: index, motion: PhysicsClipWriter.Motion(object: solid.id, radius: solid.radius, ticks: [], translations: [], rotations: []))
        }
        try addEarlierKeys(&motions)
        for i in motions.indices { append(start.locals[solids[motions[i].index].id]!, at: world.startFrame, to: &motions[i].motion) }
        for i in deformables.indices { try record(i, start, isHeld: true) }

        // Without a body that falls there is nothing to solve: obstacles are simply where their keys put them.
        var engine = motions.isEmpty ? nil : try RigidWorld(bodies: bodies, states: states, joints: joints, gravity: world.gravity, wind: world.wind, iterations: world.iterations)
        var last = start, poses = states.map(\.pose), wasMoving = [Bool](repeating: false, count: solids.count), solved = [ObjectID: Transform]()
        let isTimed = isAnimated || !carried.isEmpty, hasFields = !setup.fields.isEmpty
        let scene = hasFields ? setup.trimmed(to: setup.placing) : setup.snapshot
        var fields = hasFields ? ForceSampler(scene, worlds: start.worlds) : nil
        let blowsBodies = fields?.affects(.rigid) ?? false
        for frame in world.startFrame + 1...world.endFrame {
            let from = setup.tick(frame - 1), length = setup.tick(frame) - from
            let dt = TimeClock.ticksToSeconds(length) * world.timeScale / Double(world.substeps)
            var path = [poses], places = [last], now = start, airs = [ForceSampler?]()
            for (index, solid) in solids.enumerated() where solid.isRigid && solid.heldUntil == frame - 1 && bodies[index].inverseMass == 0 {
                engine?.release(index, inverseMass: 1 / solid.settings.mass)
            }
            for step in 1...world.substeps {
                try Task.checkCancellation()
                let tick = from + (length * Int64(step)) / Int64(world.substeps)
                if isTimed { now = try sampler.sample(tick, solved: solved) }
                for (index, solid) in solids.enumerated() where solid.isHeld(at: frame) {
                    var target = isTimed ? now.worlds[solid.id].map(solid.pose) ?? poses[index] : poses[index]
                    if solid.isRigid, solid.heldUntil == frame, step == world.substeps {
                        // Let go with the speed of its keys and its own push. The body gets that speed from its last held step.
                        target.position += solid.settings.velocity * dt
                        let spin = simd_length(solid.settings.angularVelocity) * dt
                        if spin > 0 { target.rotation = simd_quatd(angle: spin, axis: simd_normalize(solid.settings.angularVelocity)) * target.rotation }
                    }
                    let isMoving = target != poses[index]
                    // One more call after it stops tells the solver that its speed is zero.
                    if isMoving || wasMoving[index] { engine?.move(index, to: target) }
                    wasMoving[index] = isMoving
                    if engine == nil { poses[index] = target }
                }
                if hasFields, isTimed { fields = ForceSampler(scene, worlds: now.worlds) }
                if engine != nil {
                    if blowsBodies, let fields {
                        let time = TimeClock.ticksToSeconds(tick)
                        engine!.feel { fields.at($0, time: time, for: .rigid) }
                    }
                    do { try engine!.step(dt) } catch let error as SimulationCacheError {
                        throw naming(engine!.failedBody, error)
                    }
                    poses = engine!.states.map(\.pose)
                    if !carried.isEmpty {
                        for (index, solid) in solids.enumerated() where solid.isRigid && !solid.isHeld(at: frame) {
                            solved[solid.id] = solid.local(poses[index], placed: now.worlds[solid.id]!, by: now.locals[solid.id]!)
                        }
                        now = try sampler.sample(tick, solved: solved)
                    }
                }
                if !deformables.isEmpty { path.append(poses); places.append(now); airs.append(fields) }
            }
            for i in motions.indices {
                let index = motions[i].index, solid = solids[index]
                guard let own = now.locals[solid.id], let placed = now.worlds[solid.id] else { continue }
                // While it is held its keys are exact. The solver runs one step ahead at the moment of release.
                append(solid.isHeld(at: frame) ? own : solid.local(poses[index], placed: placed, by: own), at: frame, to: &motions[i].motion)
            }
            // Step all released fabrics together so each sees the other's actual motion.
            let active = deformables.indices.filter { frame > deformables[$0].heldUntil }
            if !active.isEmpty {
                for step in 0..<world.substeps {
                    let previous = active.count > 1 ? deformables.map { $0.body.positions } : []
                    let time = TimeClock.ticksToSeconds(from + (length * Int64(step + 1)) / Int64(world.substeps))
                    for i in active {
                        let target: ForceField.Target = setup.physics(deformables[i].id).kind == .soft ? .soft : .cloth
                        let air = airs[step].flatMap { $0.affects(target) ? $0 : nil }
                        try drape(i, dt, from: places[step], to: places[step + 1], path[step], path[step + 1],
                                  forces: air.map { air in { air.at($0, time: time, for: target) } })
                    }
                    if active.count > 1 { try couple(active, previous) }
                }
            }
            for i in deformables.indices {
                if frame == deformables[i].heldUntil {
                    let item = deformables[i]
                    (deformables[i].body, deformables[i].pins) = try cloth(item.id, item.mesh, item.rest, pinned: item.pinned, holder: item.holder,
                                                                           at: now, before: (places[world.substeps - 1], dt))
                }
                try record(i, now, isHeld: frame <= deformables[i].heldUntil)
            }
            last = now
            progress(Double(frame - world.startFrame) / Double(world.endFrame - world.startFrame))
        }
        let writer = PhysicsClipWriter(snapshot: setup.snapshot, source: setup.source, world: world, inputs: inputs)
        let clip = writer.clip(motions.map(\.motion))
        var meshMotions = [ObjectID: MeshMotion]()
        for item in deformables { meshMotions[item.id] = try item.recorder.motion(fps: clip.preciseFPS, startFrame: world.startFrame) }
        return PhysicsBake(clip: clip, sourceClipID: setup.source?.id, inputs: inputs, motions: meshMotions)
    }

    /// Keys of the source clip before physics takes over still play.
    private mutating func addEarlierKeys(_ motions: inout [(index: Int, motion: PhysicsClipWriter.Motion)]) throws {
        guard let source = setup.source, source.startFrame < setup.world.startFrame else { return }
        let keyed = source.actionTargets(in: setup.snapshot)
        let moving = motions.indices.filter { i in
            let id = motions[i].motion.object
            return keyed.contains(.objectTranslation(id)) || keyed.contains(.objectRotation(id))
        }
        guard !moving.isEmpty else { return }
        for frame in max(source.startFrame, setup.world.startFrame - PhysicsWorld.maximumFrames)..<setup.world.startFrame {
            try Task.checkCancellation()
            let sample = try sampler.sample(setup.tick(frame))
            for i in moving { if let own = sample.locals[motions[i].motion.object] { append(own, at: frame, to: &motions[i].motion) } }
        }
    }

    private func append(_ transform: Transform, at frame: Int, to motion: inout PhysicsClipWriter.Motion) {
        motion.ticks.append(setup.tick(frame))
        motion.translations.append(transform.translation)
        motion.rotations.append(motion.rotations.last.map { transform.rotation.ensuredSignContinuity(relativeTo: $0) } ?? transform.rotation)
    }

    private mutating func record(_ index: Int, _ sample: PhysicsSampler.Sample, isHeld: Bool) throws {
        guard !isHeld else { return try deformables[index].recorder.append(deformables[index].rest) }
        guard let place = sample.worlds[deformables[index].id] else { return }
        let inverse = place.inverse
        try deformables[index].recorder.append(deformables[index].body.positions.map { $0.transformed(inverse) })
    }

    // MARK: Messages

    private static func naming(_ name: String, _ error: SimulationCacheError) -> SimulationCacheError {
        let text = error.localizedDescription
        return text.contains("‘\(name)’") ? error : SimulationCacheError("‘\(name)’: " + text)
    }

    /// The solver only knows its bodies by number.
    private func naming(_ body: Int?, _ error: SimulationCacheError) -> SimulationCacheError {
        guard let body, solids.indices.contains(body) else { return error }
        let text = error.localizedDescription, prefix = "Physics body \(body + 1): "
        return SimulationCacheError("‘\(setup.object(solids[body].id).name)’: " + (text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text))
    }
}

private extension SIMD4<Double> {
    var xyz: SIMD3<Double> { SIMD3(x, y, z) }
}

private extension Quatd {
    init(_ q: simd_quatd) { self.init(x: q.imag.x, y: q.imag.y, z: q.imag.z, w: q.real) }
}

private extension simd_quatd {
    init(_ q: Quatd) { self.init(ix: q.x, iy: q.y, iz: q.z, r: q.w) }
}
