import Foundation
import PolyCore
import PolyGeometry
import simd

/// Turns authored detail levels and collision into ordinary scene objects on a
/// temporary copy, so each format writer only translates names and records.
public struct GameAssetRealization: Sendable {
    public struct Level: Sendable {
        public let objectID: ObjectID
        public let screenCoverage: Double
    }
    public struct Collision: Sendable {
        public let objectID: ObjectID
        public let shape: CollisionShape
    }
    public struct Asset: Sendable {
        public var levels = [Level]()
        public var cullCoverage = 0.0
        public var collisions = [Collision]()
    }

    public enum Role: Sendable, Equatable {
        /// `index` counts from one because the owner is level zero.
        case level(owner: ObjectID, index: Int)
        case collision(owner: ObjectID, index: Int)

        public var owner: ObjectID {
            switch self { case .level(let id, _), .collision(let id, _): return id }
        }
    }

    public private(set) var snapshot: DocumentSnapshot
    public private(set) var assets = [ObjectID: Asset]()
    public private(set) var roles = [ObjectID: Role]()
    /// Authored objects that were folded into an asset and no longer stand alone.
    public private(set) var consumed = Set<ObjectID>()
    public private(set) var warnings = [DiagnosticItem]()
    public private(set) var errors = [DiagnosticItem]()
    /// Owners whose mesh changed after their hulls were fitted.
    public private(set) var outdated = Set<ObjectID>()
    /// Owners that look different from their far-away pictures.
    public private(set) var outdatedPictures = Set<ObjectID>()
    private var unlitMaterials = [MaterialID: MaterialID]()

    /// - Parameter collisionBesideOwner: Place collision next to the owner instead of below it.
    ///   Unreal only matches collision that shares the render mesh's parent.
    public init(_ source: DocumentSnapshot, owners: Set<ObjectID>, collisionBesideOwner: Bool = false,
                evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) {
        snapshot = source
        let hosts = source.objectOrder.filter { owners.contains($0) && source.objects[$0]?.gameAsset?.hasParts == true }
        guard !hosts.isEmpty else { return }
        var needed = Set(hosts)
        for id in hosts { needed.formUnion(source.objects[id]?.gameAsset?.sourceObjectIDs ?? []) }
        let evaluated = Self.restMeshes(needed, in: source, evaluator: evaluator)
        for id in hosts {
            guard let owner = source.objects[id], let spec = owner.gameAsset, let data = owner.kind.meshData else { continue }
            guard let base = evaluated[id], base.faceCount > 0 else {
                fail(owner, "Detail levels and collision need one evaluated mesh. Realize instances or repair its modifiers.")
                continue
            }
            var asset = Asset(cullCoverage: spec.cullCoverage)
            for (offset, level) in spec.levels.enumerated() {
                do {
                    let object = try makeLevel(level, index: offset + 1, owner: owner, data: data, base: base,
                                               evaluated: evaluated, source: source)
                    asset.levels.append(Level(objectID: object.id, screenCoverage: level.screenCoverage))
                    roles[object.id] = .level(owner: id, index: offset + 1)
                } catch { fail(owner, "LOD\(offset + 1): \(error.localizedDescription)") }
            }
            if spec.hasOutdatedHulls(for: base) {
                outdated.insert(id)
                warn(owner, "changed after its collision was fitted. Fit it again with the round arrow in Game Asset, or with game_asset_hollow.")
            }
            if spec.hasFarPicture, FarPictureMaker.isOutdated(id, in: source, evaluator: evaluator) {
                outdatedPictures.insert(id)
                warn(owner, "changed after its far-away picture was drawn. Draw it again with the round arrow in Game Asset, or with game_asset_far_picture.")
            }
            let around = spec.collisions.contains(where: \.followsMesh) ? Self.points(base) : []
            for (offset, stored) in spec.collisions.enumerated() {
                let shape = stored.refitted(to: around)
                do {
                    let object = try makeCollision(shape, owner: owner, base: base, evaluated: evaluated,
                                                   source: source, beside: collisionBesideOwner)
                    asset.collisions.append(Collision(objectID: object.id, shape: shape))
                    roles[object.id] = .collision(owner: id, index: offset)
                } catch { fail(owner, "\(shape.geometry.displayName) collision: \(error.localizedDescription)") }
            }
            consumed.formUnion(spec.sourceObjectIDs)
            assets[id] = asset
        }
        // Keep generated objects directly after their owner for stable output.
        snapshot.objectOrder = snapshot.objectOrder.flatMap { id -> [ObjectID] in
            guard let asset = assets[id] else { return [id] }
            return [id] + asset.levels.map(\.objectID) + asset.collisions.map(\.objectID)
        }
    }

    /// For targets that derive their own levels. The sources stay consumed.
    public mutating func removeLevels() {
        let removed = Set(assets.values.flatMap { $0.levels.map(\.objectID) })
        for id in removed {
            snapshot.objects[id] = nil
            roles[id] = nil
        }
        snapshot.objectOrder.removeAll(where: removed.contains)
        for id in snapshot.collections.keys { snapshot.collections[id]?.objectIDs.removeAll(where: removed.contains) }
        for id in assets.keys { assets[id]?.levels = [] }
    }

    /// Shape weights animate per key, so every level repeats its owner's channels.
    public func mirroringShapeChannels(_ clip: AnimationClip) -> AnimationClip {
        guard !assets.isEmpty else { return clip }
        var result = clip
        let present = Set(clip.tracks.map(\.target))
        for track in clip.tracks {
            guard case .shapeKeyWeight(let id, let key) = track.target else { continue }
            for level in assets[id]?.levels ?? []
                where snapshot.objects[level.objectID]?.kind.meshData?.shapeKeys.contains(where: { $0.id == key }) == true {
                let target = TrackTarget.shapeKeyWeight(level.objectID, key)
                if present.contains(target) { continue }
                result.tracks.append(AnimationTrack(target: target, keyframes: track.keyframes, extrapolation: track.extrapolation))
            }
        }
        return result
    }

    /// Full-quality meshes in the rest pose. Skins and shapes are transferred
    /// separately, so later evaluation can still deform every level.
    static func restMeshes(_ needed: Set<ObjectID>, in source: DocumentSnapshot, evaluator: SceneEvaluator, quality: EvaluationQuality = .full) -> [ObjectID: MeshHandle] {
        var rest = source
        rest.renderSettings.activeClipID = nil
        rest.propertyAnimation = nil
        for id in needed {
            guard var object = rest.objects[id], case .mesh(var data) = object.kind else { continue }
            data.skinBinding = nil
            data.shapeKeys = []
            object.kind = .mesh(data)
            // Sources are often hidden, which must not change the result.
            object.renderVisible = true
            object.viewportVisible = true
            rest.objects[id] = object
            var collection: CollectionID? = object.collectionID
            while let current = collection, var node = rest.collections[current], !(node.renderVisible && node.viewportVisible) || node.parentID != nil {
                node.renderVisible = true
                node.viewportVisible = true
                rest.collections[current] = node
                collection = node.parentID
            }
        }
        let packet = evaluator.evaluate(snapshot: rest, clipID: nil, frame: 0, quality: quality)
        var result = [ObjectID: MeshHandle]()
        for instance in packet.instances where needed.contains(instance.objectID) && !instance.hasInvalidModifier {
            result[instance.objectID] = packet.meshes[instance.contentKey]?.meshHandle.withoutFolds
        }
        return result
    }

    /// Points of the evaluated mesh at rest, for fitting collision to it.
    public static func restPoints(of id: ObjectID, in source: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) throws -> [SIMD3<Double>] {
        guard let mesh = restMeshes([id], in: source, evaluator: evaluator)[id], mesh.vertexCount > 0 else {
            throw PolyCoreError.invalidOperation("The object has no evaluated mesh.")
        }
        return points(mesh)
    }

    private static func points(_ mesh: MeshHandle) -> [SIMD3<Double>] {
        withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
    }

    /// Whether the mesh changed after the object's hulls were fitted.
    public static func hasOutdatedHulls(_ id: ObjectID, in source: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) -> Bool {
        guard let spec = source.objects[id]?.gameAsset, spec.hullsFittedTo != nil, spec.hasFittedHulls,
              let mesh = restMeshes([id], in: source, evaluator: evaluator)[id] else { return false }
        return spec.hasOutdatedHulls(for: mesh)
    }

    /// Turns a generated level into a mesh object beside its owner that can be edited by hand.
    public static func editableLevel(_ levelID: UUID, of owner: ObjectID, in source: DocumentSnapshot,
                                     evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) throws -> DocumentCommand {
        guard let host = source.objects[owner], var spec = host.gameAsset, let index = spec.levels.firstIndex(where: { $0.id == levelID }),
              case .reduced = spec.levels[index].source else {
            throw PolyCoreError.invalidOperation("Choose a generated detail level.")
        }
        var single = source
        single.objects[owner]?.gameAsset = GameAssetSpec(levels: [spec.levels[index]])
        let realized = GameAssetRealization(single, owners: [owner], evaluator: evaluator)
        guard realized.errors.isEmpty, let made = realized.assets[owner]?.levels.first?.objectID,
              let level = realized.snapshot.objects[made], var data = level.kind.meshData, let mesh = realized.snapshot.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation(realized.errors.first?.message ?? "The level could not be generated.")
        }
        data.renewShapeKeys()
        var place = host.transform
        let world = source.worldMatrix(objectID: owner), bounds = mesh.bounds.transformed(by: world)
        let aside = SIMD3((bounds.max.x - bounds.min.x) * 1.25 * Double(index + 1), 0, 0)
        let parent = host.parentID.map { source.worldMatrix(objectID: $0) } ?? matrix_identity_double4x4
        let offset = parent.inverse * SIMD4(aside, 0)
        place.translation += SIMD3(offset.x, offset.y, offset.z)
        let object = SceneObject(name: "\(host.name)_LOD\(index + 1)", collectionID: host.collectionID, parentID: host.parentID,
                                 transform: place, kind: .mesh(data))
        spec.levels[index].source = .authored(object.id)
        return .batch(commands: [.addObject(object: object, mesh: mesh, meshName: object.name), .setGameAsset(objectID: owner, spec: spec)],
                      label: "Make Detail Level Editable")
    }

    private mutating func fail(_ owner: SceneObject, _ message: String) {
        errors.append(DiagnosticItem(code: "GAME_ASSET_INVALID", severity: .error, message: "‘\(owner.name)’ \(message)",
            targetEntity: owner.id.uuidString, suggestedAction: "Edit Game Asset on the object, or author this level or shape by hand."))
    }

    private mutating func warn(_ owner: SceneObject, _ message: String) {
        // Every level or shape can raise the same remark about its owner.
        let text = "‘\(owner.name)’ \(message)", entity = owner.id.uuidString
        guard !warnings.contains(where: { $0.message == text && $0.targetEntity == entity }) else { return }
        warnings.append(DiagnosticItem(code: "GAME_ASSET_CHECK", severity: .warning, message: text, targetEntity: entity))
    }

    private mutating func insert(_ mesh: MeshHandle, name: String, owner: SceneObject, transform: Transform,
                                 data: MeshObjectData, beside: Bool = false) -> SceneObject {
        let object = SceneObject(
            name: name, collectionID: owner.collectionID, parentID: beside ? owner.parentID : owner.id,
            childOrder: beside ? owner.childOrder : 1_000_000, transform: transform,
            viewportVisible: owner.viewportVisible, renderVisible: owner.renderVisible, kind: .mesh(data),
            constraints: beside ? owner.constraints : [])
        snapshot.meshes[data.meshID] = mesh
        snapshot.meshNames[data.meshID] = name
        snapshot.objects[object.id] = object
        snapshot.collections[owner.collectionID]?.objectIDs.append(object.id)
        return object
    }

    /// The material without its baked light, once for all levels that need it.
    private mutating func unlit(_ material: MaterialResource) -> MaterialID {
        if let known = unlitMaterials[material.id] { return known }
        let copy = material.withoutBakedLight.copied(id: MaterialID(), name: "\(material.name) Unlit")
        snapshot.materials[copy.id] = copy
        unlitMaterials[material.id] = copy.id
        return copy.id
    }

    private mutating func makeLevel(_ level: DetailLevel, index: Int, owner: SceneObject, data: MeshObjectData, base: MeshHandle,
                                    evaluated: [ObjectID: MeshHandle], source: DocumentSnapshot) throws -> SceneObject {
        let id = MeshID(), name = "\(owner.name)_LOD\(index)"
        let mesh: MeshHandle
        var result = MeshObjectData(meshID: id, materialSlots: data.materialSlots, modifiers: [])
        var transform = Transform.identity
        switch level.source {
        case .reduced(let ratio, let preserve):
            let extra = Set(base.uvLayers.map(\.id)).subtracting([base.renderUVLayerID])
            // Baked light belongs to the exact shape it was traced on.
            for (slot, material) in data.materialSlots.enumerated() {
                guard let material, let lit = source.materials[material], lit.bakedLight != nil else { continue }
                result.materialSlots[slot] = unlit(lit)
                warn(owner, "LOD\(index) has no baked light. To light it, choose Make Editable for this level and bake that object too.")
            }
            if base.hasPointLight { warn(owner, "LOD\(index) has no baked light in its points. To light it, choose Make Editable for this level and bake that object too.") }
            let used = Set(data.materialSlots.compactMap { $0.flatMap { source.materials[$0] } }
                .flatMap { $0.withoutBakedLight.allTextureBindings.compactMap(\.uvLayerID) })
            // Reduction carries the active map into the new mesh's only layer, which is map 0.
            guard base.renderUVLayerID == base.activeUVLayerID,
                  used.isEmpty || (used == [0] && base.activeUVLayerID == 0) else {
                throw PolyCoreError.invalidOperation("Reduction keeps one UV map. Make the render map active and unlink texture-specific maps, or author this level.")
            }
            if !extra.isEmpty || !base.colorLayers.isEmpty {
                warn(owner, "LOD\(index) keeps only the active UV map. Extra UV and color layers stay on LOD0.")
            }
            mesh = try base.decimateQEM(targetRatio: ratio, preserveBoundaries: preserve).get().clone(withNewID: id)
            if mesh.faceCount == 0 { throw PolyCoreError.invalidOperation("Nothing is left at this ratio.") }
            let before = base.corners.count - 2 * base.faceCount, after = mesh.corners.count - 2 * mesh.faceCount
            if Double(after) > Double(before) * min(1, ratio * 1.25) + 4 {
                warn(owner, "LOD\(index) stopped at \(after) of \(before) triangles. Open edges or small parts limit further reduction.")
            }
        case .authored(let sourceID):
            guard let other = source.objects[sourceID], let otherData = other.kind.meshData, let handle = evaluated[sourceID] else {
                throw PolyCoreError.invalidOperation("The authored object has no usable mesh.")
            }
            mesh = handle.clone(withNewID: id)
            result.materialSlots = otherData.materialSlots
            result.skinBinding = otherData.skinBinding
            // Shapes pair by name so that the owner's animation drives both meshes.
            result.shapeKeys = otherData.shownShapeKeys().map { key in
                guard let match = data.shapeKeys.first(where: { $0.name == key.name }) else { return key }
                return ShapeKey(id: match.id, name: key.name, weight: match.weight, vertexDeltas: key.vertexDeltas, range: match.range,
                                isMuted: match.isMuted, isSolo: match.isSolo)
            }
            // Share the pivot, but honor scale that was never applied to the mesh.
            transform.scale = other.transform.scale / owner.transform.scale
            let old = base.bounds, new = mesh.bounds.transformed(by: transform.matrix)
            let size = simd_length(old.max - old.min)
            if level.picture == nil, simd_distance((old.min + old.max) / 2, (new.min + new.max) / 2) > size * 0.25
                || abs(simd_length(new.max - new.min) - size) > size * 0.25 {
                warn(owner, "LOD\(index) from ‘\(other.name)’ differs in size or pivot. Apply its transform so both meshes share one origin.")
            }
        }
        if let binding = data.skinBinding, result.skinBinding == nil {
            guard var skeleton = source.skeletons[binding.skeletonID] else {
                throw PolyCoreError.invalidOperation("The skeleton is missing.")
            }
            // Locks protect hand painting. This is a fresh binding.
            skeleton.rigAuthoring = nil
            result.skinBinding = try MeshSkinBinding(skeletonID: skeleton.id, vertexWeights: [:], useDualQuaternion: binding.useDualQuaternion)
                .transferringWeights(from: binding, sourceMesh: base, sourceWorld: matrix_identity_double4x4,
                                     to: mesh, world: transform.matrix, skeleton: skeleton)
        }
        if !data.shapeKeys.isEmpty, result.shapeKeys.isEmpty {
            result.shapeKeys = try Self.transfer(data.shownShapeKeys(), from: base, to: mesh, scale: transform.scale)
        }
        return insert(mesh, name: name, owner: owner, transform: transform, data: result)
    }

    private static func transfer(_ shapes: [ShapeKey], from base: MeshHandle, to mesh: MeshHandle,
                                 scale: SIMD3<Double>) throws -> [ShapeKey] {
        let index = try base.makeSurfaceIndex().get()
        let vertex = Dictionary(uniqueKeysWithValues: base.corners.map { ($0.id, $0.vertexID) })
        var samples = [(id: UInt64, sources: [(UInt64, Double)])]()
        for v in mesh.vertices {
            guard let hit = index.nearest(to: SIMD3(pgVec3d: v.position) * scale) else { continue }
            samples.append((v.id, (0..<3).compactMap { k in vertex[hit.cornerIDs[k]].map { ($0, max(0, hit.barycentric[k])) } }))
        }
        return shapes.map { shape in
            var copy = shape
            copy.vertexDeltas = [:]
            for sample in samples {
                let delta = sample.sources.reduce(SIMD3<Double>.zero) { $0 + (shape.vertexDeltas[$1.0] ?? .zero) * $1.1 } / scale
                if simd_length_squared(delta) > 1e-20 { copy.vertexDeltas[sample.id] = delta }
            }
            return copy
        }
    }

    private mutating func makeCollision(_ shape: CollisionShape, owner: SceneObject, base: MeshHandle, evaluated: [ObjectID: MeshHandle],
                                        source: DocumentSnapshot, beside: Bool) throws -> SceneObject {
        let id = MeshID()
        let mesh = try shape.polygons {
            guard let other = shape.geometry.sourceObjectID else { return base }
            guard let handle = evaluated[other] else { throw PolyCoreError.invalidOperation("The authored object has no usable mesh.") }
            // Proxies are modelled in place around the owner.
            let relative = source.worldMatrix(objectID: owner.id).inverse * source.worldMatrix(objectID: other)
            guard relative.isFinite else { throw PolyCoreError.invalidOperation("The owner has a degenerate scale.") }
            // Records borrow the mesh's memory.
            return try withExtendedLifetime(handle) {
                var counts = [UInt32](), corners = [UInt32]()
                let slot = Dictionary(uniqueKeysWithValues: handle.vertices.enumerated().map { ($1.id, UInt32($0)) })
                let mirrored = simd_determinant(relative) < 0
                for face in handle.faces {
                    let ring = (0..<Int(face.cornerCount)).compactMap { slot[handle.corners[Int(face.cornerStart) + $0].vertexID] }
                    counts.append(UInt32(ring.count))
                    corners += mirrored ? Array(ring.reversed()) : ring
                }
                return try MeshHandle.buildFromRaw(positions: handle.vertices.map { relative.transformPoint(SIMD3(pgVec3d: $0.position)) },
                                                   faceCornerCounts: counts, faceVertexIndices: corners).get().mesh
            }
        }
        let axes = source.worldMatrix(objectID: owner.id)
        let lengths = [axes.columns.0, axes.columns.1, axes.columns.2].map { simd_length($0) }
        if let low = lengths.min(), let high = lengths.max(), high - low > high * 1e-4 {
            switch shape.geometry {
            case .sphere, .capsule: warn(owner, "has non-uniform scale. Engines cannot stretch \(shape.geometry.displayName.lowercased()) collision. Apply Scale first.")
            default: break
            }
        }
        if owner.kind.meshData?.skinBinding != nil {
            warn(owner, "is skinned. Its collision stays in the rest pose. Engines expect per-bone physics on characters.")
        }
        return insert(mesh.clone(withNewID: id), name: "\(owner.name)_Collision", owner: owner, transform: beside ? owner.transform : .identity,
                      data: MeshObjectData(meshID: id, materialSlots: [], modifiers: []), beside: beside)
    }
}
