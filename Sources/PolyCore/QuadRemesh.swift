import Foundation
import PolyGeometry
import simd

/// What the artist asks for. Lengths and angles refer to the mesh's local frame.
public struct QuadRemeshSettings: Sendable, Hashable {
    public enum Faces: String, CaseIterable, Sendable, Identifiable {
        /// Quads only.
        case pure
        /// Fewer irregular vertices, in exchange for a few percent triangles.
        case dominant
        public var id: Self { self }
        public var title: String { self == .pure ? "Quads Only" : "Mostly Quads" }
    }

    public static let targetRange = 4...2_000_000

    public var targetFaces: Int
    public var faces = Faces.pure
    /// The positive side is remeshed and mirrored, with an edge loop on the plane.
    public var symmetry: Set<Axis3D> = []
    /// Steeper folds become edge lines. Zero turns this off.
    public var sharpAngleDegrees = 40.0
    /// Authored sharp and creased edges become edge lines and keep their marks.
    public var keepMarkedEdges = true
    public var keepMaterialBorders = true
    /// Resample every UV map and keep its seams. Off leaves the UV maps unmapped.
    public var transferUVs = false
    /// 0 gives the smoothest flow, 1 the strongest pull toward curvature.
    public var curvatureAlignment = 0.25
    /// Give painted areas up to four times as many faces per unit area.
    public var maskStrength = 0.0
    /// Optional polyline in the mesh's local frame.
    public var flowGuide: [SIMD3<Double>] = []

    public init(targetFaces: Int = 5_000) { self.targetFaces = targetFaces }

    public func validate() throws {
        guard Self.targetRange.contains(targetFaces) else {
            throw PolyCoreError.invalidOperation("Choose a target between 4 and 2,000,000 faces.")
        }
        guard (0...180).contains(sharpAngleDegrees), (0...1).contains(curvatureAlignment) else {
            throw PolyCoreError.invalidOperation("Use a sharp angle from 0° to 180° and a curvature strength from 0 to 1.")
        }
        guard (0...1).contains(maskStrength) else {
            throw PolyCoreError.invalidOperation("Choose a mask strength from 0 to 1.")
        }
        if !flowGuide.isEmpty {
            guard (2...1025).contains(flowGuide.count), flowGuide.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
                  flowGuide.dropFirst().contains(where: { $0 != flowGuide[0] }) else {
                throw PolyCoreError.invalidOperation("Choose a curve with 2 to 1025 samples and at least one nonzero segment.")
            }
        }
    }

    /// Match the editable curve in scene space, including both parent chains.
    public static func guide(_ id: ObjectID, for target: ObjectID, in scene: DocumentSnapshot) throws -> [SIMD3<Double>] {
        guard id != target, scene.objects[target] != nil, let mesh = scene.objects[id]?.kind.meshData?.meshID,
              case .curve(let curve) = scene.geometrySources[mesh] else {
            throw PolyCoreError.invalidOperation("Select an editable curve to guide the edge flow.")
        }
        let local = scene.worldMatrix(objectID: target).inverse * scene.worldMatrix(objectID: id)
        return try curve.evaluatedVertices().map { local.transformPoint($0.position) }
    }

    /// Scratch memory for admission, from measured peaks.
    func scratchBytes(sourceTriangles: Int) -> Int {
        let cells = faces == .pure ? targetFaces / 4 : targetFaces
        return (sourceTriangles + 20 * cells) * (maskStrength > 0 || !flowGuide.isEmpty ? 950 : 900)
    }

    fileprivate var raw: PGQuadRemeshOptions {
        var axes: UInt32 = 0
        for axis in symmetry { axes |= axis == .x ? 1 : axis == .y ? 2 : 4 }
        return PGQuadRemeshOptions(targetFaces: UInt32(targetFaces), mode: faces == .pure ? PG_QUAD_PURE : PG_QUAD_DOMINANT,
            symmetryAxes: axes, sharpAngle: sharpAngleDegrees * .pi / 180, keepMarkedEdges: keepMarkedEdges,
            keepMaterialBorders: keepMaterialBorders, transferUVs: transferUVs,
            curvatureAlignment: curvatureAlignment, triangleLimit: 0)
    }
}

public struct QuadRemeshResult: Sendable {
    public let mesh: MeshHandle
    public let quadCount: Int
    public let triangleCount: Int
    /// Interior vertices that do not join exactly four edges.
    public let irregularVertexCount: Int
    public let featureEdgeCount: Int
    /// Non-manifold source edges that had to be cut into open borders.
    public let cutEdgeCount: Int
    public let edgeLength: Double

    public var summary: String {
        var text = "\(quadCount) quads"
        if triangleCount > 0 { text += ", \(triangleCount) triangles" }
        text += ", \(irregularVertexCount) irregular vertices"
        if cutEdgeCount > 0 { text += ", \(cutEdgeCount) non-manifold edges cut open" }
        return text
    }
}

public extension MeshHandle {
    /// Rebuild the surface with quads that follow curvature and feature lines.
    /// The same input and settings always give the same mesh. Runs until done on
    /// the calling thread. `progress` returns false to stop, and cancelling the
    /// current task stops it too; both throw `CancellationError`.
    func quadRemesh(_ settings: QuadRemeshSettings, resourceBroker: ResourceBroker = .shared,
                    priority: ResourcePriority = .foreground, documentID: DocumentID? = nil,
                    progress: ((Double) -> Bool)? = nil) throws -> QuadRemeshResult {
        try settings.validate()
        let bytes = settings.scratchBytes(sourceTriangles: max(0, cornerCount - 2 * faceCount))
        let lease = try resourceBroker.acquire(ResourceRequest(cpuScratchBytes: bytes),
                                               priority: priority, documentID: documentID)
        defer { lease.release() }
        var options = settings.raw, report = PGQuadRemeshReport(), diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        var output: PGMeshRef?
        let status = withExtendedLifetime(self) {
            withoutActuallyEscaping(progress ?? { _ in true }) { report_ in
                var step = report_
                return settings.flowGuide.map { PGVec3d($0) }.withUnsafeBufferPointer { guide in
                    withUnsafeMutablePointer(to: &step) { context in
                        pg_mesh_quad_remesh_guided(rawRef, &options, settings.maskStrength, guide.baseAddress, guide.count, { context, fraction in
                            guard !Task.isCancelled else { return false }
                            return context!.assumingMemoryBound(to: ((Double) -> Bool).self).pointee(fraction)
                        }, context, &output, &report, &diagnostics)
                    }
                }
            }
        }
        if status == PG_ERR_CANCELLED { throw CancellationError() }
        guard status == PG_OK, let output else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics), fallback: "Quad remesh failed")
        }
        return QuadRemeshResult(mesh: MeshHandle(takingOwnership: output), quadCount: report.quadCount,
            triangleCount: report.triangleCount, irregularVertexCount: report.irregularVertexCount,
            featureEdgeCount: report.featureEdgeCount, cutEdgeCount: report.cutEdgeCount, edgeLength: report.edgeLength)
    }
}

/// Where a remesh goes in the document. Shared by the app and automation.
public enum QuadRemeshDestination: String, CaseIterable, Sendable, Identifiable {
    /// A separate object in the same place. The source keeps every edit and is hidden.
    case newObject
    /// Replace the source's mesh data.
    case replace
    public var id: Self { self }

    /// Refuse before the expensive part. New vertex IDs would orphan skin
    /// weights, shape keys and multires detail, so those need a new object.
    public func check(_ objectID: ObjectID, in scene: DocumentSnapshot) throws {
        guard let object = scene.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
        guard case .mesh(let data) = object.kind, let mesh = scene.meshes[data.meshID], mesh.faceCount > 0 else {
            throw PolyCoreError.invalidOperation("Choose a mesh object with faces.")
        }
        guard self == .replace else { return }
        guard !scene.effectiveLocked(objectID: objectID) else { throw PolyCoreError.objectLocked(objectID) }
        let bound = scene.objectsUsingMesh(data.meshID).contains {
            guard let user = scene.objects[$0]?.kind.meshData else { return false }
            return user.skinBinding != nil || !user.shapeKeys.isEmpty
        }
        guard !bound, scene.sculpts[data.meshID] == nil else {
            throw PolyCoreError.invalidOperation("Skin weights, shape keys and multires detail are tied to the current vertices. Remesh to a new object instead.")
        }
        guard scene.geometrySources[data.meshID] == nil else {
            throw PolyCoreError.invalidOperation("This mesh is generated from an editable source. Remesh to a new object instead.")
        }
    }

    /// One undo step that publishes `mesh`.
    public func command(for mesh: MeshHandle, objectID: ObjectID, in scene: DocumentSnapshot) throws -> DocumentCommand {
        try publication(for: mesh, objectID: objectID, in: scene).command
    }

    /// Pass the undeformed cage for a live rig, or the evaluated mesh for a baked copy.
    public func publication(for mesh: MeshHandle, objectID: ObjectID, in scene: DocumentSnapshot,
                            transferRig: Bool = true) throws -> (command: DocumentCommand, rig: QuadRemeshRig?) {
        try check(objectID, in: scene)
        guard let source = scene.objects[objectID], case .mesh(let data) = source.kind else {
            throw PolyCoreError.objectNotFound(objectID)
        }
        if self == .replace {
            var selection = SelectionState()
            selection.selectSingleObject(objectID)
            return (.replaceMesh(meshID: data.meshID, newMesh: mesh, label: "Quad Remesh", newSelection: selection), nil)
        }
        let id = MeshID(), names = Set(scene.objects.values.map(\.name))
        var name = source.name + " Retopo", suffix = 1
        while names.contains(name) { name = source.name + String(format: " Retopo.%03d", suffix); suffix += 1 }
        let transfer: QuadRemeshRig?
        if transferRig, let skin = data.skinBinding {
            guard let rig = scene.skeletons[skin.skeletonID], let base = scene.meshes[data.meshID] else {
                throw PolyCoreError.invalidOperation("Restore the original armature and its rest mesh, or turn off Transfer rig.")
            }
            transfer = try QuadRemeshRig(source: data, skin: skin, rig: rig, from: base, to: mesh, id: id, document: scene.documentID)
        } else { transfer = nil }
        // Keep the animated transform and bone attachment on the source. A child
        // at identity inherits both, even when the old skin itself is hidden.
        let object = SceneObject(name: name, collectionID: source.collectionID, parentID: transfer == nil ? source.parentID : objectID,
            childOrder: scene.objectOrder.count, transform: transfer == nil ? source.transform : .identity,
            renderVisible: transfer == nil || source.renderVisible,
            kind: .mesh(transfer?.data ?? MeshObjectData(meshID: id, materialSlots: data.materialSlots)))
        var commands = [DocumentCommand.addObject(object: object, mesh: mesh.clone(withNewID: id), meshName: name)]
        if let transfer {
            if transfer.correctiveCount > 0 { commands.append(.updateSkeleton(skeleton: transfer.skeleton)) }
            commands += transfer.animation(from: objectID, to: object.id, in: scene)
        }
        if !scene.effectiveLocked(objectID: objectID) {
            commands.append(.setVisibility(objectIDs: [objectID], viewportVisible: false))
            if transfer != nil { commands.append(.setRenderIncluded(objectIDs: [objectID], renderVisible: false)) }
        }
        commands.append(.selectObjects(ids: [object.id]))
        return (.batch(commands: commands, label: "Quad Remesh"), transfer)
    }
}

/// The rig channels transferred to a new cage. Every channel samples the same triangle,
/// so a face control, its soft limit and the skin underneath stay registered.
public struct QuadRemeshRig: Sendable {
    public let data: MeshObjectData
    public let skeleton: SkeletonResource
    public let keyIDs: [ShapeKeyID: ShapeKeyID]
    public let correctiveCount: Int

    fileprivate init(source: MeshObjectData, skin: MeshSkinBinding, rig: SkeletonResource,
                     from base: MeshHandle, to cage: MeshHandle, id: MeshID, document: DocumentID) throws {
        try source.shapeKeys.validateShapeKeys()
        try VertexGroup.validate(source.vertexGroups)
        try source.validateShapeAreas()
        try source.validateFaceControls()
        guard skin.weightReport(mesh: base, skeleton: rig).isValid else {
            throw PolyCoreError.invalidOperation("Repair missing or invalid skin weights, or turn off Transfer rig.")
        }
        // The remesher has released its lease by now. Account for the triangle
        // index, projected bindings and worst case growth of nonempty channels.
        let shapes = source.shapeKeys.count { !$0.vertexDeltas.isEmpty }
        let groupsCount = source.vertexGroups.count { !$0.weights.isEmpty }
        let bytes = base.cornerCount * 128 + cage.vertexCount * (256 + 96 * shapes + 24 * groupsCount)
        let lease = try ResourceBroker.shared.acquire(ResourceRequest(cpuScratchBytes: bytes), documentID: document)
        defer { lease.release() }
        let index = try base.makeSurfaceIndex().get()
        let vertices = Dictionary(uniqueKeysWithValues: base.corners.map { ($0.id, $0.vertexID) })
        var binding = MeshSkinBinding(skeletonID: rig.id, useDualQuaternion: skin.useDualQuaternion)
        binding.vertexWeights.reserveCapacity(cage.vertexCount)
        // Only keep correspondences when extra channels use them. Walk one
        // sparse group or shape at a time instead of making a dense matrix.
        struct Mapping {
            let vertex: UInt64
            let ids: SIMD3<UInt64>
            let shares: SIMD3<Double>
        }
        let saveMapping = !source.shapeKeys.isEmpty || !source.vertexGroups.isEmpty
        var samples = [Mapping]()
        if saveMapping { samples.reserveCapacity(cage.vertexCount) }
        for (i, vertex) in cage.vertices.enumerated() {
            if i % 512 == 0 { try Task.checkCancellation() }
            guard let hit = index.nearest(to: SIMD3(pgVec3d: vertex.position)) else {
                throw PolyCoreError.invalidOperation("No skin surface was found for vertex \(vertex.id).")
            }
            var ids = SIMD3<UInt64>.zero, scores = [UInt16: Float]()
            let shares = simd_max(.zero, hit.barycentric)
            for k in 0..<3 {
                guard let id = vertices[hit.cornerIDs[k]], let influence = skin.vertexWeights[id] else {
                    throw PolyCoreError.invalidOperation("The source triangle is missing skin weights.")
                }
                ids[k] = id
                for j in influence.slots where influence.share(j) > 0 {
                    scores[influence.joint(j), default: 0] += influence.share(j) * Float(shares[k])
                }
            }
            // These are new vertices. Locked source bones contribute normally.
            binding.vertexWeights[vertex.id] = try MeshSkinBinding.pack(scores, original: nil, locked: [], room: VertexSkinInfluence.most)
            if saveMapping { samples.append(.init(vertex: vertex.id, ids: ids, shares: shares)) }
        }
        guard binding.weightReport(mesh: cage, skeleton: rig).isValid else {
            throw PolyCoreError.invalidOperation("The projected skin contains invalid weights.")
        }
        let groups = try source.vertexGroups.map { group -> VertexGroup in
            var projected = [UInt64: Float]()
            let weights = group.weights.dictionary
            if !weights.isEmpty {
                for (i, sample) in samples.enumerated() {
                    if i % 2048 == 0 { try Task.checkCancellation() }
                    var value: Float = 0
                    for k in 0..<3 { value += Float(sample.shares[k]) * (weights[sample.ids[k]] ?? 0) }
                    if value > 0 { projected[sample.vertex] = value }
                }
            }
            return VertexGroup(name: group.name, weights: VertexWeights(projected))
        }
        let groupIDs = Dictionary(uniqueKeysWithValues: zip(source.vertexGroups, groups).map { ($0.id, $1.id) })
        var data = MeshObjectData(meshID: id, materialSlots: source.materialSlots, skinBinding: binding,
                                  shapeKeys: source.shapeKeys, faceControls: source.faceControls, blinking: source.blinking,
                                  vertexGroups: groups)
        keyIDs = data.renewShapeKeys()
        for (keyIndex, key) in source.shapeKeys.enumerated() {
            var changes = [UInt64: SIMD3<Double>]()
            if !key.vertexDeltas.isEmpty {
                for (i, sample) in samples.enumerated() {
                    if i % 2048 == 0 { try Task.checkCancellation() }
                    var delta = SIMD3<Double>.zero
                    for k in 0..<3 {
                        if let d = key.vertexDeltas[sample.ids[k]] { delta += d * sample.shares[k] }
                    }
                    if delta != .zero { changes[sample.vertex] = delta }
                }
            }
            data.shapeKeys[keyIndex].vertexDeltas = changes
            if let area = key.area {
                guard let group = groupIDs[area.group] else { throw PolyCoreError.invalidOperation("A shape key has no matching vertex group.") }
                data.shapeKeys[keyIndex].area = ShapeKeyArea(group, inverted: area.inverted)
            }
        }
        try data.shapeKeys.validateShapeKeys()
        self.data = data
        var copy = rig
        copy.copyCorrectives(keyIDs)
        skeleton = copy
        correctiveCount = (copy.rigAuthoring?.correctives.count ?? 0) - (rig.rigAuthoring?.correctives.count ?? 0)
    }

    fileprivate func animation(from source: ObjectID, to target: ObjectID, in scene: DocumentSnapshot) -> [DocumentCommand] {
        guard !keyIDs.isEmpty else { return [] }
        var result = [DocumentCommand]()
        for clip in scene.clips.values.sorted(by: { $0.id < $1.id }) {
            var tracks = [AnimationTrack](), action = clip.action
            for track in clip.tracks {
                guard case .shapeKeyWeight(source, let old) = track.target, let new = keyIDs[old], !track.keyframes.isEmpty else { continue }
                let mapped = track.copied(to: .shapeKeyWeight(target, new), channel: clip.action?.channels.first { $0.trackID == track.id }) { _ in .zero }
                tracks.append(mapped.track)
                if let channel = mapped.channel { action?.channels.append(channel) }
            }
            if !tracks.isEmpty { result.append(.setMotionKeys(clipID: clip.id, tracks: tracks)) }
            if action != clip.action { result.append(.setAction(clipID: clip.id, settings: action)) }
        }
        if let animation = scene.propertyAnimation, let old = scene.objects[source]?.kind.meshData {
            let sliders = Dictionary(uniqueKeysWithValues: zip(old.faceControls, data.faceControls).map { ($0.id, $1.id) })
            let face = FigureCopies.Face(copy: target, shapes: keyIDs, sliders: sliders)
            var mapping = FigureCopies(), edited = scene
            mapping.faces[source] = face
            for clip in scene.clips.keys { mapping.clips[clip] = clip }
            edited.copyFaceMotion(of: mapping, from: scene)
            for driver in animation.drivers where driver.target.owner == source.rawValue {
                guard let path = face.path(driver.target) else { continue }
                let variables = driver.variables.mapValues { input in
                    input.owner == source.rawValue ? (face.path(input) ?? input) : input
                }
                edited.propertyAnimation?.drivers.append(.init(target: path, expression: driver.expression, variables: variables))
            }
            if edited.propertyAnimation != animation { result.append(.setPropertyAnimation(edited.propertyAnimation)) }
        }
        return result
    }
}
