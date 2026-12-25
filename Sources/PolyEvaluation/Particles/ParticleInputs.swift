import CryptoKit
import Foundation
import PolyCore
import PolyGeometry
import simd

/// What one emitter reads from a document, and a digest of all of it.
struct ParticleInputs: Sendable {
    let snapshot: DocumentSnapshot
    let id: ObjectID
    let emitter: ParticleEmitter
    let name: String
    let clip: AnimationClip?
    let world: PhysicsWorld
    /// Everything that can be in the way. Solved bodies follow the keys of the clip, like obstacles do.
    private let obstacles: PhysicsSetup
    private let forces: [ObjectID]

    init(_ snapshot: DocumentSnapshot, clipID: ClipID?, emitter id: ObjectID) throws {
        let snapshot = snapshot.inFirstPass()
        guard let object = snapshot.objects[id], let emitter = object.particles, object.kind.meshData != nil else {
            throw SimulationCacheError("This object does not give off particles.")
        }
        self.snapshot = snapshot
        self.id = id
        self.emitter = emitter
        name = object.name
        clip = clipID.flatMap { snapshot.clips[$0] }
        var scene = snapshot
        for (key, object) in snapshot.objects {
            guard var physics = object.physics else { continue }
            if emitter.hit == .ignore || physics.isDeformable || !physics.isEnabled { scene.objects[key]?.physics = nil; continue }
            if physics.kind == .rigid, physics.shape == .automatic { physics.shape = .hull }
            (physics.kind, physics.releaseFrame) = (.obstacle, nil)
            scene.objects[key]?.physics = physics
        }
        scene.physics?.joints = []
        scene.physics?.result = nil
        // Settings that only the physics solver reads.
        scene.physics?.world.substeps = 1
        scene.physics?.world.iterations = 1
        obstacles = PhysicsSetup(scene, sourceClipID: clipID)
        world = obstacles.world
        forces = ForceSampler.sources(in: snapshot).filter { snapshot.objects[$0]?.forceField?.affects.contains(.particles) == true }
    }

    // MARK: Time

    /// Ticks of a frame counted from the first one.
    func tick(_ index: Int) -> Int64 { obstacles.tick(emitter.startFrame + index) }
    var startTick: Int64 { tick(0) }
    /// Seconds after the first frame. The scene's slow motion slows particles as well.
    func time(_ tick: Int64) -> Double { TimeClock.ticksToSeconds(tick - startTick) * world.timeScale }
    /// Births stop here.
    var end: Double { time(tick(emitter.endFrame - emitter.startFrame + 1)) }
    func index(at tick: Int64) -> Double {
        (clip?.frame(atTick: tick) ?? TimeClock.ticksToSeconds(tick) * 24) - Double(emitter.startFrame)
    }

    // MARK: Digest

    private func holders(_ id: ObjectID) -> [ObjectID] { obstacles.holders(of: id) + snapshot.shapers(of: id) }
    /// The emitter, the forces and whatever places or shapes them.
    private var reading: Set<ObjectID> { obstacles.closure([id] + forces, following: holders) }

    /// Lives in memory only. A dictionary without an order can cost a second solve, never a wrong one.
    func digest() throws -> String {
        var hash = SHA256()
        func feed(_ text: String) { hash.update(data: Data((text + "\u{0}").utf8)) }
        func feed(_ value: some Encodable) throws { hash.update(data: try SimulationIdentity.encode(value)); feed("") }
        feed("particles 1 " + id.uuidString)
        feed(try obstacles.digest())
        var settings = emitter
        (settings.look, settings.showsEmitter, settings.colorOverLife) = (.ball, true, [])
        try feed(settings)
        for id in reading.sorted() {
            guard var object = snapshot.objects[id] else { continue }
            if object.parentID == nil, let placement = snapshot.placementTransform(for: object.collectionID) { try feed(placement) }
            if let curve = snapshot.curveSource(for: id) { try feed(curve) }
            if var data = object.kind.meshData {
                feed(snapshot.meshes[data.meshID]?.contentHashHex ?? "")
                if let sculpt = snapshot.sculpts[data.meshID] { try feed(sculpt.record) }
                for image in data.modifiers.flatMap(\.imageIDs) { feed(snapshot.images[image]?.sha256 ?? "") }
                if let rig = data.skinBinding.flatMap({ snapshot.skeletons[$0.skeletonID] }) { try feed(rig) }
                // Solved points, or recorded ones. The name of a recording changes nothing.
                let motion = snapshot.pointMotion(for: id, clipID: clip?.id)
                feed(motion?.motion.digest ?? "")
                if let cache = motion?.cache { feed("\(cache.delay) \(cache.speed) \(cache.repeats)") }
                data.materialSlots = []
                object.kind = .mesh(data)
            }
            object.name = ""
            (object.particles, object.physics, object.gameAsset) = (nil, nil, nil)
            (object.viewportVisible, object.renderVisible, object.locked) = (true, true, false)
            try feed(object)
        }
        // The bones that carry the emitter or a force, such as a hand with a torch.
        for rig in snapshot.carryingRigs(reading).sorted() { if let rig = snapshot.skeletons[rig] { try feed(rig) } }
        if let clip { for own in snapshot.ownClips(behind: reading, while: clip) { if let own = snapshot.clips[own] { try feed(own) } } }
        if let animation = snapshot.propertyAnimation, !animation.isEmpty { hash.update(data: try animation.encoded()) }
        return Data(hash.finalize()).base64EncodedString()
    }

    /// Whether two documents give an emitter the same surroundings. Quick when they share their storage, as the same document does from frame to frame.
    static func isSame(_ a: DocumentSnapshot, _ b: DocumentSnapshot) -> Bool {
        a.objects == b.objects && a.clips == b.clips && a.meshes == b.meshes && a.physics == b.physics && a.meshMotions == b.meshMotions && a.meshCaches == b.meshCaches
            && a.skeletons == b.skeletons && a.propertyAnimation == b.propertyAnimation && a.collections == b.collections
            && a.sceneLayout == b.sceneLayout && a.geometrySources == b.geometrySources
            && a.sculpts.count == b.sculpts.count && a.sculpts.allSatisfy { b.sculpts[$0.key]?.record == $0.value.record }
            && a.images.count == b.images.count && a.images.allSatisfy { b.images[$0.key]?.sha256 == $0.value.sha256 }
    }

    // MARK: Parts of the solver

    func obstacleBodies() throws -> [(solid: PhysicsSolid?, body: ParticleBody)] {
        guard emitter.hit != .ignore else { return [] }
        var result = [(solid: PhysicsSolid?, body: ParticleBody)]()
        if !obstacles.solids.isEmpty {
            let reader = try PhysicsShapeReader(obstacles), borrowed = try obstacles.borrowedPlaces()
            var sampler = PhysicsSampler(obstacles.trimmed(to: obstacles.placing), clipID: clip?.id)
            let start = try sampler.sample(obstacles.tick(world.startFrame))
            for id in obstacles.solids {
                let object = obstacles.object(id), settings = obstacles.physics(id)
                guard let place = start.worlds[id], let own = start.locals[id], let turn = PhysicsSolid.rotation(of: place) else {
                    throw SimulationCacheError("‘\(object.name)’ is in the way of particles but has no valid place. Reset its transform.")
                }
                let basis = turn.transpose * place.upperLeft3x3, shape = try reader.shape(of: id, scaledBy: basis, name: object.name)
                var sources = [ObjectID: PhysicsSourceMesh]()
                for source in obstacles.borrowed(by: id) {
                    let relative = place.inverse * (borrowed[source] ?? matrix_identity_double4x4)
                    guard relative.isFinite else { throw SimulationCacheError("‘\(object.name)’ has no size along one axis. Scale it up, or turn its physics off.") }
                    sources[source] = try reader.source(source, in: relative, name: obstacles.object(source).name)
                }
                let collider: any PhysicsCollider
                do {
                    collider = try PhysicsColliders.make(settings.shape, isObstacle: true, points: shape.points, triangles: shape.triangles,
                        gameAsset: settings.shape == .gameAsset ? object.gameAsset?.collisions ?? [] : [],
                        scale: [basis.columns.0.x, basis.columns.1.y, basis.columns.2.z], sources: sources)
                } catch let error as SimulationCacheError {
                    let text = error.localizedDescription
                    throw text.contains("‘\(object.name)’") ? error : SimulationCacheError("‘\(object.name)’: " + text)
                }
                result.append((PhysicsSolid(id: id, settings: settings, basis: basis, collider: collider, radius: 0, scale: own.scale, heldUntil: nil),
                               ParticleBody(collider: collider, friction: settings.friction, bounce: settings.bounce)))
            }
        }
        if let height = world.groundHeight {
            result.append((nil, ParticleBody(collider: PhysicsColliders.ground(height: height), friction: 0.5, bounce: 0)))
        }
        return result
    }

    /// Everything that is somewhere: where it is over time.
    func places() -> (sampler: PhysicsSampler, isAnimated: Bool) {
        let ids = reading.union(obstacles.placing), setup = PhysicsSetup(snapshot, sourceClipID: clip?.id)
        return (PhysicsSampler(setup.trimmed(to: ids), clipID: clip?.id), setup.isAnimated(ids))
    }

    func forces(_ worlds: [ObjectID: simd_double4x4]) -> ForceSampler? { forces.isEmpty ? nil : ForceSampler(snapshot, worlds: worlds) }

    /// A scene that evaluates only the emitter's own mesh.
    func meshScene() -> DocumentSnapshot {
        var scene = snapshot
        // A driver may read any property of the document, but no driver reads a mesh.
        let needed = reading
        for (key, object) in snapshot.objects where object.kind.meshData != nil && !needed.contains(key) && snapshot.curveSource(for: key) == nil {
            scene.objects[key]?.kind = .empty
        }
        scene.grooms = [:]
        scene.meshMotions = snapshot.meshMotions.filter { needed.contains($0.key) }
        scene.meshCaches = snapshot.meshCaches.filter { needed.contains($0.key) }
        return scene
    }
}

/// Moves the particles of one emitter from frame to frame.
struct ParticleStepper {
    let inputs: ParticleInputs
    let traits: ParticleTraits
    let anchor: SIMD3<Double>
    var state = ParticleState()

    private let bodies: [ParticleBody]
    private let solids: [PhysicsSolid?]
    private let scene: DocumentSnapshot
    private let evaluator = SceneEvaluator(maxCacheBytes: 128 << 20, particles: .hidden)
    private var sampler: PhysicsSampler
    private let isAnimated: Bool
    private let end: Double
    /// Whether the emitter is one of the obstacles.
    private let meetsItself: Bool
    /// The last places and surfaces, by tick. They only save time.
    private var known = [Int64: [ObjectID: simd_double4x4]]()
    private var surfaces = [(key: String, surface: ParticleSurface)]()
    private var weights: (key: String, linear: simd_double3x3, areas: [Double])?

    init(_ inputs: ParticleInputs) throws {
        self.inputs = inputs
        traits = ParticleTraits(emitter: inputs.emitter)
        end = inputs.end
        guard end * inputs.emitter.rate + Double(inputs.emitter.burst) < 4e9 else {
            throw SimulationCacheError("‘\(inputs.name)’ would give off more than four billion particles. Lower the rate, or use fewer frames.")
        }
        let found = try inputs.obstacleBodies()
        bodies = found.map(\.body)
        solids = found.map(\.solid)
        meetsItself = solids.contains { $0?.id == inputs.id }
        scene = inputs.meshScene()
        (sampler, isAnimated) = inputs.places()
        let start = try sampler.sample(inputs.startTick)
        guard let place = start.worlds[inputs.id], place.isFinite else {
            throw SimulationCacheError("‘\(inputs.name)’ has no valid place to give off particles. Reset its transform.")
        }
        anchor = SIMD3(place.columns.3.x, place.columns.3.y, place.columns.3.z).rounded(.toNearestOrEven)
        known[inputs.startTick] = start.worlds
    }

    private mutating func worlds(_ tick: Int64) throws -> [ObjectID: simd_double4x4] {
        let tick = isAnimated ? tick : inputs.startTick
        if let worlds = known[tick] { return worlds }
        let worlds = try sampler.sample(tick).worlds
        if known.count > 2 { known.removeAll() }
        known[tick] = worlds
        return worlds
    }

    private func poses(_ worlds: [ObjectID: simd_double4x4]) -> [PhysicsPose] {
        solids.map { solid in solid.flatMap { solid in worlds[solid.id].map { solid.pose($0) } } ?? PhysicsPose() }
    }

    private mutating func surface(_ tick: Int64) throws -> (key: String, surface: ParticleSurface) {
        let packet = evaluator.evaluate(snapshot: scene, clipID: inputs.clip?.id, tick: tick, quality: .full)
        guard let instance = packet.instances.first(where: { $0.objectID == inputs.id }), !instance.hasInvalidModifier,
              let mesh = packet.meshes[instance.contentKey]?.meshHandle else {
            throw SimulationCacheError("‘\(inputs.name)’ has no mesh to give off particles after its modifiers. Repair them, or realize its copies.")
        }
        if let known = surfaces.first(where: { $0.key == instance.contentKey }) { return known }
        do {
            let made = (key: instance.contentKey, surface: try ParticleSurface(mesh, origin: inputs.emitter.origin))
            if surfaces.count > 1 { surfaces.removeFirst() }
            surfaces.append(made)
            return made
        } catch let error as SimulationCacheError { throw SimulationCacheError("‘\(inputs.name)’: " + error.localizedDescription) }
    }

    /// Solves the frame after `state`. On an error or a stop the state stays as it was.
    mutating func step(keepGoing: () -> Bool) throws -> (step: ParticleStep, stuck: [StuckParticle]) {
        let index = state.frame + 1, emitter = inputs.emitter, traits = traits, anchor = anchor
        let now = inputs.tick(index), time = inputs.time(now)
        // The very first frame only has births, at rest in time. They take their speed from the way to the second.
        let (before, after) = index == 0 ? (now, inputs.tick(1)) : (inputs.tick(index - 1), now)
        let start = inputs.time(before), seconds = inputs.time(after) - start

        var media = [ParticleMedium]()
        let first = try worlds(before)
        var last = first
        if index > 0 {
            var from = first, old = poses(first), tick = before, tree: ParticleBodyTree?
            for step in 1...emitter.substeps {
                let next = step == emitter.substeps ? after : before + (after - before) * Int64(step) / Int64(emitter.substeps)
                let to = try worlds(next), new = isAnimated ? poses(to) : old
                if isAnimated || tree == nil { tree = ParticleBodyTree(bodies, from: old, to: new) }
                media.append(ParticleMedium(start: inputs.time(tick), end: inputs.time(next), from: old, to: new, air: inputs.world.wind,
                                            pull: inputs.world.gravity * emitter.gravity, forces: inputs.forces(from), tree: tree!))
                (from, old, tick) = (to, new, next)
            }
            last = from
        } else if isAnimated { last = try worlds(after) }

        let known = index == 0 ? 0 : traits.born(by: start, before: end), born = traits.born(by: time, before: end)
        let room = max(0, ParticleEmitter.maximumAlive - state.flying.count - state.stuck.count), count = min(born - known, room)
        let old = state.flying, total = old.count + count
        var place: (@Sendable (UInt32) -> (position: SIMD3<Double>, velocity: SIMD3<Double>, normal: SIMD3<Double>))?
        if count > 0 {
            let here = try surface(before), there = try surface(after)
            guard let from = first[inputs.id], let to = last[inputs.id], from.isFinite, to.isFinite else {
                throw SimulationCacheError("‘\(inputs.name)’ has no valid place at frame \(emitter.startFrame + index). Check its keys and constraints.")
            }
            let linear = from.upperLeft3x3
            if emitter.origin == .faces, weights?.key != here.key || weights?.linear != linear {
                do { weights = (here.key, linear, try here.surface.areas(linear)) }
                catch let error as SimulationCacheError { throw SimulationCacheError("‘\(inputs.name)’: " + error.localizedDescription) }
            }
            let areas = weights?.areas ?? []
            let other = there.key != here.key && there.surface.points.count == here.surface.points.count && there.surface.triangles == here.surface.triangles
                ? there.surface : nil
            place = { birth in
                here.surface.place(birth, seed: emitter.seed, origin: emitter.origin, areas: areas, from: from, to: to, other: other,
                                   share: min(1, (traits.birthTime(birth) - start) / seconds), seconds: seconds)
            }
        }

        let motion = ParticleMotion(traits: traits, bodies: bodies, media: media), meetsItself = meetsItself, origins = place
        let particles = UnsafeMutableBufferPointer<Particle>.allocate(capacity: total)
        let fates = UnsafeMutableBufferPointer<ParticleMotion.Fate>.allocate(capacity: total)
        let births = UnsafeMutableBufferPointer<ParticleStep.Entry>.allocate(capacity: count)
        // Nothing in them needs cleaning up, so a stop can leave them half full.
        defer { particles.deallocate(); fates.deallocate(); births.deallocate() }
        let out = (ParticleBuffer(pointer: particles), ParticleBuffer(pointer: fates), ParticleBuffer(pointer: births))
        let isDone = ParticleThreads.run(total, keepGoing: keepGoing) { range in
            for i in range {
                var p: Particle, from = start
                if i < old.count { p = old[i] } else {
                    let birth = UInt32(known + i - old.count), born = origins!(birth)
                    var position = born.position
                    if meetsItself, emitter.origin != .volume { position += born.normal * (max(1e-4, traits.size(birth) / 2) * 1.001) }
                    from = traits.birthTime(birth)
                    p = Particle(position: position, velocity: traits.heading(birth, about: born.normal) * traits.speed(birth) + born.velocity * emitter.inherit,
                                 end: from + traits.life(birth), birth: birth)
                    (out.2.pointer.baseAddress! + i - old.count).initialize(to: .init(birth, position - anchor))
                }
                let fate = index == 0 ? .flying : motion.advance(&p, from: from)
                (out.0.pointer.baseAddress! + i).initialize(to: p)
                (out.1.pointer.baseAddress! + i).initialize(to: fate)
            }
        }
        guard isDone else { throw CancellationError() }

        var result = ParticleStep(flying: [], stuck: [], births: Array(births), ends: [], bodies: isAnimated ? poses(last) : [])
        if index == 0 { result.bodies = isAnimated ? poses(first) : [] }
        var flying = [Particle](), stuck = [StuckParticle]()
        flying.reserveCapacity(total)
        result.flying.reserveCapacity(total)
        for i in 0..<total {
            let p = particles[i]
            guard p.position.isFinite, p.velocity.isFinite, simd_reduce_max(simd_abs(p.position)) < 1e12 else {
                // Flew out of any scene.
                result.ends.append(.init(entry: .init(p.birth, .zero), time: start))
                continue
            }
            switch fates[i] {
            case .flying:
                flying.append(p)
                result.flying.append(.init(p.birth, p.position - anchor))
            case .dead(let time): result.ends.append(.init(entry: .init(p.birth, p.position - anchor), time: time))
            case .stuck(let item):
                result.ends.append(.init(entry: .init(p.birth, p.position - anchor), time: item.time))
                stuck.append(item)
            }
        }
        state.flying = flying
        state.stuck += (0..<stuck.count).map { Int32(state.stuckCount + $0) }
        state.stuckCount += stuck.count
        state.dropped += born - known - count
        state.frame = index
        result.stuck = state.stuck
        return (result, stuck)
    }

    /// Forgets stuck particles whose life is over.
    mutating func prune(_ table: [StuckParticle]) {
        let time = inputs.time(inputs.tick(state.frame))
        if state.stuck.contains(where: { table[Int($0)].end <= time }) { state.stuck.removeAll { table[Int($0)].end <= time } }
    }

    func place(of body: Int32, in poses: [PhysicsPose]) -> PhysicsPose { poses[Int(body)] }
    /// Where the bodies are when nothing moves.
    mutating func restingPoses() throws -> [PhysicsPose] { poses(try worlds(inputs.startTick)) }
}
