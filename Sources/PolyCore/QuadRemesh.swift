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
        try check(objectID, in: scene)
        guard let source = scene.objects[objectID], case .mesh(let data) = source.kind else {
            throw PolyCoreError.objectNotFound(objectID)
        }
        if self == .replace {
            var selection = SelectionState()
            selection.selectSingleObject(objectID)
            return .replaceMesh(meshID: data.meshID, newMesh: mesh, label: "Quad Remesh", newSelection: selection)
        }
        let id = MeshID(), names = Set(scene.objects.values.map(\.name))
        var name = source.name + " Retopo", suffix = 1
        while names.contains(name) { name = source.name + String(format: " Retopo.%03d", suffix); suffix += 1 }
        let object = SceneObject(name: name, collectionID: source.collectionID, parentID: source.parentID,
            childOrder: scene.objectOrder.count, transform: source.transform,
            kind: .mesh(MeshObjectData(meshID: id, materialSlots: data.materialSlots)))
        var commands = [DocumentCommand.addObject(object: object, mesh: mesh.clone(withNewID: id), meshName: name)]
        if !scene.effectiveLocked(objectID: objectID) {
            commands.append(.setVisibility(objectIDs: [objectID], viewportVisible: false))
        }
        commands.append(.selectObjects(ids: [object.id]))
        return .batch(commands: commands, label: "Quad Remesh")
    }
}
