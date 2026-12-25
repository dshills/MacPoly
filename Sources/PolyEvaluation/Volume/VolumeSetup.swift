import CryptoKit
import Foundation
import PolyCore
import simd

/// What a smoke bake reads from a document: its settings, and the shape and motion of its emitters and obstacles.
struct VolumeSetup {
    let id: ObjectID
    let snapshot: DocumentSnapshot
    let volume: SceneVolume
    let settings: GasSettings
    let dimensions: SIMD3<Int32>
    /// Physics keeps the rules for what places and shapes an object, so they are shared. Its own settings play no part.
    let scene: PhysicsSetup

    /// The clip that plays, including one that physics solved.
    var clipID: ClipID? { scene.source?.id }
    var fps: Double { scene.source?.preciseFPS ?? 24 }
    var emitters: [GasEmitter] { settings.emitters.filter(\.isEnabled) }
    var obstacles: [GasObstacle] { settings.obstacles.filter(\.isEnabled) }
    var sources: [ObjectID] { emitters.map(\.objectID) + obstacles.map(\.objectID) }

    init(_ id: ObjectID, in snapshot: DocumentSnapshot) throws {
        guard let volume = snapshot.objects[id]?.volume, let settings = volume.simulation, let dimensions = volume.dimensions else {
            throw SimulationCacheError("Only smoke and fire are baked. Pick one of those.")
        }
        self.id = id
        self.snapshot = snapshot
        self.volume = volume
        self.settings = settings
        self.dimensions = dimensions
        scene = PhysicsSetup(snapshot, sourceClipID: snapshot.renderSettings.activeClipID)
    }

    // MARK: Problems

    func problems() -> [PhysicsProblem] {
        var result = [PhysicsProblem]()
        func add(_ message: String, about object: ObjectID? = nil, warning: Bool = false) {
            result.append(.init(objectID: object ?? id, message: message, isWarning: warning))
        }
        do { try snapshot.validateVolumes() } catch { add(error.localizedDescription) }
        let listed = emitters.map { ($0.objectID, $0.name, "emitter") } + obstacles.map { ($0.objectID, $0.name, "obstacle") }
        for (source, known, word) in listed {
            guard let object = snapshot.objects[source] else {
                add("The \(word) \(known.map { "‘\($0)’" } ?? "of this volume") is missing. Remove it from the list, or pick another object.")
                continue
            }
            let name = "‘\(object.name)’"
            guard let data = object.kind.meshData else {
                add("\(name) has no mesh, so it cannot be an \(word). Pick a mesh object.", about: source)
                continue
            }
            if !snapshot.belongsToSelectedScene(source) {
                add("\(name) is in another scene, so it cannot be an \(word) here. Pick an object of this scene.", about: source)
            }
            if data.geometryGraph == nil, snapshot.meshes[data.meshID]?.faceCount ?? 0 == 0 {
                add("\(name) has no faces, so it cannot be an \(word). Add geometry, or pick another object.", about: source)
            }
        }
        if emitters.isEmpty { add("Nothing gives off smoke yet. Pick a mesh as an emitter.") }
        if emitters.contains(where: { $0.fuel > 0 }), settings.burn == 0 {
            add("An emitter gives off fuel, but Burn is 0, so nothing burns.", warning: true)
        }
        do {
            var sampler = sampler(placing: [id])
            _ = try box(at: settings.startFrame, sampler.sample(scene.tick(settings.startFrame)))
        } catch { add(error.localizedDescription) }
        return result
    }

    // MARK: Places

    private func placing(_ ids: [ObjectID]) -> Set<ObjectID> { scene.closure(ids, following: scene.holders) }

    func sampler(placing ids: [ObjectID]) -> PhysicsSampler { PhysicsSampler(scene.trimmed(to: placing(ids)), clipID: clipID) }

    /// Where the box is. Throws when it has no size, because then nothing can be placed inside it.
    func box(at frame: Int, _ sample: PhysicsSampler.Sample) throws -> simd_double4x4 {
        guard let world = sample.worlds[id], world.isFinite, abs(simd_determinant(world.upperLeft3x3)) > 1e-18, world.inverse.isFinite else {
            throw SimulationCacheError("‘\(snapshot.objects[id]?.name ?? "?")’ has no size at frame \(frame). Reset its scale.")
        }
        return world
    }

    // MARK: Digest

    /// Covers the evaluated shapes and motion as seen from the box, the settings and nothing else. Objects count by their
    /// place in the lists, never by ID or name, so that a copy of the smoke with its emitters keeps its bake.
    func digest() throws -> String {
        var feed = VolumeDigest()
        feed.text("gas 1 \(dimensions) \(fps)")
        feed.exact([volume.size.x, volume.size.y, volume.size.z])
        var plain = settings
        (plain.emitters, plain.obstacles) = ([], [])
        try feed.value(plain)
        let nobody = ObjectID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
        for var emitter in emitters {
            (emitter.objectID, emitter.name) = (nobody, nil)
            try feed.value(emitter)
        }
        feed.text("obstacles \(obstacles.count)")

        // Shapes. What bends one of them is placed as well.
        var placed = sources, seen = Set<ObjectID>()
        var next = 0
        while next < placed.count {
            let object = placed[next]
            next += 1
            guard seen.insert(object).inserted else { feed.text("again"); continue }
            feed.text("object \(feed.number(object.rawValue))")
            try feedShape(object, to: &feed)
            placed += scene.shapers(of: object).filter { snapshot.objects[$0] != nil }
        }
        try feedShapeMotion(seen, to: &feed)
        // What a node graph reads in its own space may stand anywhere.
        let counting = Set(sources).union(seen.flatMap { object in
            let others = snapshot.placedShapers(of: object)
            return others.isEmpty ? [] : others + [object]
        })
        placed.removeAll { snapshot.objects[$0] != nil && !counting.contains($0) }

        let ids = placing([id] + placed)
        var sampler = sampler(placing: [id] + placed)
        var last = [Double]()
        for frame in scene.isAnimated(ids) ? settings.startFrame...settings.endFrame : settings.startFrame...settings.startFrame {
            try Task.checkCancellation()
            let sample = try sampler.sample(scene.tick(frame)), box = try box(at: frame, sample), inverse = box.inverse
            // The box may stand anywhere, but its scale and what is up for it change the result.
            var places = Self.rounded(box, columns: 3)
            for object in placed {
                guard let world = sample.worlds[object] else { places.append(.infinity); continue }
                places += Self.rounded(inverse * world, columns: 4)
            }
            // A clip that moves nothing here leaves the digest alone.
            guard places != last else { continue }
            feed.text("frame \(frame - settings.startFrame)")
            feed.exact(places)
            last = places
        }
        return feed.finish()
    }

    /// Moving everything together leaves rounding errors, which must not count as a change.
    private static func rounded(_ m: simd_double4x4, columns: Int) -> [Double] {
        (0..<columns).flatMap { column in (0..<3).map { (m[column][$0] * 1e7).rounded() + 0 } }
    }

    private func feedShape(_ id: ObjectID, to feed: inout VolumeDigest) throws {
        guard let object = snapshot.objects[id] else { return feed.text("missing") }
        if let curve = snapshot.curveSource(for: id) { try feed.value(curve) }
        guard let data = object.kind.meshData, let mesh = snapshot.meshes[data.meshID] else { return feed.text("no mesh") }
        feed.text(PhysicsSetup.geometryDigest(mesh))
        if let clipID, let motion = snapshot.meshMotion(for: id, clipID: clipID) {
            feed.text("motion " + motion.digest)
        } else if let cache = snapshot.meshCaches[id], cache.isPlaying {
            // Recorded points stand in for a solved motion. Their name changes nothing.
            feed.text("recorded \(cache.motion.digest) \(cache.delay) \(cache.speed) \(cache.repeats)")
        }
        guard !PhysicsShapeReader.isPlain(object, in: snapshot) else { return }
        if let sculpt = snapshot.sculpts[data.meshID] { try feed.value(sculpt.record) }
        if let graph = data.geometryGraph { try feed.value(graph) }
        for modifier in data.modifiers where modifier.enabled { try feed.value(modifier.kind) }
        // These dictionaries have no order of their own.
        for key in data.shownShapeKeys() {
            feed.text("key \(feed.number(key.id.rawValue)) \(key.weight)")
            for vertex in key.vertexDeltas.keys.sorted() { feed.text("\(vertex) \(key.vertexDeltas[vertex]!)") }
        }
        guard let skin = data.skinBinding, let rig = snapshot.skeletons[skin.skeletonID] else { return }
        feed.text("rig \(feed.number(rig.id.rawValue)) \(skin.useDualQuaternion)")
        try feed.value(rig.joints)
        for joint in rig.joints { if let pose = rig.poseOverrides[joint.id] { feed.text("pose \(feed.number(joint.id.rawValue))"); try feed.value(pose) } }
        for vertex in skin.vertexWeights.keys.sorted() { feed.text("\(vertex)"); try feed.value(skin.vertexWeights[vertex]!) }
        try feed.value(rig.ikConstraints)
        if let authoring = rig.rigAuthoring { try feed.value(authoring) }
    }

    /// Keys of bones and shape keys, and properties that bend the shapes. Motion of whole objects is sampled instead.
    private func feedShapeMotion(_ shapes: Set<ObjectID>, to feed: inout VolumeDigest) throws {
        let bent = shapes.filter { snapshot.objects[$0].map { !PhysicsShapeReader.isPlain($0, in: snapshot) } ?? false }
        let rigs = Set(bent.compactMap { snapshot.objects[$0]?.kind.meshData?.skinBinding?.skeletonID })
        if !bent.isEmpty, let source = scene.source {
            let clips = [source.id] + (source.action?.layers.flatMap { $0.strips.map(\.clipID) } ?? []) + snapshot.ownClips(behind: shapes, while: source)
            var seen = Set<ClipID>()
            for clip in clips.compactMap({ seen.insert($0).inserted ? snapshot.clips[$0] : nil }) {
                let tracks = clip.tracks.filter { track in
                    switch track.target {
                    case .shapeKeyWeight(let object, _): bent.contains(object)
                    case .jointTranslation(let rig, _), .jointRotation(let rig, _), .jointScale(let rig, _): rigs.contains(rig)
                    default: false
                    }
                }
                guard !tracks.isEmpty else { continue }
                feed.text("clip \(feed.number(clip.id.rawValue)) \(clip.preciseFPS) \(clip.startFrame) \(clip.endFrame)")
                for track in tracks {
                    try feed.value(track.target)
                    feed.text(track.extrapolation.rawValue)
                    for key in track.keyframes { try feed.value(key) }
                    if let channel = clip.action?.channels.first(where: { $0.trackID == track.id }) { try feed.value(channel) }
                }
            }
            if let action = source.action, !action.layers.isEmpty { try feed.value(action.layers) }
        }
        if let animation = snapshot.propertyAnimation, !animation.isEmpty {
            // A driver reaches the bake when it writes to something that shapes a mesh.
            let owners = Set(bent.map(\.rawValue)).union(rigs.map(\.rawValue))
            for curve in animation.curves where owners.contains(curve.target.owner) && curve.clipID == clipID { try feed.value(curve) }
            for driver in animation.drivers where owners.contains(driver.target.owner) { try feed.value(driver) }
        }
    }
}

/// Feeds values to a digest with every ID replaced by the order in which it first turns up.
struct VolumeDigest {
    private var hash = SHA256()
    private var numbers = [UUID: Int]()

    mutating func number(_ id: UUID) -> Int {
        if let known = numbers[id] { return known }
        numbers[id] = numbers.count
        return numbers.count - 1
    }

    mutating func text(_ text: String) { hash.update(data: Data((text + "\u{0}").utf8)) }

    mutating func exact(_ values: [Double]) { values.withUnsafeBytes { hash.update(bufferPointer: $0) } }

    mutating func value(_ value: some Encodable) throws {
        let bytes = [UInt8](try SimulationIdentity.encode(value))
        var plain = Data(capacity: bytes.count), index = 0
        while index < bytes.count {
            // An ID is a quoted string of 36 characters with dashes in fixed places.
            if bytes[index] == 34, index + 37 < bytes.count, bytes[index + 37] == 34, bytes[index + 9] == 45, bytes[index + 14] == 45,
               let id = UUID(uuidString: String(decoding: bytes[index + 1..<index + 37], as: UTF8.self)) {
                plain.append(contentsOf: "#\(number(id))".utf8)
                index += 38
            } else {
                plain.append(bytes[index])
                index += 1
            }
        }
        plain.append(0)
        hash.update(data: plain)
    }

    consuming func finish() -> String { hash.finalize().hexText }
}
