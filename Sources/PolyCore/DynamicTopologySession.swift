import Foundation
import simd
import PolyGeometry

/// A single authoring stroke. The input stays immutable until the caller
/// publishes finish() through one replaceMesh transaction. A rejected dab
/// leaves the last preview and cumulative edit counters intact.
public final class DynamicTopologySession {
    public let detailSize: Double
    public private(set) var splitCount = 0
    public private(set) var collapseCount = 0
    private let resourceBroker: ResourceBroker
    private let documentID: DocumentID?
    private var current: MeshHandle?
    private let base: MeshHandle
    var options: SculptStrokeOptions?
    var up: SIMD3<Double>?
    // One entry for each radial copy.
    private var strokes: [Int: PGSculptStrokeState] = [:]
    // Layer, Pose and Face Set need the same points from start to end, so they keep one session and add no detail.
    private var held: SculptSessionHandle?

    public init(mesh: MeshHandle, detailSize: Double,
                resourceBroker: ResourceBroker = .shared, documentID: DocumentID? = nil) throws {
        guard !mesh.isReadOnlyPreview, mesh.faceCount > 0, mesh.validate().isValid else {
            throw PolyCoreError.invalidOperation("Dynamic topology requires an editable polygon surface.")
        }
        guard detailSize.isFinite, detailSize > 1e-8 else {
            throw PolyCoreError.invalidOperation("Choose a finite object-space edge length above 0.00000001.")
        }
        self.detailSize = detailSize
        self.current = mesh
        self.base = mesh
        self.resourceBroker = resourceBroker
        self.documentID = documentID
    }

    public func snapshot() throws -> MeshHandle {
        if let mesh = held?.snapshot() { return mesh }
        guard let current else { throw PolyCoreError.invalidOperation("The dynamic topology stroke is closed.") }
        return current
    }

    public func finish() throws -> MeshHandle {
        let mesh = try held?.finish().get().mesh ?? snapshot()
        held = nil
        current = nil
        return mesh
    }

    public func cancel() { current = nil; held = nil }

    func reset() {
        current = base
        held = nil
        strokes = [:]
        splitCount = 0
        collapseCount = 0
    }

    public func remesh(around position: SIMD3<Double>, radius: Double) throws {
        try update(position: position, radius: radius, symmetryX: false) { $0 }
    }

    public func dab(brush: MultiresBrush, sample: SculptSample) throws { try dab(brush: brush, sample: sample, pass: 0) }

    func dab(brush: MultiresBrush, sample: SculptSample, pass: Int) throws {
        try brush.validate()
        try sample.validate()
        _ = try snapshot()
        guard sample.pressure > 0 && brush.strength > 0 else { return }
        func apply(_ tool: SculptSessionHandle) throws {
            let normal = simd_normalize(sample.normal)
            let tangent = simd_normalize(simd_cross(abs(normal.y) < 0.9 ? SIMD3(0,1,0) : SIMD3(1,0,0), normal))
            let tilt = tangent * sample.tilt.x + simd_cross(normal,tangent) * sample.tilt.y
            let axis = simd_normalize(normal + tilt * 0.35)
            _ = try tool.dab(brush: brush.kind, worldPos: sample.position,
                             prevWorldPos: sample.position - sample.delta, surfaceNormal: axis,
                             radius: brush.radius, strength: brush.strength, pressure: sample.pressure,
                             symmetryX: brush.symmetryX, frontFaceOnly: brush.frontFaceOnly,
                             viewDirection: -normal, invert: brush.invert).get()
        }
        if brush.kind.keepsTopology {
            let mesh = try snapshot()
            let tool = try held ?? (mesh.faces.allSatisfy { $0.cornerCount == 3 } ? mesh : mesh.commitTriangulate().get().mesh).beginSculptSession().get()
            if held == nil { try options?.apply(to: tool, up: up) }
            held = tool
            try tool.select(pass: pass)
            return try apply(tool)
        }
        try update(position: sample.position, radius: brush.radius, symmetryX: brush.symmetryX) { mesh in
            let tool = try mesh.beginSculptSession().get()
            try options?.apply(to: tool, up: up)
            if let state = strokes[pass] { try tool.restore(state) }
            try apply(tool)
            let state = tool.strokeState, mesh = try tool.finish().get().mesh
            if options != nil || brush.kind == .multiplaneScrape { strokes[pass] = state }
            return mesh
        }
    }

    private func update(position: SIMD3<Double>, radius: Double, symmetryX: Bool,
                        sculpt: (MeshHandle) throws -> MeshHandle) throws {
        guard position.isFinite, radius.isFinite, radius > 1e-8 else {
            throw PolyCoreError.invalidOperation("Choose a finite brush position and positive remeshing radius.")
        }
        let mesh = try snapshot()
        let initialTriangles = mesh.cornerCount - mesh.faceCount * 2
        guard initialTriangles > 0, initialTriangles <= MeshBudget.triangles else {
            throw PolyCoreError.invalidOperation("Triangulating the sculpt source exceeds the editing budget.")
        }
        // Each selected edge adds at most two triangles. Include source and
        // destination, scratch topology, adjacency, named maps and brush BVH.
        let limit = min(MeshBudget.triangles, initialTriangles + 2 * 8192)
        let streams = max(0, mesh.uvLayers.count-1) * 9 + mesh.colorLayers.count * 16
        let lease = try resourceBroker.acquire(.init(cpuScratchBytes: limit * (2304 + 6 * streams)), documentID: documentID)
        defer { lease.release() }
        try Task.checkCancellation()
        let source = mesh.faceCount == initialTriangles ? mesh : try mesh.commitTriangulate().get().mesh
        var result: PGMeshRef?
        var diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagnostics) }
        var splits: UInt32 = 0, collapses: UInt32 = 0
        let status = pg_mesh_dynamic_remesh(source.rawRef, position.pgVec3d, radius, detailSize, symmetryX,
                                             UInt32(limit), &result, &splits, &collapses, &diagnostics)
        guard status == PG_OK, let result else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics), fallback:
                "Local remeshing needs a valid surface without loose edges and enough triangle and layer memory.")
        }
        let refined = MeshHandle(takingOwnership: result)
        try Task.checkCancellation()
        let changed = try sculpt(refined)
        try Task.checkCancellation()
        // An empty dab outside a polygon source must not commit triangulation.
        if source !== mesh, splits == 0, collapses == 0, changed == source { return }
        current = changed
        splitCount += Int(splits)
        collapseCount += Int(collapses)
    }
}
