import CryptoKit
import Foundation
import PolyCore
import PolyGeometry
import os
import simd

// What a physics run reads from a document: who takes part, what stands in the way, and a digest of all of it.

struct PhysicsSetup {
    let snapshot: DocumentSnapshot
    let world: PhysicsWorld
    let source: AnimationClip?
    /// Enabled objects of the open scene, ordered by ID so that the outliner's order cannot change a result.
    let solids: [ObjectID]
    let deformables: [ObjectID]
    /// Constraints whose influence follows time, such as a hold from a frame on. They count even while their own influence is 0.
    private let timed: Set<UUID>

    init(_ snapshot: DocumentSnapshot, sourceClipID: ClipID?) {
        self.snapshot = snapshot
        world = snapshot.physics?.world ?? PhysicsWorld()
        source = sourceClipID.flatMap { snapshot.clips[$0] }
        let taking = snapshot.objects.values.filter {
            $0.physics?.isEnabled == true && $0.kind.meshData != nil && snapshot.belongsToSelectedScene($0.id)
        }.sorted { $0.id < $1.id }
        solids = taking.filter { !$0.physics!.isDeformable }.map(\.id)
        deformables = taking.filter { $0.physics!.isDeformable }.map(\.id)
        let paths = (snapshot.propertyAnimation?.curves.map(\.target) ?? []) + (snapshot.propertyAnimation?.drivers.map(\.target) ?? [])
        timed = Set(paths.filter { $0.channel == .constraintInfluence }.compactMap(\.element))
    }

    /// The clip a new run starts from: the choice, else that of the last run, else the active clip.
    static func sourceClipID(_ choice: ClipID?, in snapshot: DocumentSnapshot) -> ClipID? {
        let result = snapshot.physics?.result
        // Solved keys are never a starting point.
        let ids = [choice, result?.sourceClipID, snapshot.renderSettings.activeClipID]
        return ids.compactMap { $0 }.first { $0 != result?.clipID && snapshot.clips[$0] != nil }
    }

    func object(_ id: ObjectID) -> SceneObject { snapshot.objects[id]! }
    func physics(_ id: ObjectID) -> ObjectPhysics { object(id).physics! }
    func isRigid(_ id: ObjectID) -> Bool {
        guard let physics = snapshot.objects[id]?.physics else { return false }
        return physics.isEnabled && physics.kind == .rigid && snapshot.belongsToSelectedScene(id)
    }
    var rigid: [ObjectID] { solids.filter { physics($0).kind == .rigid } }
    /// Force fields that act on something in this run.
    var fields: [ObjectID] {
        let kinds = Set((rigid + deformables).map { id -> ForceField.Target in
            switch physics(id).kind {
            case .cloth: .cloth
            case .soft: .soft
            case .rigid, .obstacle: .rigid
            }
        })
        return ForceSampler.sources(in: snapshot).filter { !object($0).forceField!.affects.isDisjoint(with: kinds) }
    }
    /// What holds the pieces of shattered objects together, as far as both take part and one of them can move.
    var bonds: [(strength: Double, bonds: [ShatterGroup.Bond])] {
        guard !snapshot.shatterGroups.isEmpty else { return [] }
        let taking = Set(solids), moving = Set(rigid)
        return snapshot.shatterGroups.compactMap { group in
            let bonds = group.bonds.filter { taking.contains($0.a) && taking.contains($0.b) && (moving.contains($0.a) || moving.contains($0.b)) }
            return bonds.isEmpty ? nil : (group.holdingStrength, bonds)
        }
    }
    var isEmpty: Bool { deformables.isEmpty && rigid.isEmpty }
    var joints: [PhysicsJoint] {
        (snapshot.physics?.joints ?? []).filter { $0.isEnabled && snapshot.belongsToSelectedScene($0.first) }
    }

    func tick(_ frame: Int) -> Int64 { source?.tick(atFrame: frame) ?? TimeClock.frameToTicks(frame: frame, fps: 24) }

    // MARK: Dependencies

    /// What decides where an object is, one step away.
    func holders(of id: ObjectID) -> [ObjectID] {
        guard let object = snapshot.objects[id] else { return [] }
        var result = object.parentID.map { [$0] } ?? []
        for constraint in object.constraints where constraint.enabled && (constraint.influence != 0 || timed.contains(constraint.id)) {
            for bone in constraint.links {
                if let character = bone.characterID { result.append(character) }
                result += snapshot.skeletons[bone.skeletonID]?.followedObjects ?? []
            }
            switch constraint.kind {
            case .childOf(let target, _), .followCurve(let target, _, _, _): result.append(target)
            case .trackTo(let target, _, _), .copyLocation(let target, _, _, _, _), .copyRotation(let target, _, _, _),
                 .copyScale(let target, _, _, _), .orbitAround(let target, _, _, _, _): if let target { result.append(target) }
            case .rule(let rule): result += [rule.target].compactMap { $0 } + rule.members.compactMap(\.objectID)
            case .attachToBone, .limitLocation, .limitRotation, .followPath: break
            }
        }
        return result
    }

    func closure(_ start: [ObjectID], following next: (ObjectID) -> [ObjectID]) -> Set<ObjectID> {
        var seen = Set<ObjectID>(), pending = start
        while let id = pending.popLast() { if seen.insert(id).inserted { pending += next(id) } }
        return seen
    }

    /// Everything that places the objects of the run.
    var placing: Set<ObjectID> {
        closure(solids + deformables + deformables.compactMap { physics($0).fabric.pinTarget } + fields, following: holders)
    }

    /// The same, with what shapes the meshes that solids collide with.
    private var reading: Set<ObjectID> {
        let bent = shaped.union(readByGraphs)
        return closure(placing + borrowed + readByGraphs.filter { !snapshot.placedShapers(of: $0).isEmpty }) { id in
            holders(of: id) + (bent.contains(id) ? snapshot.placedShapers(of: id) : [])
        }
    }

    /// Objects whose meshes the Game Asset collision shapes of a solid use.
    func borrowed(by id: ObjectID) -> [ObjectID] {
        guard physics(id).shape == .gameAsset else { return [] }
        return Set((object(id).gameAsset?.collisions ?? []).compactMap(\.geometry.sourceObjectID)).filter { snapshot.objects[$0]?.kind.meshData != nil }.sorted()
    }
    var borrowed: [ObjectID] { Set(solids.flatMap { borrowed(by: $0) }).sorted() }
    /// Everything that solids collide with a mesh of.
    var shaped: Set<ObjectID> { Set(solids + borrowed) }

    /// Where the objects with borrowed meshes are at the first frame. They do not have to take part themselves.
    func borrowedPlaces() throws -> [ObjectID: simd_double4x4] {
        let ids = borrowed
        guard !ids.isEmpty else { return [:] }
        var sampler = PhysicsSampler(trimmed(to: closure(ids, following: holders)), clipID: source?.id)
        return try sampler.sample(tick(world.startFrame)).worlds
    }

    func shapers(of id: ObjectID) -> [ObjectID] { snapshot.shapers(of: id) }

    /// Objects whose finished geometry the node graphs of solids read, directly or through each other.
    private var readByGraphs: Set<ObjectID> { closure(shaped.sorted(), following: { snapshot.graphSources(of: $0) }).subtracting(shaped) }

    /// Objects whose place depends on a body that physics moves, and bodies that hold cloth.
    var carried: Set<ObjectID> {
        let bodies = rigid
        guard !bodies.isEmpty else { return [] }
        // Walk from the bodies to what rides on them, once.
        var riders = [ObjectID: [ObjectID]]()
        for id in placing { for holder in holders(of: id) { riders[holder, default: []].append(id) } }
        return closure(bodies.flatMap { riders[$0] ?? [] }) { riders[$0] ?? [] }
            .union(deformables.compactMap { physics($0).fabric.pinTarget }.filter(isRigid))
    }

    /// Whether anything of the run follows time at all. Most scenes only have falling things.
    func isAnimated(_ ids: Set<ObjectID>) -> Bool {
        if snapshot.propertyAnimation?.isEmpty == false || source?.action?.layers.isEmpty == false { return true }
        if source?.tracks.contains(where: { $0.target.isTransformChannel && ids.contains($0.target.objectID) }) == true { return true }
        if let source, !snapshot.ownClips(behind: ids, while: source).isEmpty { return true }
        let rigs = snapshot.carryingRigs(ids)
        if !rigs.isEmpty, source?.tracks.contains(where: { CurveTarget.track($0.target).joint.map { rigs.contains($0.skeleton) } == true }) == true { return true }
        return ids.contains { id in
            snapshot.objects[id]?.constraints.contains { constraint in
                guard constraint.enabled else { return false }
                switch constraint.kind {
                case .orbitAround, .followCurve, .followPath: return true
                default: return false
                }
            } ?? false
        }
    }

    /// Only the objects that place the run, so that sampling every step stays cheap in a large scene.
    func trimmed(to ids: Set<ObjectID>) -> DocumentSnapshot {
        var result = snapshot
        result.meshMotions = [:]
        // A driver may read any property of the document.
        guard snapshot.propertyAnimation?.isEmpty != false else { return result }
        result.objects = snapshot.objects.filter { ids.contains($0.key) }
        result.objectOrder = ids.sorted()
        if let source {
            // Without its keys for bones, the clip would seem to leave figures alone that it moves.
            for rig in snapshot.skeletons.keys where source.moves(rig, in: snapshot) { result.skeletons[rig]?.carrier?.clipID = nil }
        }
        if let source, source.action?.layers.isEmpty != false {
            let rigs = snapshot.carryingRigs(ids)
            result.clips[source.id]?.tracks = source.tracks.filter { track in
                (track.target.isTransformChannel && ids.contains(track.target.objectID))
                    || (!rigs.isEmpty && CurveTarget.track(track.target).joint.map { rigs.contains($0.skeleton) } == true)
            }
        }
        return result
    }

    // MARK: Problems

    func problems() -> [PhysicsProblem] {
        var result = [PhysicsProblem]()
        func add(_ id: ObjectID?, _ message: String, warning: Bool = false) {
            result.append(.init(objectID: id, message: id.map { "‘\(snapshot.objects[$0]?.name ?? "?")’ " + message } ?? message, isWarning: warning))
        }
        guard !isEmpty else { return [] }
        do { try snapshot.validatePhysics() } catch { add(nil, error.localizedDescription) }

        var users = [MeshID: [ObjectID]]()
        for id in snapshot.objects.keys.sorted() { if let mesh = snapshot.objects[id]?.kind.meshData?.meshID { users[mesh, default: []].append(id) } }
        let driven = Set((snapshot.propertyAnimation?.drivers.map(\.target) ?? [])
                         + (snapshot.propertyAnimation?.curves.filter { $0.clipID == source?.id }.map(\.target) ?? []))
        let worlds: [ObjectID: simd_double4x4]
        do {
            var sampler = PhysicsSampler(trimmed(to: placing), clipID: source?.id)
            worlds = try sampler.sample(tick(world.startFrame)).worlds
        } catch {
            add(nil, error.localizedDescription)
            worlds = [:]
        }

        for id in solids + deformables {
            let object = object(id), physics = physics(id), data = object.kind.meshData!
            if physics.kind != .obstacle, snapshot.effectiveLocked(objectID: id) {
                add(id, "is locked, so physics cannot move it. Unlock it, or turn its physics off.")
            }
            guard let mesh = snapshot.meshes[data.meshID] else { add(id, "has no mesh. Give it a mesh, or turn its physics off."); continue }
            if data.geometryGraph == nil || physics.isDeformable {
                let place = (worlds[id] ?? object.transform.matrix).upperLeft3x3
                let extent = mesh.bounds.isValid ? mesh.bounds.max - mesh.bounds.min : .zero
                let size = max(simd_length(place.columns.0) * extent.x, simd_length(place.columns.1) * extent.y, simd_length(place.columns.2) * extent.z)
                if mesh.vertexCount == 0 || mesh.faceCount == 0 {
                    add(id, "has no faces to collide with. Add geometry, or turn its physics off.")
                    continue
                } else if !(size > 1e-6) {
                    add(id, "has no size. Scale it up, or turn its physics off.")
                }
            }
            if !physics.isDeformable, let carrier = closure(object.parentID.map { [$0] } ?? [], following: {
                snapshot.objects[$0]?.parentID.map { [$0] } ?? []
            }).filter(isRigid).min() {
                add(id, "is parented to ‘\(self.object(carrier).name)’, which physics moves as well. Clear the parent, or turn physics off for one of them.")
            }
            switch physics.kind {
            case .rigid:
                if object.constraints.contains(where: { $0.enabled && $0.influence > 0 }) {
                    add(id, "has constraints that would override its motion. Turn them off, or make it an obstacle.")
                }
                if driven.contains(where: { path in
                    guard path.owner == id.rawValue else { return false }
                    switch path.channel {
                    case .locationX, .locationY, .locationZ: return true
                    default: return false
                    }
                }) { add(id, "has a driver on its location that would override its motion. Remove the driver, or make it an obstacle.") }
                if let parent = object.parentID, let matrix = worlds[parent]?.upperLeft3x3, Self.isUneven(matrix) {
                    add(id, "has a parent with uneven scale, which would skew it as it turns. Apply the scale of ‘\(snapshot.objects[parent]?.name ?? "?")’, or clear the parent.")
                }
            case .obstacle:
                if data.skinBinding != nil || !data.shapeKeys.isEmpty {
                    add(id, "changes its shape. Others collide with the shape it has at the first physics frame.", warning: true)
                }
            case .cloth, .soft:
                if let other = users[data.meshID]?.first(where: { $0 != id }) {
                    add(id, "shares its mesh with ‘\(self.object(other).name)’. Give it a mesh of its own first.")
                }
                if data.skinBinding != nil { add(id, "follows a skeleton. Remove the skin from the cloth, or make it an obstacle.") }
                if !data.shapeKeys.isEmpty { add(id, "has shape keys. Remove them, or make it an obstacle.") }
                if snapshot.sculpts[data.meshID] != nil { add(id, "has sculpt levels. Apply them first.") }
                if mesh.isReadOnlyPreview { add(id, "has broken faces. Repair the mesh first.") }
                if mesh.vertexCount > MeshMotion.maximumBytes / 6 / max(1, world.endFrame - world.startFrame + 1) {
                    add(id, "has too many points for this many frames. Shorten the physics range, or use a lighter mesh.")
                }
                let pins = physics.fabric.pinnedVertexIDs
                let lost = pins.count { mesh.index(ofVertex: $0) == nil }
                if lost > 0 {
                    add(id, lost == pins.count ? "has lost its pinned points because the mesh was edited. Pin them again."
                        : "has lost \(lost) of \(pins.count) pinned points because the mesh was edited.", warning: true)
                }
            }
        }

        let solid = Set(solids)
        for joint in joints {
            let ends = [joint.first, joint.second].compactMap { $0 }
            if let cloth = ends.first(where: { snapshot.objects[$0]?.physics.map { $0.isEnabled && $0.isDeformable } == true }) {
                result.append(.init(objectID: cloth, message: "Joint ‘\(joint.name)’ holds ‘\(object(cloth).name)’, which is not rigid. Pin its points to an object instead."))
            } else if let missing = ends.first(where: { !solid.contains($0) }) {
                result.append(.init(objectID: missing, message: "Joint ‘\(joint.name)’ holds ‘\(snapshot.objects[missing]?.name ?? "?")’, which has no physics. Make it rigid or an obstacle, or turn the joint off."))
            } else if !ends.contains(where: isRigid) {
                result.append(.init(objectID: joint.first, message: "Joint ‘\(joint.name)’ does nothing, because neither end can move.", isWarning: true))
            }
        }
        return result
    }

    private static func isUneven(_ m: simd_double3x3) -> Bool {
        let c = [m.columns.0, m.columns.1, m.columns.2], size = c.map { simd_length($0) }
        guard let low = size.min(), let high = size.max(), low > 0 else { return true }
        let skew = max(abs(simd_dot(c[0], c[1])), abs(simd_dot(c[0], c[2])), abs(simd_dot(c[1], c[2])))
        return high - low > high * 1e-5 || skew > high * high * 1e-5
    }

    // MARK: Digest

    /// Covers what the run reads and nothing else. Names, materials and views do not count.
    func digest() throws -> String {
        var hash = SHA256()
        func feed(_ text: String) { hash.update(data: Data((text + "\u{0}").utf8)) }
        func feed(_ value: some Encodable) throws { hash.update(data: try SimulationIdentity.encode(value)); feed("") }
        func feed(_ values: [Double]) { values.withUnsafeBytes { hash.update(bufferPointer: $0) } }
        func feed(_ t: Transform) { feed([t.translation.x, t.translation.y, t.translation.z, t.rotation.x, t.rotation.y, t.rotation.z, t.rotation.w, t.scale.x, t.scale.y, t.scale.z]) }

        feed("physics run 1")
        try feed(world)
        for var joint in joints {
            joint.name = ""
            try feed(joint)
        }
        for id in reading.sorted() {
            guard let object = snapshot.objects[id] else { continue }
            feed(id.uuidString + "/" + (object.parentID?.uuidString ?? ""))
            feed(object.transform)
            if object.parentID == nil, let placement = snapshot.placementTransform(for: object.collectionID) { feed(placement) }
            for var constraint in object.constraints where constraint.enabled {
                constraint.name = ""
                try feed(constraint)
            }
            if let curve = snapshot.curveSource(for: id) { try feed(curve) }
            for shape in snapshot.standingShapes(of: id) {
                guard let data = snapshot.objects[shape]?.kind.meshData else { continue }
                feed("stands " + (snapshot.meshes[data.meshID]?.contentHashHex ?? ""))
                if let sculpt = snapshot.sculpts[data.meshID] { try feed(sculpt.record) }
                feed(ModifierStackEvaluator.contentKey(baseMeshHash: "", modifiers: data.modifiers, quality: .full))
            }
        }
        for id in snapshot.carryingRigs(reading).sorted() {
            guard let rig = snapshot.skeletons[id] else { continue }
            feed("carrying rig " + id.uuidString)
            try feedPose(of: rig, feed: { feed($0) }, encode: { try feed($0) })
        }
        for id in solids + deformables {
            let object = object(id)
            var physics = physics(id)
            if physics.kind == .obstacle {
                (physics.mass, physics.velocity, physics.angularVelocity) = (1, .zero, .zero)
                (physics.linearDamping, physics.angularDamping, physics.startsAsleep, physics.releaseFrame) = (0, 0, false, nil)
            }
            if physics.isDeformable {
                (physics.shape, physics.angularDamping, physics.startsAsleep) = (.automatic, 0, false)
            } else {
                physics.fabric = .init()
            }
            feed("object " + id.uuidString)
            try feed(physics)
            try feedShape(object, isSolid: !physics.isDeformable, feed: { feed($0) }, encode: { try feed($0) })
            if physics.shape == .gameAsset { try feed(object.gameAsset?.collisions ?? []) }
        }
        for id in fields {
            feed("force " + id.uuidString)
            try feed(object(id).forceField!)
        }
        for group in bonds {
            feed("bonds")
            feed([group.strength])
            for bond in group.bonds {
                feed(bond.a.uuidString + bond.b.uuidString)
                feed([bond.area])
            }
        }
        for id in borrowed {
            feed("shape " + id.uuidString)
            try feedShape(object(id), isSolid: true, feed: { feed($0) }, encode: { try feed($0) })
        }
        for id in readByGraphs.sorted() {
            guard let object = snapshot.objects[id] else { continue }
            feed("read " + id.uuidString)
            if let curve = snapshot.curveSource(for: id) { try feed(curve) }
            // A graph can use everything that the mesh holds, not only its shape.
            feed(object.kind.meshData.flatMap { snapshot.meshes[$0.meshID]?.contentHashHex } ?? "")
            try feedShape(object, isSolid: true, feed: { feed($0) }, encode: { try feed($0) })
        }
        if let source {
            // Other tracks count too, because the result carries copies of them.
            feed("clip \(source.preciseFPS) \(source.startFrame) \(source.endFrame)")
            var clips = [source.id] + (source.action?.layers.flatMap { $0.strips.map(\.clipID) } ?? [])
            for (rig, clip) in snapshot.ownMoves(behind: reading.union(shaped).union(readByGraphs), while: source) {
                feed("own clip \(rig.id.uuidString) \(clip.id.uuidString) \(clip.preciseFPS) \(clip.startFrame) \(clip.endFrame) \(clip.terminalKeyFrame ?? -1)")
                clips += [clip.id] + (clip.action?.layers.flatMap { $0.strips.map(\.clipID) } ?? [])
            }
            var seen = Set<ClipID>()
            for clip in clips.compactMap({ seen.insert($0).inserted ? snapshot.clips[$0] : nil }) {
                feed("tracks of " + clip.id.uuidString)
                if var action = clip.action {
                    // Markers name times and cameras and move nothing. A clip that holds nothing else counts as one without settings.
                    action.markers = []
                    if action != ActionSettings() { try feed(action) }
                }
                for track in clip.tracks {
                    try feed(track.target)
                    feed(track.id.uuidString + track.extrapolation.rawValue)
                    for key in track.keyframes {
                        feed("\(key.tick)\(key.interpolation.rawValue)")
                        switch key.value {
                        case .scalar(let v): feed([v])
                        case .vec3(let v): feed([v.x, v.y, v.z])
                        case .quat(let q): feed([q.x, q.y, q.z, q.w])
                        }
                        if key.inTangent != nil || key.outTangent != nil { feed((key.inTangent ?? []) + [.infinity] + (key.outTangent ?? [])) }
                    }
                }
            }
        }
        if let animation = snapshot.propertyAnimation, !animation.isEmpty {
            // A driver reaches the run when it writes to something the run reads.
            let owners = Set(reading.union(readByGraphs).map(\.rawValue)).union(shaped.union(readByGraphs).compactMap { self.object($0).kind.meshData?.skinBinding?.skeletonID.rawValue })
                .union(snapshot.carryingRigs(reading).map(\.rawValue))
            if animation.drivers.contains(where: { owners.contains($0.target.owner) }) || animation.curves.contains(where: { owners.contains($0.target.owner) }) {
                hash.update(data: try animation.encoded())
            }
        }
        return hash.finalize().hexText
    }

    private func feedShape(_ object: SceneObject, isSolid: Bool, feed: (String) -> Void, encode: (any Encodable) throws -> Void) throws {
        guard let data = object.kind.meshData, let mesh = snapshot.meshes[data.meshID] else { return }
        guard isSolid, !PhysicsShapeReader.isPlain(object, in: snapshot) else { return feed(Self.geometryDigest(mesh)) }
        feed(mesh.contentHashHex)
        if let sculpt = snapshot.sculpts[data.meshID] { try encode(sculpt.record) }
        if let cache = snapshot.meshCaches[object.id], cache.isPlaying { feed("recorded \(cache.motion.digest) \(cache.delay) \(cache.speed) \(cache.repeats)") }
        if let graph = data.geometryGraph {
            feed(GeometryNodeEvaluator.graphContentHash(graph))
            for source in snapshot.graphSources(of: object.id) { feed(source.uuidString) }
        }
        feed(ModifierStackEvaluator.contentKey(baseMeshHash: "", modifiers: data.modifiers, quality: .full))
        for group in data.vertexGroups { feed(group.weights.digest) }
        for image in data.modifiers.flatMap(\.imageIDs) { feed(snapshot.images[image]?.sha256 ?? "") }
        for target in data.modifiers.filter(\.enabled).flatMap(\.targetObjectIDs) {
            guard let other = snapshot.objects[target], let shape = other.kind.meshData else { continue }
            feed(snapshot.meshes[shape.meshID]?.contentHashHex ?? "")
            // Modifiers see their target sculpted and posed, but without its own modifiers.
            if let sculpt = snapshot.sculpts[shape.meshID] { try encode(sculpt.record) }
            try feedPose(shape, feed: feed, encode: encode)
        }
        try feedPose(data, feed: feed, encode: encode)
    }

    /// Shape keys and bones. Nothing for a mesh without them.
    private func feedPose(_ data: MeshObjectData, feed: (String) -> Void, encode: (any Encodable) throws -> Void) throws {
        // These dictionaries have no order of their own.
        for key in data.shownShapeKeys() {
            feed("\(key.id.uuidString) \(key.weight)")
            for id in key.vertexDeltas.keys.sorted() { feed("\(id) \(key.vertexDeltas[id]!)") }
        }
        if let skin = data.skinBinding {
            feed("skin \(skin.useDualQuaternion)")
            for id in skin.vertexWeights.keys.sorted() { feed("\(id)"); try encode(skin.vertexWeights[id]!) }
            if let rig = snapshot.skeletons[skin.skeletonID] { try feedPose(of: rig, feed: feed, encode: encode) }
        }
    }

    private func feedPose(of rig: SkeletonResource, feed: (String) -> Void, encode: (any Encodable) throws -> Void) throws {
        try encode(rig.joints)
        for id in rig.poseOverrides.keys.sorted() { feed(id.uuidString); try encode(rig.poseOverrides[id]!) }
        try encode(rig.ikConstraints)
        if let authoring = rig.rigAuthoring { try encode(authoring) }
        if let carrier = rig.carrier { try encode(carrier) }
    }

    private static let digests = OSAllocatedUnfairLock(initialState: [Data: String]())

    /// Points and faces. Painting, unwrapping and materials leave it alone.
    static func geometryDigest(_ mesh: MeshHandle) -> String {
        defer { withExtendedLifetime(mesh) {} }
        let content = mesh.contentHashData
        if let known = digests.withLock({ $0[content] }) { return known }
        var hash = SHA256()
        hash.update(data: Data(MeshMotion.topology(of: mesh).utf8))
        let points = mesh.vertices.map { SIMD4($0.position.x, $0.position.y, $0.position.z, 0) }
        points.withUnsafeBytes { hash.update(bufferPointer: $0) }
        let result = hash.finalize().hexText
        digests.withLock {
            if $0.count >= 4096 { $0.removeAll() }
            $0[content] = result
        }
        return result
    }
}

// MARK: - Places over time

/// Evaluates where objects are, with parents and constraints, and with bodies that physics has moved already.
struct PhysicsSampler {
    typealias Sample = (locals: [ObjectID: Transform], worlds: [ObjectID: simd_double4x4])

    private let snapshot: DocumentSnapshot
    private let clipID: ClipID?
    private var plan: TransformPlan

    init(_ snapshot: DocumentSnapshot, clipID: ClipID?) {
        self.snapshot = snapshot
        self.clipID = clipID
        plan = TransformPlan(documentID: snapshot.documentID)
    }

    mutating func sample(_ tick: Int64, solved: [ObjectID: Transform] = [:]) throws -> Sample {
        let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: clipID, tick: tick)
        if let error = result.diagnostics.first(where: { $0.severity == .error }) { throw SimulationCacheError(error.message) }
        var pose = result.pose
        for (id, transform) in solved { pose.objectTransforms[id] = transform }
        plan = try ConstraintEvaluator.resolve(snapshot: snapshot, pose: pose, previous: plan)
        return (pose.objectTransforms, plan.matrices)
    }
}

// MARK: - Collision geometry

extension DocumentSnapshot {
    /// Other objects that decide the shape of one, a step away. Physics, particles and smoke all ask here.
    func shapers(of id: ObjectID) -> [ObjectID] {
        shapersBesideGraph(of: id) + graphSources(of: id)
    }

    /// Only those that change the shape when they move. A graph can read an object in its own space, and then its place is all the same.
    func placedShapers(of id: ObjectID) -> [ObjectID] {
        shapersBesideGraph(of: id) + graphSources(of: id, onlyPlaced: true)
    }

    private func shapersBesideGraph(of id: ObjectID) -> [ObjectID] {
        guard let data = objects[id]?.kind.meshData else { return [] }
        let rig = data.skinBinding.flatMap { skeletons[$0.skeletonID] }
        return data.modifiers.filter(\.enabled).flatMap(\.targetObjectIDs) + (rig?.ikConstraints.flatMap(\.objectIDs) ?? [])
            + [rig?.carrier?.objectID].compactMap { $0 }.filter { $0 != id }
    }

    /// The meshes that decide how high an object stands on a surface: the grounds and its own.
    func standingShapes(of id: ObjectID) -> [ObjectID] {
        let grounds = objects[id]?.constraints.compactMap { constraint -> [ObjectID]? in
            guard constraint.enabled, case .rule(.surface(_, let ground)) = constraint.kind else { return nil }
            return ground.map { [$0] } ?? []
        } ?? []
        return grounds.isEmpty ? [] : [id] + grounds.flatMap { $0 }
    }

    /// The skeletons whose bones carry or guide some of these objects.
    func carryingRigs(_ ids: Set<ObjectID>) -> Set<SkeletonID> {
        var result = Set<SkeletonID>()
        for id in ids {
            for constraint in objects[id]?.constraints ?? [] where constraint.enabled {
                for link in constraint.links { result.insert(link.skeletonID) }
            }
        }
        return result
    }

    /// Clips that figures play by themselves while another is on show. Only those that can move or shape one of `ids`.
    func ownMoves(behind ids: Set<ObjectID>, while shown: AnimationClip) -> [(rig: SkeletonResource, clip: AnimationClip)] {
        let others = companions(of: shown)
        guard !others.isEmpty else { return [] }
        // Modifiers follow the pose of their target as well.
        let meshes = ids.union(ids.flatMap { shapersBesideGraph(of: $0) })
        let rigs = Set(meshes.compactMap { objects[$0]?.kind.meshData?.skinBinding?.skeletonID }).union(carryingRigs(meshes))
        return others.filter { other in
            // Its clip can move the shape keys of the figure too.
            let figure = other.rig.carrier.map(\.objectID).flatMap { meshes.contains($0) ? objects[$0]?.kind.meshData : nil }
            return rigs.contains(other.rig.id) || figure?.shapeKeys.isEmpty == false || !ids.isDisjoint(with: other.rig.ikConstraints.flatMap(\.objectIDs))
        }.map { ($0.rig, $0.clip) }
    }

    /// The same clips, with the strips in them.
    func ownClips(behind ids: Set<ObjectID>, while shown: AnimationClip) -> [ClipID] {
        ownMoves(behind: ids, while: shown).flatMap { [$0.clip.id] + ($0.clip.action?.layers.flatMap { $0.strips.map(\.clipID) } ?? []) }
    }

    /// The objects that the node graph of one reads, in the order of its nodes, so that a copy of everything reads them alike.
    func graphSources(of id: ObjectID, onlyPlaced: Bool = false) -> [ObjectID] {
        guard let graph = objects[id]?.kind.meshData?.geometryGraph, graph.readsScene else { return [] }
        return graph.references.flatMap { reference -> [ObjectID] in
            switch reference.source {
            case .geometry(let id), .curve(let id): objects[id] == nil || onlyPlaced && !reference.relative ? [] : [id]
            // Its members keep their places to each other in either space.
            case .collection(let id): geometryMembers(of: id)
            }
        }
    }
}

/// The meshes that solids collide with, as they stand at the first physics frame.
struct PhysicsShapeReader {
    struct Shape {
        var points: [SIMD3<Double>]
        var triangles: [SIMD3<Int32>]
    }

    private var meshes = [ObjectID: MeshHandle]()

    static func isPlain(_ object: SceneObject, in snapshot: DocumentSnapshot) -> Bool {
        guard let data = object.kind.meshData else { return true }
        return data.modifiers.allSatisfy { !$0.enabled } && data.shapeKeys.isEmpty && data.skinBinding == nil
            && data.geometryGraph == nil && snapshot.sculpts[data.meshID] == nil && snapshot.meshCaches[object.id]?.isPlaying != true
    }

    init(_ setup: PhysicsSetup) throws {
        let snapshot = setup.snapshot
        let shaped = setup.shaped.sorted(), built = shaped.filter { !Self.isPlain(setup.object($0), in: snapshot) }
        for id in shaped where !built.contains(id) {
            meshes[id] = snapshot.objects[id]?.kind.meshData.flatMap { snapshot.meshes[$0.meshID] }
        }
        guard !built.isEmpty else { return }
        let results = Self.evaluated(built, in: snapshot, clipID: setup.source?.id, tick: setup.tick(setup.world.startFrame))
        for id in built {
            guard let mesh = results[id] else {
                throw SimulationCacheError("‘\(setup.object(id).name)’ has no mesh to collide with after its modifiers. Repair them, or realize its copies.")
            }
            meshes[id] = mesh
        }
    }

    /// Meshes after their modifiers, sculpting, shape keys and skins, in local space. Those that fail are missing.
    static func evaluated(_ built: [ObjectID], in snapshot: DocumentSnapshot, clipID: ClipID?, tick: Int64) -> [ObjectID: MeshHandle] {
        var scene = snapshot
        scene.meshMotions = [:]
        if snapshot.propertyAnimation?.isEmpty != false {
            // Leave out meshes that nothing here needs.
            // What stands on a surface needs its own shape and that of the ground to find its place.
            var needed = Set<ObjectID>(), pending = built + snapshot.objects.keys.flatMap { snapshot.standingShapes(of: $0) }
            while let id = pending.popLast() { if needed.insert(id).inserted { pending += snapshot.shapers(of: id) } }
            for (id, object) in snapshot.objects where object.kind.meshData != nil && !needed.contains(id) && snapshot.curveSource(for: id) == nil {
                scene.objects[id]?.kind = .empty
            }
        }
        let packet = SceneEvaluator(particles: .hidden).evaluate(snapshot: scene, clipID: clipID, tick: tick, quality: .full)
        var result = [ObjectID: MeshHandle]()
        for id in built {
            guard let instance = packet.instances.first(where: { $0.objectID == id }), !instance.hasInvalidModifier,
                  let mesh = packet.meshes[instance.contentKey]?.meshHandle, mesh.faceCount > 0 else { continue }
            result[id] = mesh
        }
        return result
    }

    /// Points in the object's rotated frame with its scale applied. The triangles stay wound as in the mesh, because the
    /// collision shapes turn those of a mirrored object themselves.
    func shape(of id: ObjectID, scaledBy basis: simd_double3x3, name: String) throws -> Shape {
        let shape = try triangles(of: id, name: name) { basis * $0 }
        guard let first = shape.points.first else { return shape }
        let bounds = shape.points.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
        guard simd_reduce_max(bounds.1 - bounds.0) > 1e-6 else {
            throw SimulationCacheError("‘\(name)’ has no size. Scale it up, or turn its physics off.")
        }
        return shape
    }

    /// A borrowed mesh in the local space of the object that borrows it, facing outward.
    func source(_ id: ObjectID, in relative: simd_double4x4, name: String) throws -> PhysicsSourceMesh {
        let shape = try triangles(of: id, name: name) { $0.transformed(relative) }
        let isMirrored = simd_determinant(relative.upperLeft3x3) < 0
        return PhysicsSourceMesh(points: shape.points, triangles: isMirrored ? shape.triangles.map { [$0.x, $0.z, $0.y] } : shape.triangles)
    }

    private func triangles(of id: ObjectID, name: String, place: (SIMD3<Double>) -> SIMD3<Double>) throws -> Shape {
        guard var mesh = meshes[id] else { throw SimulationCacheError("‘\(name)’ has no mesh to collide with. Add geometry, or turn its physics off.") }
        if mesh.faces.contains(where: { $0.cornerCount != 3 }), case .success(let split) = mesh.commitTriangulate() { mesh = split.mesh }
        // Only this variable owns the triangulated copy, and its records are its own memory.
        defer { withExtendedLifetime(mesh) {} }
        let points = mesh.vertices.map { place(SIMD3<Double>(pgVec3d: $0.position)) }
        var indices = [UInt64: Int32](minimumCapacity: points.count)
        for (index, vertex) in mesh.vertices.enumerated() { indices[vertex.id] = Int32(index) }
        let corners = mesh.corners
        var triangles = [SIMD3<Int32>]()
        triangles.reserveCapacity(mesh.faceCount)
        for face in mesh.faces where face.cornerCount >= 3 {
            let start = Int(face.cornerStart)
            for next in 1..<Int(face.cornerCount) - 1 {
                guard let a = indices[corners[start].vertexID], let b = indices[corners[start + next].vertexID],
                      let c = indices[corners[start + next + 1].vertexID] else { continue }
                triangles.append([a, b, c])
            }
        }
        guard !triangles.isEmpty else {
            throw SimulationCacheError("‘\(name)’ has no faces to collide with. Add geometry, or turn its physics off.")
        }
        return Shape(points: points, triangles: triangles)
    }
}
