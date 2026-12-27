import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import os
import simd
import PolyGeometry

// MARK: - Status & Swift Mirror Types

public enum MeshStatus: Int32, Sendable, Hashable, Codable, CustomStringConvertible {
    case ok = 0
    case invalidArgument = 1
    case nonManifold = 2
    case degenerateGeometry = 3
    case topologyInvariant = 4
    case unsupportedOperation = 5
    case limitExceeded = 6
    case collision = 7
    case singularSolve = 8
    case closedChart = 9
    case insufficientUVRoom = 10
    case malformedBinary = 11
    case overflow = 12
    case nonFinite = 13
    case outOfMemory = 14
    case unsupportedJunction = 15
    case emptyResult = 16
    case cancelled = 17

    public init(pgStatus: PGStatus) {
        self = MeshStatus(rawValue: Int32(pgStatus.rawValue)) ?? .invalidArgument
    }

    public var isOK: Bool { self == .ok }

    public var description: String {
        switch self {
        case .ok: return "OK"
        case .invalidArgument: return "Invalid argument"
        case .nonManifold: return "Non-manifold geometry"
        case .degenerateGeometry: return "Degenerate geometry"
        case .topologyInvariant: return "Topology invariant violation"
        case .unsupportedOperation: return "Unsupported operation"
        case .limitExceeded: return "Geometry limit exceeded"
        case .collision: return "Geometry collision"
        case .singularSolve: return "Singular UV solve"
        case .closedChart: return "Closed UV chart requires a seam"
        case .insufficientUVRoom: return "Insufficient UV room for packing"
        case .malformedBinary: return "Malformed binary mesh"
        case .overflow: return "Numeric overflow"
        case .nonFinite: return "Non-finite coordinate value"
        case .outOfMemory: return "Out of memory"
        case .unsupportedJunction: return "Unsupported bevel junction"
        case .emptyResult: return "Empty geometry result"
        case .cancelled: return "Cancelled"
        }
    }
}

public enum BooleanOperation: Int32, Sendable, CaseIterable, Codable, Hashable {
    case union = 0
    case difference = 1
    case intersection = 2

    public var pgOp: PGBooleanOp {
        switch self {
        case .union: return PG_BOOL_UNION
        case .difference: return PG_BOOL_DIFFERENCE
        case .intersection: return PG_BOOL_INTERSECTION
        }
    }

    public var displayName: String {
        switch self {
        case .union: return "Union"
        case .difference: return "Difference"
        case .intersection: return "Intersection"
        }
    }

    public var schemaName: String {
        switch self {
        case .union: return "union"
        case .difference: return "difference"
        case .intersection: return "intersection"
        }
    }

    public static func fromSchemaName(_ s: String) -> BooleanOperation? {
        switch s.lowercased() {
        case "union": return .union
        case "difference", "diff", "subtract": return .difference
        case "intersection", "intersect": return .intersection
        default: return nil
        }
    }
}

public enum BakeMapType: Int32, Sendable, CaseIterable, Codable, Hashable {
    case tangentNormal = 0
    case ambientOcclusion = 1
    case curvature = 2
    case height = 3

    public var pgMapType: PGBakeMapType {
        switch self {
        case .tangentNormal: return PG_BAKE_TANGENT_NORMAL
        case .ambientOcclusion: return PG_BAKE_AMBIENT_OCCLUSION
        case .curvature: return PG_BAKE_CURVATURE
        case .height: return PG_BAKE_HEIGHT
        }
    }

    public var displayName: String {
        switch self {
        case .tangentNormal: return "Tangent Normal"
        case .ambientOcclusion: return "Ambient Occlusion"
        case .curvature: return "Curvature"
        case .height: return "Height"
        }
    }

    public var prefersSRGBEncoding: Bool {
        switch self {
        case .tangentNormal, .height, .ambientOcclusion:
            return false
        case .curvature:
            return true
        }
    }
}

public enum MeshTopologyQuery: Sendable {
    public enum Comparison: String, Sendable, CaseIterable {
        case equal, notEqual, less, greater
    }
    case nonManifold(ComponentDomain)
    case loose(ComponentDomain)
    case faceSides(Comparison, Int)
    case sharpEdges(radians: Double)

    public var domain: ComponentDomain {
        switch self {
        case .nonManifold(let domain), .loose(let domain): return domain
        case .sharpEdges: return .edge
        case .faceSides: return .face
        }
    }

    fileprivate var parameters: (PGTopologyQuery, Double) {
        switch self {
        case .nonManifold: return (PG_QUERY_NON_MANIFOLD, 0)
        case .loose: return (PG_QUERY_LOOSE, 0)
        case .sharpEdges(let radians): return (PG_QUERY_SHARP, radians)
        case .faceSides(let comparison, let n):
            switch comparison {
            case .equal: return (PG_QUERY_SIDES_EQUAL, Double(n))
            case .notEqual: return (PG_QUERY_SIDES_NOT_EQUAL, Double(n))
            case .less: return (PG_QUERY_SIDES_LESS, Double(n))
            case .greater: return (PG_QUERY_SIDES_GREATER, Double(n))
            }
        }
    }
}

public enum MeshDomain: UInt32, Sendable, Hashable, Codable {
    case vertex = 0
    case edge = 1
    case face = 2
    case corner = 3

    public var pgDomain: PGDomain {
        switch self {
        case .vertex: return PG_DOMAIN_VERTEX
        case .edge: return PG_DOMAIN_EDGE
        case .face: return PG_DOMAIN_FACE
        case .corner: return PG_DOMAIN_CORNER
        }
    }

    public init(componentDomain: ComponentDomain) {
        switch componentDomain {
        case .vertex: self = .vertex
        case .edge: self = .edge
        case .face: self = .face
        }
    }
}

public struct MeshValidationResult: Sendable, Hashable {
    public let status: MeshStatus
    public let diagnostics: [DiagnosticItem]

    public var isValid: Bool { status == .ok }

    public init(status: MeshStatus, diagnostics: [DiagnosticItem]) {
        self.status = status
        self.diagnostics = diagnostics
    }
}

public struct MeshRayHit: Sendable, Hashable {
    public let distance: Double
    public let point: SIMD3<Double>
    public let normal: SIMD3<Double>
    public let faceID: UInt64
    public let nearestVertexID: UInt64
    public let nearestEdgeID: UInt64
    public let triangleIndex: UInt32

    public init(
        distance: Double,
        point: SIMD3<Double>,
        normal: SIMD3<Double>,
        faceID: UInt64,
        nearestVertexID: UInt64,
        nearestEdgeID: UInt64,
        triangleIndex: UInt32
    ) {
        self.distance = distance
        self.point = point
        self.normal = normal
        self.faceID = faceID
        self.nearestVertexID = nearestVertexID
        self.nearestEdgeID = nearestEdgeID
        self.triangleIndex = triangleIndex
    }
}

public struct MeshInspectionReport: Sendable, Hashable {
    public let boundaryEdges: [UInt64]
    public let degenerateFaces: [UInt64]
    public let nonManifoldEdges: [UInt64]
    public let intersectingFaces: [UInt64]
    public let unmappedCorners: [UInt64]
    public let signedVolume: Double
    public let surfaceArea: Double
    public let bounds: BoundingBox3d
    public let isWatertight: Bool
    public let isValid: Bool
}

public struct MeshRemapTable: Sendable, Hashable {
    public let vertexRemaps: [UInt64: UInt64]
    public let edgeRemaps: [UInt64: UInt64]
    public let faceRemaps: [UInt64: UInt64]
    /// For vertex transforms, every child of each split face in emission order.
    /// The single-target map above still reports the last child.
    public internal(set) var faceDescendants: [UInt64: [UInt64]] = [:]
    public let createdVertices: [UInt64]
    public let createdEdges: [UInt64]
    public let createdFaces: [UInt64]
    public let deletedVertices: [UInt64]
    public let deletedEdges: [UInt64]
    public let deletedFaces: [UInt64]
    public let selectedResult: [UInt64]
    public let discardedSplitNormals: Bool
    public let maxFeasibleWidth: Double
    public let mergedCount: Int
}

public struct MeshEditResult: Sendable {
    public let mesh: MeshHandle
    public let remap: MeshRemapTable
    public let diagnostics: [DiagnosticItem]
    /// What differs from the choices that were made, although the edit worked.
    public var notes: [String] { diagnostics.filter { $0.severity == .info }.map(\.message) }
}

public struct MeshPreflightResult: Sendable, Hashable {
    public let status: MeshStatus
    public let estimatedVertices: UInt64
    public let estimatedFaces: UInt64
    public let estimatedTriangles: UInt64
    public let estimatedBytes: UInt64
    public let message: String

    public var isAcceptable: Bool { status == .ok }
}

public struct UVIslandInfo: Sendable, Hashable {
    public let islandID: UInt32
    public let faceIDs: [UInt64]
    public let cornerIDs: [UInt64]
    public let minUV: SIMD2<Float>
    public let maxUV: SIMD2<Float>
    public let pinned: Bool
}

public struct UVAnalysisReport: Sendable, Hashable {
    public let overlappingFaces: [UInt64]
    public let flippedFaces: [UInt64]
    public let collapsedFaces: [UInt64]
    public let islandCount: Int
    public let coverage: Double
}

// MARK: - C Bridging Helpers

private func cMessageString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        let bytes = raw.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
}

private func extractIDs(_ list: PGIDList) -> [UInt64] {
    guard let ptr = list.ids, list.count > 0 else { return [] }
    return Array(UnsafeBufferPointer(start: ptr, count: list.count))
}

func extractDiagnostics(_ list: PGDiagnosticList) -> [DiagnosticItem] {
    guard let ptr = list.items, list.count > 0 else { return [] }
    let buffer = UnsafeBufferPointer(start: ptr, count: list.count)
    return buffer.map { diag in
        let status = MeshStatus(pgStatus: diag.code)
        let msg = cMessageString(diag.message)
        let severity: DiagnosticSeverity = (status == .ok) ? .info : .error
        let entity: String? = diag.elementID != 0 ? "\(diag.elementID)" : nil
        return DiagnosticItem(
            code: "PG_\(status.rawValue)",
            severity: severity,
            message: msg.isEmpty ? status.description : msg,
            targetEntity: entity,
            rawDetails: "status=\(status.description), elementID=\(diag.elementID), value=\(diag.value), limit=\(diag.limit)"
        )
    }
}

func extractRemap(_ table: PGRemapTable, includeFaceDescendants: Bool = false) -> MeshRemapTable {
    var vMap: [UInt64: UInt64] = [:]
    if let p = table.vertexRemaps, table.vertexRemapCount > 0 {
        for e in UnsafeBufferPointer(start: p, count: table.vertexRemapCount) {
            vMap[e.sourceID] = e.targetID
        }
    }
    var eMap: [UInt64: UInt64] = [:]
    if let p = table.edgeRemaps, table.edgeRemapCount > 0 {
        for e in UnsafeBufferPointer(start: p, count: table.edgeRemapCount) {
            eMap[e.sourceID] = e.targetID
        }
    }
    var fMap: [UInt64: UInt64] = [:]
    var descendants: [UInt64: [UInt64]] = [:]
    if let p = table.faceRemaps, table.faceRemapCount > 0 {
        for e in UnsafeBufferPointer(start: p, count: table.faceRemapCount) {
            fMap[e.sourceID] = e.targetID
            if includeFaceDescendants { descendants[e.sourceID, default: []].append(e.targetID) }
        }
    }
    return MeshRemapTable(
        vertexRemaps: vMap,
        edgeRemaps: eMap,
        faceRemaps: fMap,
        faceDescendants: descendants,
        createdVertices: extractIDs(table.createdVertices),
        createdEdges: extractIDs(table.createdEdges),
        createdFaces: extractIDs(table.createdFaces),
        deletedVertices: extractIDs(table.deletedVertices),
        deletedEdges: extractIDs(table.deletedEdges),
        deletedFaces: extractIDs(table.deletedFaces),
        selectedResult: extractIDs(table.selectedResult),
        discardedSplitNormals: table.discardedSplitNormals,
        maxFeasibleWidth: table.maxFeasibleWidth,
        mergedCount: table.mergedCount
    )
}

func makeEmptyRemapTable() -> PGRemapTable {
    PGRemapTable(
        vertexRemaps: nil,
        vertexRemapCount: 0,
        edgeRemaps: nil,
        edgeRemapCount: 0,
        faceRemaps: nil,
        faceRemapCount: 0,
        createdVertices: PGIDList(ids: nil, count: 0),
        createdEdges: PGIDList(ids: nil, count: 0),
        createdFaces: PGIDList(ids: nil, count: 0),
        deletedVertices: PGIDList(ids: nil, count: 0),
        deletedEdges: PGIDList(ids: nil, count: 0),
        deletedFaces: PGIDList(ids: nil, count: 0),
        selectedResult: PGIDList(ids: nil, count: 0),
        discardedSplitNormals: false,
        maxFeasibleWidth: 0,
        mergedCount: 0
    )
}

func makeGeometryError(_ pgStatus: PGStatus, diagnostics: [DiagnosticItem], fallback: String) -> PolyCoreError {
    let status = MeshStatus(pgStatus: pgStatus)
    let message = diagnostics.first?.message ?? "\(fallback): \(status.description)"
    return .geometryFailure(status: status, message: message, diagnostics: diagnostics)
}

// MARK: - DisplayMeshHandle

public final class DisplayMeshHandle: @unchecked Sendable {
    public let rawRef: PGDisplayMeshRef

    public init(takingOwnership ref: PGDisplayMeshRef) {
        self.rawRef = ref
    }

    deinit {
        pg_display_mesh_release(rawRef)
    }

    public var vertexCount: Int { Int(pg_display_mesh_vertex_count(rawRef)) }
    public var indexCount: Int { Int(pg_display_mesh_index_count(rawRef)) }
    public var submeshCount: Int { Int(pg_display_mesh_submesh_count(rawRef)) }
    public var wireIndexCount: Int { Int(pg_display_mesh_wire_index_count(rawRef)) }

    public var vertices: UnsafeBufferPointer<PGDisplayVertex> {
        UnsafeBufferPointer(start: pg_display_mesh_vertices(rawRef), count: vertexCount)
    }

    public var indices: UnsafeBufferPointer<UInt32> {
        UnsafeBufferPointer(start: pg_display_mesh_indices(rawRef), count: indexCount)
    }

    public var submeshes: UnsafeBufferPointer<PGDisplaySubmesh> {
        UnsafeBufferPointer(start: pg_display_mesh_submeshes(rawRef), count: submeshCount)
    }

    public var wireIndices: UnsafeBufferPointer<UInt32> {
        UnsafeBufferPointer(start: pg_display_mesh_wire_indices(rawRef), count: wireIndexCount)
    }
}

// MARK: - SculptSessionHandle

public final class SculptSessionHandle: @unchecked Sendable {
    private var session: PGSculptSessionRef?

    public init(takingOwnership session: PGSculptSessionRef) {
        self.session = session
    }

    deinit {
        if let s = session {
            pg_sculpt_session_cancel(s)
        }
    }

    public var isActive: Bool { session != nil }

    private func check(_ status: PGStatus, _ message: String) throws {
        guard status == PG_OK else { throw makeGeometryError(status, diagnostics: [], fallback: message) }
    }
    func set(options: inout PGSculptOptions) throws { try check(pg_sculpt_session_set_options(session, &options), "Invalid brush options") }
    func select(pass: Int) throws { try check(pg_sculpt_session_set_pass(session, UInt32(pass)), "Too many radial copies") }
    func reset() throws { try check(pg_sculpt_session_reset(session), "Cannot take the stroke back") }
    var strokeState: PGSculptStrokeState { pg_sculpt_session_stroke_state(session) }
    func restore(_ state: PGSculptStrokeState) throws { try check(pg_sculpt_session_set_stroke_state(session, state), "Invalid stroke") }

    public func dab(
        brush: SculptBrushKind,
        worldPos: SIMD3<Double>,
        prevWorldPos: SIMD3<Double>,
        surfaceNormal: SIMD3<Double>,
        radius: Double,
        strength: Double,
        pressure: Double = 1.0,
        symmetryX: Bool = false,
        frontFaceOnly: Bool = true,
        viewDirection: SIMD3<Double> = SIMD3<Double>(0, 0, -1),
        invert: Bool = false
    ) -> Result<[DiagnosticItem], PolyCoreError> {
        guard let s = session else {
            return .failure(.invalidOperation("Sculpt session is no longer active."))
        }
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_sculpt_session_dab(
            s,
            brush.pgBrush,
            worldPos.pgVec3d,
            prevWorldPos.pgVec3d,
            surfaceNormal.pgVec3d,
            radius,
            strength,
            pressure,
            symmetryX,
            frontFaceOnly,
            viewDirection.pgVec3d,
            invert,
            &diagList
        )
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Sculpt dab failed"))
        }
        return .success(diags)
    }

    public func stroke(
        brush: SculptBrushKind,
        points: [SIMD3<Double>],
        normals: [SIMD3<Double>],
        pressures: [Double],
        radius: Double,
        strength: Double,
        symmetryX: Bool = false,
        frontFaceOnly: Bool = true,
        viewDirection: SIMD3<Double> = SIMD3<Double>(0, 0, -1),
        invert: Bool = false
    ) -> Result<[DiagnosticItem], PolyCoreError> {
        guard let s = session else {
            return .failure(.invalidOperation("Sculpt session is no longer active."))
        }
        guard points.count == normals.count && points.count == pressures.count else {
            return .failure(.invalidOperation("Sculpt stroke arrays must have matching counts."))
        }
        let pgPts = points.map(\.pgVec3d)
        let pgNorms = normals.map(\.pgVec3d)
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pgPts.withUnsafeBufferPointer { ptsPtr in
            pgNorms.withUnsafeBufferPointer { normsPtr in
                pressures.withUnsafeBufferPointer { pressPtr in
                    pg_sculpt_session_stroke(
                        s,
                        brush.pgBrush,
                        ptsPtr.baseAddress,
                        normsPtr.baseAddress,
                        pressPtr.baseAddress,
                        points.count,
                        radius,
                        strength,
                        symmetryX,
                        frontFaceOnly,
                        viewDirection.pgVec3d,
                        invert,
                        &diagList
                    )
                }
            }
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Sculpt stroke failed"))
        }
        return .success(diags)
    }

    public func snapshot() -> MeshHandle? {
        guard let s = session, let meshRef = pg_sculpt_session_snapshot(s) else {
            return nil
        }
        return MeshHandle(takingOwnership: meshRef)
    }

    public func finish() -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        guard let s = session else {
            return .failure(.invalidOperation("Sculpt session is already closed."))
        }
        session = nil
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_sculpt_session_finish(s, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Sculpt finish failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func cancel() {
        if let s = session {
            session = nil
            pg_sculpt_session_cancel(s)
        }
    }
}

// MARK: - MeshHandle (Immutable Reference-Counted Geometry)

public final class MeshHandle: @unchecked Sendable, Equatable {
    public let rawRef: PGMeshRef
    private let cachedHashLock = OSAllocatedUnfairLock<(data: Data, hex: String)?>(initialState: nil)
    private let cachedLiveKeyLock = OSAllocatedUnfairLock<String?>(initialState: nil)
    private let splitWork = NSLock()
    private let cachedSplitLock = OSAllocatedUnfairLock<MeshHandle??>(initialState: nil)
    let foundInsideOut = OSAllocatedUnfairLock<InsideOutSearch>(initialState: .notStarted)

    public init(retaining ref: PGMeshRef) {
        pg_mesh_retain(ref)
        self.rawRef = ref
    }

    public init(takingOwnership ref: PGMeshRef) {
        self.rawRef = ref
    }

    deinit {
        pg_mesh_release(rawRef)
    }

    public static func == (lhs: MeshHandle, rhs: MeshHandle) -> Bool {
        if lhs.rawRef == rhs.rawRef { return true }
        return lhs.meshID == rhs.meshID && lhs.contentHashData == rhs.contentHashData
    }

    public func clone(withNewID newID: MeshID? = nil) -> MeshHandle {
        guard let cloned = pg_mesh_clone(rawRef) else {
            preconditionFailure("pg_mesh_clone returned nil")
        }
        if let newID {
            newID.withUUIDBytes { bytes in
                pg_mesh_set_uuid(cloned, bytes)
            }
        }
        return MeshHandle(takingOwnership: cloned)
    }

    // MARK: - Factories

    public static func empty(id: MeshID = MeshID()) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_empty($0) }
        precondition(ref != nil, "pg_mesh_create_empty returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func cube(id: MeshID = MeshID(), size: SIMD3<Double> = SIMD3<Double>(2, 2, 2)) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_cube($0, size.x, size.y, size.z) }
        precondition(ref != nil, "pg_mesh_create_cube returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func plane(
        id: MeshID = MeshID(),
        width: Double = 2.0,
        depth: Double = 2.0,
        segX: UInt32 = 1,
        segZ: UInt32 = 1
    ) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_plane($0, width, depth, segX, segZ) }
        precondition(ref != nil, "pg_mesh_create_plane returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func uvSphere(
        id: MeshID = MeshID(),
        radius: Double = 1.0,
        segments: UInt32 = 32,
        rings: UInt32 = 16
    ) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_uv_sphere($0, radius, segments, rings) }
        precondition(ref != nil, "pg_mesh_create_uv_sphere returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func cylinder(
        id: MeshID = MeshID(),
        radius: Double = 1.0,
        height: Double = 2.0,
        segments: UInt32 = 32,
        capEnds: Bool = true
    ) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_cylinder($0, radius, height, segments, capEnds) }
        precondition(ref != nil, "pg_mesh_create_cylinder returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func cone(
        id: MeshID = MeshID(),
        radiusBottom: Double = 1.0,
        radiusTop: Double = 0.0,
        height: Double = 2.0,
        segments: UInt32 = 32,
        capEnds: Bool = true
    ) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_cone($0, radiusBottom, radiusTop, height, segments, capEnds) }
        precondition(ref != nil, "pg_mesh_create_cone returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func torus(
        id: MeshID = MeshID(),
        majorRadius: Double = 1.0,
        minorRadius: Double = 0.25,
        majorSegments: UInt32 = 32,
        minorSegments: UInt32 = 16
    ) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_torus($0, majorRadius, minorRadius, majorSegments, minorSegments) }
        precondition(ref != nil, "pg_mesh_create_torus returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func sinusoidGrid(
        id: MeshID = MeshID(),
        quadsX: UInt32,
        quadsZ: UInt32,
        sizeX: Double,
        sizeZ: Double,
        amplitude: Double,
        seed: UInt32
    ) -> MeshHandle {
        let ref = id.withUUIDBytes { pg_mesh_create_sinusoid_grid($0, quadsX, quadsZ, sizeX, sizeZ, amplitude, seed) }
        precondition(ref != nil, "pg_mesh_create_sinusoid_grid returned nil")
        return MeshHandle(takingOwnership: ref!)
    }

    public static func buildFromRaw(
        id: MeshID = MeshID(),
        positions: [SIMD3<Double>],
        faceCornerCounts: [UInt32],
        faceVertexIndices: [UInt32],
        cornerUVs: [SIMD2<Float>]? = nil,
        cornerNormals: [SIMD3<Float>]? = nil,
        faceMaterialSlots: [UInt32]? = nil,
        allowReadOnlyFallback: Bool = false
    ) -> Result<(mesh: MeshHandle, status: MeshStatus, diagnostics: [DiagnosticItem]), PolyCoreError> {
        let pgPositions = positions.map(\.pgVec3d)
        let pgUVs = cornerUVs?.map { PGVec2f(x: $0.x, y: $0.y) }
        let pgNormals = cornerNormals?.map { PGVec3f(x: $0.x, y: $0.y, z: $0.z) }

        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }

        let status = id.withUUIDBytes { uuidPtr in
            pgPositions.withUnsafeBufferPointer { posBuf in
                faceCornerCounts.withUnsafeBufferPointer { countBuf in
                    faceVertexIndices.withUnsafeBufferPointer { idxBuf in
                        let callWithOptionalUVs: (UnsafePointer<PGVec2f>?) -> PGStatus = { uvPtr in
                            let callWithOptionalNormals: (UnsafePointer<PGVec3f>?) -> PGStatus = { normPtr in
                                let callWithOptionalSlots: (UnsafePointer<UInt32>?) -> PGStatus = { slotPtr in
                                    pg_mesh_build_from_raw(
                                        uuidPtr,
                                        posBuf.baseAddress,
                                        pgPositions.count,
                                        countBuf.baseAddress,
                                        faceCornerCounts.count,
                                        idxBuf.baseAddress,
                                        faceVertexIndices.count,
                                        uvPtr,
                                        normPtr,
                                        slotPtr,
                                        allowReadOnlyFallback,
                                        &outMesh,
                                        &diagList
                                    )
                                }
                                if let slots = faceMaterialSlots {
                                    return slots.withUnsafeBufferPointer { callWithOptionalSlots($0.baseAddress) }
                                } else {
                                    return callWithOptionalSlots(nil)
                                }
                            }
                            if let normals = pgNormals {
                                return normals.withUnsafeBufferPointer { callWithOptionalNormals($0.baseAddress) }
                            } else {
                                return callWithOptionalNormals(nil)
                            }
                        }
                        if let uvs = pgUVs {
                            return uvs.withUnsafeBufferPointer { callWithOptionalUVs($0.baseAddress) }
                        } else {
                            return callWithOptionalUVs(nil)
                        }
                    }
                }
            }
        }

        let diags = extractDiagnostics(diagList)
        let swiftStatus = MeshStatus(pgStatus: status)
        if let ref = outMesh, status == PG_OK || (allowReadOnlyFallback && status == PG_ERR_NON_MANIFOLD) {
            return .success((MeshHandle(takingOwnership: ref), swiftStatus, diags))
        }
        if let ref = outMesh {
            pg_mesh_release(ref)
        }
        return .failure(makeGeometryError(status, diagnostics: diags, fallback: "Failed to build mesh from raw buffers"))
    }

    // MARK: - Core Accessors & Queries

    public var meshID: MeshID {
        var bytes = [UInt8](repeating: 0, count: 16)
        pg_mesh_get_uuid(rawRef, &bytes)
        return MeshID(bytes16: bytes)
    }

    public var nextElementID: UInt64 { pg_mesh_get_next_element_id(rawRef) }
    public var isReadOnlyPreview: Bool { pg_mesh_is_read_only_preview(rawRef) }

    public var vertexCount: Int { Int(pg_mesh_vertex_count(rawRef)) }
    public var edgeCount: Int { Int(pg_mesh_edge_count(rawRef)) }
    public var faceCount: Int { Int(pg_mesh_face_count(rawRef)) }
    public var cornerCount: Int { Int(pg_mesh_corner_count(rawRef)) }
    public var estimatedMemoryBytes: Int { Int(pg_mesh_estimated_memory_bytes(rawRef)) }

    public var vertices: UnsafeBufferPointer<PGVertexRecord> {
        UnsafeBufferPointer(start: pg_mesh_vertices(rawRef), count: vertexCount)
    }

    public var edges: UnsafeBufferPointer<PGEdgeRecord> {
        UnsafeBufferPointer(start: pg_mesh_edges(rawRef), count: edgeCount)
    }

    public var faces: UnsafeBufferPointer<PGFaceRecord> {
        UnsafeBufferPointer(start: pg_mesh_faces(rawRef), count: faceCount)
    }

    public var corners: UnsafeBufferPointer<PGCornerRecord> {
        UnsafeBufferPointer(start: pg_mesh_corners(rawRef), count: cornerCount)
    }

    public func findVertex(id: UInt64) -> PGVertexRecord? {
        var rec = PGVertexRecord(id: 0, position: PGVec3d(x: 0, y: 0, z: 0), mask: 0)
        return pg_mesh_find_vertex(rawRef, id, &rec) ? rec : nil
    }

    public func findEdge(id: UInt64) -> PGEdgeRecord? {
        var rec = PGEdgeRecord(id: 0, v0: 0, v1: 0, flags: 0)
        return pg_mesh_find_edge(rawRef, id, &rec) ? rec : nil
    }

    public func findFace(id: UInt64) -> PGFaceRecord? {
        var rec = PGFaceRecord(id: 0, cornerStart: 0, cornerCount: 0, materialSlot: 0, flags: 0)
        return pg_mesh_find_face(rawRef, id, &rec) ? rec : nil
    }

    public var bounds: BoundingBox3d {
        BoundingBox3d(pgBounds: pg_mesh_bounds(rawRef))
    }

    public var signedVolume: Double {
        pg_mesh_signed_volume(rawRef)
    }

    public func edgeLength(edgeID: UInt64) -> Double {
        pg_mesh_edge_length(rawRef, edgeID)
    }

    public func faceArea(faceID: UInt64) -> Double {
        pg_mesh_face_area(rawRef, faceID)
    }

    public func faceNormal(faceID: UInt64) -> SIMD3<Double> {
        SIMD3<Double>(pgVec3d: pg_mesh_face_normal(rawRef, faceID))
    }

    public func faceCenter(faceID: UInt64) -> SIMD3<Double> {
        SIMD3<Double>(pgVec3d: pg_mesh_face_center(rawRef, faceID))
    }

    /// This mesh in triangles with the same vertices, or nil where that needs other ones. Bending turns flat faces
    /// into faces that are not flat, so every frame of a moving character asks for this again.
    public func splitForBending() -> MeshHandle? {
        if let known = cachedSplitLock.withLock({ $0 }) { return known }
        // A frame that comes while another thread prepares the split waits for it instead of making a second one.
        splitWork.lock()
        defer { splitWork.unlock() }
        if let known = cachedSplitLock.withLock({ $0 }) { return known }
        var split: MeshHandle?
        if faces.contains(where: { $0.cornerCount > 3 }), case .success(let result) = commitTriangulate(),
           result.mesh.vertices.elementsEqual(vertices, by: { $0.id == $1.id }) {
            // The lines of a selection show the faces that the model really has, in every frame.
            pg_mesh_hide_added_edges(result.mesh.rawRef, rawRef)
            split = result.mesh
        }
        cachedSplitLock.withLock { [split] in $0 = .some(split) }
        return split
    }

    private func cachedHash() -> (data: Data, hex: String) {
        if let cached = cachedHashLock.withLock({ $0 }) {
            return cached
        }
        var digest = [UInt8](repeating: 0, count: 32)
        pg_mesh_compute_hash(rawRef, &digest)
        let data = Data(digest)
        let hex = data.hexText
        return cachedHashLock.withLock { state in
            if let existing = state { return existing }
            state = (data, hex)
            return (data, hex)
        }
    }

    public var contentHashData: Data {
        cachedHash().data
    }

    public var contentHashHex: String {
        cachedHash().hex
    }

    public static let liveNamespace = "mesh-v1:"

    /// Tells contents apart while the app runs. Big meshes work it out on all cores, about as often as someone moves a point.
    /// Never save it. Small meshes use `contentHashHex`.
    public var liveKey: String {
        if let known = cachedLiveKeyLock.withLock({ $0 }) { return known }
        var digest = [UInt8](repeating: 0, count: 32)
        let key = pg_mesh_compute_live_key(rawRef, &digest) ? Self.liveNamespace + Data(digest).hexText : contentHashHex
        cachedLiveKeyLock.withLock { $0 = key }
        return key
    }

    /// Reuse a kernel proof only at the immutable evaluation → application boundary.
    /// Explicit validation, edits and untrusted inputs keep the full diagnostic path.
    func validateForModifierApplication() -> MeshValidationResult {
        guard pg_mesh_has_validation_certificate(rawRef) else { return validate() }
        return MeshValidationResult(status: .ok, diagnostics: [])
    }

    public func validate() -> MeshValidationResult {
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_mesh_validate(rawRef, &diagList)
        return MeshValidationResult(status: MeshStatus(pgStatus: st), diagnostics: extractDiagnostics(diagList))
    }

    public func inspect() -> Result<MeshInspectionReport, PolyCoreError> {
        var report = PGInspectionReport(
            boundaryEdges: PGIDList(ids: nil, count: 0),
            degenerateFaces: PGIDList(ids: nil, count: 0),
            nonManifoldEdges: PGIDList(ids: nil, count: 0),
            intersectingFaces: PGIDList(ids: nil, count: 0),
            unmappedCorners: PGIDList(ids: nil, count: 0),
            signedVolume: 0,
            surfaceArea: 0,
            bounds: PGBounds3d(min: PGVec3d(x: 0, y: 0, z: 0), max: PGVec3d(x: 0, y: 0, z: 0), valid: false),
            isWatertight: false,
            isValid: false
        )
        defer { pg_inspection_report_free(&report) }
        let st = pg_mesh_inspect(rawRef, &report)
        guard st == PG_OK else {
            return .failure(makeGeometryError(st, diagnostics: [], fallback: "Mesh inspection failed"))
        }
        return .success(MeshInspectionReport(
            boundaryEdges: extractIDs(report.boundaryEdges),
            degenerateFaces: extractIDs(report.degenerateFaces),
            nonManifoldEdges: extractIDs(report.nonManifoldEdges),
            intersectingFaces: extractIDs(report.intersectingFaces),
            unmappedCorners: extractIDs(report.unmappedCorners),
            signedVolume: report.signedVolume,
            surfaceArea: report.surfaceArea,
            bounds: BoundingBox3d(pgBounds: report.bounds),
            isWatertight: report.isWatertight,
            isValid: report.isValid
        ))
    }

    public func raycast(origin: SIMD3<Double>, direction: SIMD3<Double>) -> MeshRayHit? {
        let hit = pg_mesh_raycast(rawRef, origin.pgVec3d, direction.pgVec3d)
        guard hit.hit else { return nil }
        return MeshRayHit(
            distance: hit.distance,
            point: SIMD3<Double>(pgVec3d: hit.point),
            normal: SIMD3<Double>(pgVec3d: hit.normal),
            faceID: hit.faceID,
            nearestVertexID: hit.nearestVertexID,
            nearestEdgeID: hit.nearestEdgeID,
            triangleIndex: hit.triangleIndex
        )
    }

    public func triangulateDisplay() -> Result<(displayMesh: DisplayMeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let dm = pg_mesh_triangulate_display(rawRef, &diagList)
        let diags = extractDiagnostics(diagList)
        guard let dm else {
            return .failure(.geometryFailure(status: .degenerateGeometry, message: diags.first?.message ?? "Display triangulation failed", diagnostics: diags))
        }
        return .success((DisplayMeshHandle(takingOwnership: dm), diags))
    }

    public func commitTriangulate() -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = pg_mesh_commit_triangulate(rawRef, &outMesh, &remap, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Commit triangulate failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    // MARK: - Binary Codec (.mpmesh)

    /// True when the saved mesh carries the original quads of a vertex edit.
    public var hasQuadSplits: Bool { pg_mesh_has_quad_splits(rawRef) }

    public func encodeMPMesh() -> Result<Data, PolyCoreError> {
        var buf = PGByteBuffer(data: nil, size: 0)
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_byte_buffer_free(&buf)
            pg_diagnostic_list_free(&diagList)
        }
        let st = pg_mesh_encode_mpmesh(rawRef, &buf, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ptr = buf.data else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Failed to encode .mpmesh"))
        }
        return .success(Data(bytes: ptr, count: buf.size))
    }

    public static func decodeMPMesh(
        data: Data,
        allowReadOnlyFallback: Bool = false
    ) -> Result<(mesh: MeshHandle, status: MeshStatus, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = data.withUnsafeBytes { rawBuf -> PGStatus in
            let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress
            return pg_mesh_decode_mpmesh(ptr, data.count, allowReadOnlyFallback, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        let swiftStatus = MeshStatus(pgStatus: st)
        if let ref = outMesh, st == PG_OK || (allowReadOnlyFallback && st == PG_ERR_NON_MANIFOLD) {
            return .success((MeshHandle(takingOwnership: ref), swiftStatus, diags))
        }
        return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Failed to decode .mpmesh"))
    }

    // MARK: - Selection Operations

    public func selectGrow(domain: MeshDomain, ids: [UInt64]) -> Result<[UInt64], PolyCoreError> {
        var outList = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&outList) }
        let st = ids.withUnsafeBufferPointer {
            pg_mesh_select_grow(rawRef, domain.pgDomain, $0.baseAddress, ids.count, &outList)
        }
        guard st == PG_OK else { return .failure(makeGeometryError(st, diagnostics: [], fallback: "Select grow failed")) }
        return .success(extractIDs(outList))
    }

    public func selectShrink(domain: MeshDomain, ids: [UInt64]) -> Result<[UInt64], PolyCoreError> {
        var outList = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&outList) }
        let st = ids.withUnsafeBufferPointer {
            pg_mesh_select_shrink(rawRef, domain.pgDomain, $0.baseAddress, ids.count, &outList)
        }
        guard st == PG_OK else { return .failure(makeGeometryError(st, diagnostics: [], fallback: "Select shrink failed")) }
        return .success(extractIDs(outList))
    }

    public func selectTopology(_ query: MeshTopologyQuery) throws -> [UInt64] {
        var ids = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&ids) }
        let (kind, value) = query.parameters
        let status = pg_mesh_select_topology(rawRef, MeshDomain(componentDomain: query.domain).pgDomain, kind, value, &ids)
        guard status == PG_OK else {
            throw makeGeometryError(status, diagnostics: [], fallback: "Cannot select this topology in the current domain.")
        }
        return extractIDs(ids)
    }

    public func selectConnected(domain: MeshDomain, ids: [UInt64]) -> Result<[UInt64], PolyCoreError> {
        var outList = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&outList) }
        let st = ids.withUnsafeBufferPointer {
            pg_mesh_select_connected(rawRef, domain.pgDomain, $0.baseAddress, ids.count, &outList)
        }
        guard st == PG_OK else { return .failure(makeGeometryError(st, diagnostics: [], fallback: "Select connected failed")) }
        return .success(extractIDs(outList))
    }

    public func selectLoop(startEdgeID: UInt64) -> Result<[UInt64], PolyCoreError> {
        var outList = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&outList) }
        let st = pg_mesh_select_loop(rawRef, startEdgeID, &outList)
        guard st == PG_OK else { return .failure(makeGeometryError(st, diagnostics: [], fallback: "Select loop failed")) }
        return .success(extractIDs(outList))
    }

    public func selectRing(startEdgeID: UInt64) -> Result<[UInt64], PolyCoreError> {
        var outList = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&outList) }
        let st = pg_mesh_select_ring(rawRef, startEdgeID, &outList)
        guard st == PG_OK else { return .failure(makeGeometryError(st, diagnostics: [], fallback: "Select ring failed")) }
        return .success(extractIDs(outList))
    }

    public func selectByMaterial(slot: UInt32) -> Result<[UInt64], PolyCoreError> {
        var outList = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&outList) }
        let st = pg_mesh_select_by_material(rawRef, slot, &outList)
        guard st == PG_OK else { return .failure(makeGeometryError(st, diagnostics: [], fallback: "Select by material failed")) }
        return .success(extractIDs(outList))
    }

    public func convertSelection(from: MeshDomain, ids: [UInt64], to: MeshDomain) -> Result<[UInt64], PolyCoreError> {
        var outList = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&outList) }
        let st = ids.withUnsafeBufferPointer {
            pg_mesh_convert_selection(rawRef, from.pgDomain, $0.baseAddress, ids.count, to.pgDomain, &outList)
        }
        guard st == PG_OK else { return .failure(makeGeometryError(st, diagnostics: [], fallback: "Convert selection failed")) }
        return .success(extractIDs(outList))
    }

    // MARK: - Modeling Operations

    public func transformVertices(
        vertexIDs: [UInt64],
        transform: simd_double4x4,
        pivot: SIMD3<Double>,
        proportional: Bool = false,
        proportionalRadius: Double = 0.0,
        falloff: FalloffMode = .smooth
    ) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = vertexIDs.withUnsafeBufferPointer {
            pg_mesh_transform_vertices(
                rawRef,
                $0.baseAddress,
                vertexIDs.count,
                transform.pgMat4d,
                pivot.pgVec3d,
                proportional,
                proportionalRadius,
                falloff.pgFalloff,
                &outMesh,
                &remap,
                &diagList
            )
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Transform vertices failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap, includeFaceDescendants: true), diagnostics: diags))
    }

    public func applyTransform(_ matrix: simd_double4x4) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_mesh_apply_transform(rawRef, matrix.pgMat4d, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Apply transform failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    /// Reject interior edges before entering the modal movement tool. The
    /// kernel repeats these checks against the exact mesh being edited.
    public func requireBoundaryEdges(_ ids: Set<UInt64>) throws {
        var pending = ids
        for loop in corners where ids.contains(loop.edgeID) {
            guard pending.remove(loop.edgeID) != nil else {
                throw PolyCoreError.invalidOperation("Deselect interior edges. Extrude only open boundaries.")
            }
        }
        guard pending.isEmpty, !ids.isEmpty else {
            throw PolyCoreError.invalidOperation("Select only edges around an opening.")
        }
    }

    public func extrudeBoundaryEdges(edgeIDs: [UInt64], delta: SIMD3<Double>) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var list = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&list)
        }
        let status = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_extrude_boundary_edges(rawRef, $0.baseAddress, $0.count, delta.pgVec3d, &outMesh, &remap, &list)
        }
        let diagnostics = extractDiagnostics(list)
        guard status == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(status, diagnostics: diagnostics, fallback: "Edge extrusion failed"))
        }
        return .success(.init(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diagnostics))
    }

    /// Each cap follows its own face normal. Its face and loop IDs stay stable.
    public func extrudeIndividualFaces(faceIDs: [UInt64], distance: Double) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var list = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&list)
        }
        let status = faceIDs.withUnsafeBufferPointer {
            pg_mesh_extrude_individual(rawRef, $0.baseAddress, $0.count, distance, &outMesh, &remap, &list)
        }
        let diagnostics = extractDiagnostics(list)
        guard status == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(status, diagnostics: diagnostics, fallback: "Individual face extrusion failed"))
        }
        return .success(.init(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diagnostics))
    }

    public func extrudeRegion(
        faceIDs: [UInt64],
        distance: Double,
        customDirection: SIMD3<Double>? = nil
    ) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let dir = customDirection ?? .zero
        let st = faceIDs.withUnsafeBufferPointer {
            pg_mesh_extrude_region(rawRef, $0.baseAddress, faceIDs.count, distance, dir.pgVec3d, customDirection != nil, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Extrude failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    /// The largest thickness that fits all these faces, or nil if they cannot be inset at any.
    public func widestInset(faceIDs: [UInt64], individual: Bool) -> Double? {
        let widest = withExtendedLifetime(self) { faceIDs.withUnsafeBufferPointer { pg_mesh_widest_inset(rawRef, $0.baseAddress, faceIDs.count, individual) } }
        return widest > 0 ? widest : nil
    }

    /// With `individual`, every face gets its own border, so faces that touch need not lie in one plane.
    public func insetFaces(faceIDs: [UInt64], thickness: Double, depth: Double = 0.0, individual: Bool = false) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = faceIDs.withUnsafeBufferPointer {
            (individual ? pg_mesh_inset_individual : pg_mesh_inset_faces)(rawRef, $0.baseAddress, faceIDs.count, thickness, depth, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Inset failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func loopCut(startEdgeID: UInt64, cutCount: UInt32 = 1, slide: Double = 0.0) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = pg_mesh_loop_cut(rawRef, startEdgeID, cutCount, slide, &outMesh, &remap, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Loop cut failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func rotateEdges(edgeIDs: [UInt64], counterClockwise: Bool) -> Result<MeshEditResult, PolyCoreError> {
        edgeRoute(ids: edgeIDs, rotation: counterClockwise)
    }

    public func connectPath(vertexIDs: [UInt64]) -> Result<MeshEditResult, PolyCoreError> {
        edgeRoute(ids: vertexIDs, rotation: nil)
    }

    private func edgeRoute(ids: [UInt64], rotation: Bool?) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagnostics)
        }
        let status = ids.withUnsafeBufferPointer { buffer in
            if let rotation {
                return pg_mesh_rotate_edges(rawRef, buffer.baseAddress, buffer.count, rotation, &outMesh, &remap, &diagnostics)
            }
            return pg_mesh_connect_path(rawRef, buffer.baseAddress, buffer.count, &outMesh, &remap, &diagnostics)
        }
        let issues = extractDiagnostics(diagnostics)
        guard status == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(status, diagnostics: issues, fallback: "Edge edit failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: issues))
    }

    /// Vertex inputs connect a diagonal. Edge inputs split both sides of each
    /// endpoint edge, with fractions measured from the stored edge's v0.
    public func cutFace(domain: MeshDomain, firstID: UInt64, secondID: UInt64,
                        firstFraction: Double = 0.5, secondFraction: Double = 0.5) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = pg_mesh_cut_face(rawRef, domain.pgDomain, firstID, secondID,
                                  firstFraction, secondFraction, &outMesh, &remap, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Face cut failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func slideEdges(edgeIDs: [UInt64], factor: Double) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_slide_edges(rawRef, $0.baseAddress, edgeIDs.count, factor, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Edge slide failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func bevelEdges(edgeIDs: [UInt64], width: Double, segments: UInt32 = 1) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_bevel_edges(rawRef, $0.baseAddress, edgeIDs.count, width, segments, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Bevel failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func bridgeLoops(loopAEdges: [UInt64], loopBEdges: [UInt64], twist: Int32 = 0,
                            cuts: UInt32 = 0) -> Result<MeshEditResult, PolyCoreError> {
        guard cuts <= 64, loopAEdges.count <= 16_384, loopAEdges.count == loopBEdges.count,
              loopAEdges.count * (Int(cuts) + 1) <= 262_144 else {
            return .failure(.invalidOperation("Use two equal loops with up to 16,384 edges, 64 cuts and 262,144 bridge cells."))
        }
        let attributes = 9 * max(0, uvLayers.count - 1) + 16 * colorLayers.count
        let scratch = 3 * estimatedMemoryBytes + loopAEdges.count * (Int(cuts) + 1) * (1536 + 6 * attributes)
        let lease: ResourceLease
        do { lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: scratch)) }
        catch { return .failure(.invalidOperation(error.localizedDescription)) }
        defer { lease.release() }
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = loopAEdges.withUnsafeBufferPointer { aBuf in
            loopBEdges.withUnsafeBufferPointer { bBuf in
                pg_mesh_bridge_loops_with_cuts(rawRef, aBuf.baseAddress, loopAEdges.count, bBuf.baseAddress, loopBEdges.count, twist, cuts, &outMesh, &remap, &diagList)
            }
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Bridge loops failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    /// Fill one simple boundary. A span of zero fits corners automatically.
    public func gridFill(edgeIDs: [UInt64], span: UInt32 = 0, offset: Int32 = 0, simple: Bool = true,
                         broker: ResourceBroker = .shared, documentID: DocumentID? = nil) throws -> MeshEditResult {
        let half = edgeIDs.count / 2
        guard (4...8192).contains(edgeIDs.count), edgeIDs.count.isMultiple(of: 2), Int(span) < half else {
            throw PolyCoreError.invalidOperation("Select one even loop of 4–8192 edges. Span must be less than half the edge count.")
        }
        let width = span == 0 ? half/2 : Int(span)
        let cells = width * (half - width)
        let attributes = 9 * max(0,uvLayers.count - 1) + 16 * colorLayers.count
        let scratch = 3 * estimatedMemoryBytes + cells * (1024 + 4 * attributes)
        let lease = try broker.acquire(.init(cpuScratchBytes: scratch), documentID: documentID)
        defer { lease.release() }
        var output: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var list = PGDiagnosticList(items:nil,count:0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&list)
        }
        let status = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_grid_fill(rawRef,$0.baseAddress,$0.count,span,offset,simple,&output,&remap,&list)
        }
        let diagnostics = extractDiagnostics(list)
        guard status == PG_OK, let output else {
            throw makeGeometryError(status,diagnostics:diagnostics,fallback:"Grid fill failed.")
        }
        return MeshEditResult(mesh:MeshHandle(takingOwnership:output),remap:extractRemap(remap),diagnostics:diagnostics)
    }

    public func fillLoop(edgeIDs: [UInt64]) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_fill_loop(rawRef, $0.baseAddress, edgeIDs.count, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Fill loop failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func mergeVertices(vertexIDs: [UInt64], toActive: Bool = false, activeVertexID: UInt64 = 0) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = vertexIDs.withUnsafeBufferPointer {
            pg_mesh_merge_vertices(rawRef, $0.baseAddress, vertexIDs.count, toActive, activeVertexID, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Merge vertices failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func weldByDistance(vertexIDs: [UInt64]? = nil, distance: Double) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st: PGStatus
        if let ids = vertexIDs {
            st = ids.withUnsafeBufferPointer {
                pg_mesh_weld_by_distance(rawRef, $0.baseAddress, ids.count, distance, &outMesh, &remap, &diagList)
            }
        } else {
            st = pg_mesh_weld_by_distance(rawRef, nil, 0, distance, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Weld by distance failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func splitEdges(edgeIDs: [UInt64]) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_split_edges(rawRef, $0.baseAddress, edgeIDs.count, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Split edges failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func deleteElements(domain: MeshDomain, elementIDs: [UInt64]) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = elementIDs.withUnsafeBufferPointer {
            pg_mesh_delete_elements(rawRef, domain.pgDomain, $0.baseAddress, elementIDs.count, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Delete elements failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    /// Dissolve interior fans or shorten boundary chains without crossing protected attributes.
    public func dissolveVertices(vertexIDs: [UInt64], broker: ResourceBroker = .shared,
                                 documentID: DocumentID? = nil) throws -> MeshEditResult {
        guard !vertexIDs.isEmpty, vertexIDs.count <= vertexCount else {
            throw PolyCoreError.invalidOperation("Select vertices to dissolve.")
        }
        let lease = try broker.acquire(.init(cpuScratchBytes: 4 * estimatedMemoryBytes), documentID: documentID)
        defer { lease.release() }
        var output: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var list = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&list)
        }
        let status = vertexIDs.withUnsafeBufferPointer {
            pg_mesh_dissolve_vertices(rawRef, $0.baseAddress, $0.count, &output, &remap, &list)
        }
        let diagnostics = extractDiagnostics(list)
        guard status == PG_OK, let output else {
            throw makeGeometryError(status, diagnostics: diagnostics, fallback: "Dissolve vertices failed")
        }
        return MeshEditResult(mesh: MeshHandle(takingOwnership: output),
                              remap: extractRemap(remap), diagnostics: diagnostics)
    }

    public func dissolveEdges(edgeIDs: [UInt64]) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_dissolve_edges(rawRef, $0.baseAddress, edgeIDs.count, &outMesh, &remap, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Dissolve edges failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    /// A valid selection without a compatible pair returns the original mesh and an empty face remap.
    public func mergeFaces(faceIDs: [UInt64], settings: FaceMergeSettings) -> Result<MeshEditResult, PolyCoreError> {
        var outMesh: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagnostics)
        }
        let options = PGFaceMergeOptions(faceAngle: settings.faceAngleDegrees * .pi / 180,
            shapeAngle: settings.shapeAngleDegrees * .pi / 180, trianglesOnly: settings.mode == .trianglesToQuads,
            compareUVs: settings.compareUVs, compareColors: settings.compareColors, compareSeams: settings.compareSeams,
            compareSharp: settings.compareSharp, compareMaterials: settings.compareMaterials,
            deselectJoined: settings.mode == .trianglesToQuads && settings.deselectJoined)
        let status = faceIDs.withUnsafeBufferPointer {
            pg_mesh_merge_faces(rawRef, $0.baseAddress, $0.count, options, &outMesh, &remap, &diagnostics)
        }
        let issues = extractDiagnostics(diagnostics)
        guard status == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(status, diagnostics: issues, fallback: settings.mode.title + " failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: issues))
    }

    public func separateFaces(
        faceIDs: [UInt64],
        newMeshID: MeshID = MeshID()
    ) -> Result<(remaining: MeshHandle, separated: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outRemaining: PGMeshRef?
        var outSeparated: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = newMeshID.withUUIDBytes { uuidPtr in
            faceIDs.withUnsafeBufferPointer {
                pg_mesh_separate_faces(rawRef, $0.baseAddress, faceIDs.count, uuidPtr, &outRemaining, &outSeparated, &diagList)
            }
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let rem = outRemaining, let sep = outSeparated else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Separate faces failed"))
        }
        return .success((MeshHandle(takingOwnership: rem), MeshHandle(takingOwnership: sep), diags))
    }

    public func join(
        secondary: MeshHandle,
        secondaryToPrimary: simd_double4x4 = matrix_identity_double4x4,
        materialSlotOffset: UInt32 = 0
    ) -> Result<MeshEditResult, PolyCoreError> {
        var outJoined: PGMeshRef?
        var remap = makeEmptyRemapTable()
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagList)
        }
        let st = pg_mesh_join_meshes(rawRef, secondary.rawRef, secondaryToPrimary.pgMat4d, materialSlotOffset, &outJoined, &remap, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outJoined else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Join meshes failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: ref), remap: extractRemap(remap), diagnostics: diags))
    }

    public func flipNormals(faceIDs: [UInt64]? = nil) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st: PGStatus
        if let ids = faceIDs {
            st = ids.withUnsafeBufferPointer {
                pg_mesh_flip_normals(rawRef, $0.baseAddress, ids.count, &outMesh, &diagList)
            }
        } else {
            st = pg_mesh_flip_normals(rawRef, nil, 0, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Flip normals failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func recalculateNormals(outward: Bool = true) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_mesh_recalculate_normals(rawRef, outward, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Recalculate normals failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func settingCreases(edgeIDs: [UInt64], weights: [Float]) throws -> MeshHandle {
        var outMesh: PGMeshRef?
        guard edgeIDs.count == weights.count,
              pg_mesh_set_edge_creases(rawRef, edgeIDs, weights, weights.count, &outMesh) == PG_OK,
              let ref = outMesh else {
            throw PolyCoreError.invalidOperation("Use existing editable edges and crease weights from 0 to 1.")
        }
        return MeshHandle(takingOwnership: ref)
    }

    public func setEdgeFlags(
        edgeIDs: [UInt64],
        setFlags: UInt32 = 0,
        clearFlags: UInt32 = 0
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = edgeIDs.withUnsafeBufferPointer {
            pg_mesh_set_edge_flags(rawRef, $0.baseAddress, edgeIDs.count, setFlags, clearFlags, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Set edge flags failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func setFaceAttributes(
        faceIDs: [UInt64],
        smooth: Bool? = nil,
        materialSlot: UInt32? = nil
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = faceIDs.withUnsafeBufferPointer {
            pg_mesh_set_face_attributes(
                rawRef,
                $0.baseAddress,
                faceIDs.count,
                smooth != nil,
                smooth ?? false,
                materialSlot != nil,
                materialSlot ?? 0,
                &outMesh,
                &diagList
            )
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Set face attributes failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    // MARK: - Modifiers (GEO-03)

    static func convertPreflight(_ pf: PGPreflightResult) -> MeshPreflightResult {
        MeshPreflightResult(
            status: MeshStatus(pgStatus: pf.status),
            estimatedVertices: pf.estimatedVertices,
            estimatedFaces: pf.estimatedFaces,
            estimatedTriangles: pf.estimatedTriangles,
            estimatedBytes: pf.estimatedBytes,
            message: cMessageString(pf.message)
        )
    }

    public func preflightMirror(axis: Axis3D, weldCenter: Bool, maxTriangles: UInt64 = UInt64(MeshBudget.triangles)) -> MeshPreflightResult {
        Self.convertPreflight(pg_modifier_preflight_mirror(rawRef, axis.pgAxis, weldCenter, maxTriangles))
    }

    public func applyMirror(
        axis: Axis3D,
        weldCenter: Bool,
        weldTolerance: Double,
        bisect: Bool,
        maxTriangles: UInt64 = UInt64(MeshBudget.triangles)
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_modifier_mirror(rawRef, axis.pgAxis, weldCenter, weldTolerance, bisect, maxTriangles, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Mirror modifier failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func preflightArray(count: UInt32, maxTriangles: UInt64 = UInt64(MeshBudget.triangles)) -> MeshPreflightResult {
        Self.convertPreflight(pg_modifier_preflight_array(rawRef, count, maxTriangles))
    }

    public func applyArray(
        count: UInt32,
        offset: SIMD3<Double>,
        rotationDegrees: SIMD3<Double>,
        scale: SIMD3<Double>,
        maxTriangles: UInt64 = UInt64(MeshBudget.triangles)
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let rotRad = rotationDegrees * (.pi / 180.0)
        let st = pg_modifier_array(rawRef, count, offset.pgVec3d, rotRad.pgVec3d, scale.pgVec3d, maxTriangles, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Array modifier failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func preflightBevel(
        segments: UInt32,
        filter: BevelFilter,
        angleDegrees: Double,
        maxTriangles: UInt64 = UInt64(MeshBudget.triangles)
    ) -> MeshPreflightResult {
        Self.convertPreflight(pg_modifier_preflight_bevel(rawRef, segments, filter.pgFilter, angleDegrees * .pi / 180.0, maxTriangles))
    }

    public func applyBevel(
        width: Double,
        segments: UInt32,
        filter: BevelFilter,
        angleDegrees: Double,
        maxTriangles: UInt64 = UInt64(MeshBudget.triangles)
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_modifier_bevel(rawRef, width, segments, filter.pgFilter, angleDegrees * .pi / 180.0, maxTriangles, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Bevel modifier failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func preflightSolidify(createRim: Bool, maxTriangles: UInt64 = UInt64(MeshBudget.triangles)) -> MeshPreflightResult {
        Self.convertPreflight(pg_modifier_preflight_solidify(rawRef, createRim, maxTriangles))
    }

    public func applySolidify(
        thickness: Double,
        offset: Double,
        createRim: Bool,
        maxTriangles: UInt64 = UInt64(MeshBudget.triangles)
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_modifier_solidify(rawRef, thickness, offset, createRim, maxTriangles, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Solidify modifier failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func preflightSubdivide(
        levels: UInt32, maxTriangles: UInt64 = UInt64(MeshBudget.triangles), useSplitHistory: Bool = true
    ) -> MeshPreflightResult {
        let preflight = useSplitHistory ? pg_modifier_preflight_subdivide : pg_modifier_preflight_subdivide_faces
        return Self.convertPreflight(preflight(rawRef, levels, maxTriangles))
    }

    /// With `keepsFolds`, small faces that a pose folds over themselves stay whole, so every frame has the same faces.
    /// Without it they come split in two, which everything that edits a mesh needs.
    public func applySubdivide(
        levels: UInt32,
        preserveBoundaries: Bool,
        pinBoundaryCorners: Bool = false,
        maxTriangles: UInt64 = UInt64(MeshBudget.triangles),
        keepsFolds: Bool = false,
        useSplitHistory: Bool = true
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let subdivide = keepsFolds ? pg_modifier_subdivide_keeping_folds : pg_modifier_subdivide_with_corners
        let st = useSplitHistory
            ? subdivide(rawRef, levels, preserveBoundaries, pinBoundaryCorners, maxTriangles, &outMesh, &diagList)
            : pg_modifier_subdivide_faces(rawRef, levels, preserveBoundaries, pinBoundaryCorners, keepsFolds,
                                          maxTriangles, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Subdivide modifier failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    // MARK: - UV Authoring (SURF-01)

    public func uvProjectPlanar(faceIDs: [UInt64]? = nil, axis: Axis3D, scale: Double = 1.0) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st: PGStatus
        if let ids = faceIDs {
            st = ids.withUnsafeBufferPointer { pg_uv_project_planar(rawRef, $0.baseAddress, ids.count, axis.pgAxis, scale, &outMesh, &diagList) }
        } else {
            st = pg_uv_project_planar(rawRef, nil, 0, axis.pgAxis, scale, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Planar UV projection failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvProjectBox(faceIDs: [UInt64]? = nil, scale: Double = 1.0) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st: PGStatus
        if let ids = faceIDs {
            st = ids.withUnsafeBufferPointer { pg_uv_project_box(rawRef, $0.baseAddress, ids.count, scale, &outMesh, &diagList) }
        } else {
            st = pg_uv_project_box(rawRef, nil, 0, scale, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Box UV projection failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvProjectCylindrical(faceIDs: [UInt64]? = nil, axis: Axis3D, scale: Double = 1.0) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st: PGStatus
        if let ids = faceIDs {
            st = ids.withUnsafeBufferPointer { pg_uv_project_cylindrical(rawRef, $0.baseAddress, ids.count, axis.pgAxis, scale, &outMesh, &diagList) }
        } else {
            st = pg_uv_project_cylindrical(rawRef, nil, 0, axis.pgAxis, scale, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Cylindrical UV projection failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvUnwrapLSCM(faceIDs: [UInt64]? = nil) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st: PGStatus
        if let ids = faceIDs {
            st = ids.withUnsafeBufferPointer { pg_uv_unwrap_lscm(rawRef, $0.baseAddress, ids.count, &outMesh, &diagList) }
        } else {
            st = pg_uv_unwrap_lscm(rawRef, nil, 0, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "UV unwrap failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvGetIslands() -> Result<[UVIslandInfo], PolyCoreError> {
        var list = PGUVIslandList(islands: nil, count: 0)
        defer { pg_uv_island_list_free(&list) }
        let st = pg_uv_get_islands(rawRef, &list)
        guard st == PG_OK else {
            return .failure(makeGeometryError(st, diagnostics: [], fallback: "Failed to query UV islands"))
        }
        guard let ptr = list.islands, list.count > 0 else { return .success([]) }
        let items = UnsafeBufferPointer(start: ptr, count: list.count).map { isl in
            UVIslandInfo(
                islandID: isl.islandID,
                faceIDs: extractIDs(isl.faceIDs),
                cornerIDs: extractIDs(isl.cornerIDs),
                minUV: SIMD2<Float>(isl.minUV.x, isl.minUV.y),
                maxUV: SIMD2<Float>(isl.maxUV.x, isl.maxUV.y),
                pinned: isl.pinned
            )
        }
        return .success(items)
    }

    public func uvSetPins(cornerIDs: [UInt64], pinned: Bool) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = cornerIDs.withUnsafeBufferPointer {
            pg_uv_set_pins(rawRef, $0.baseAddress, cornerIDs.count, pinned, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Set UV pins failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvTransformCorners(
        cornerIDs: [UInt64],
        translate: SIMD2<Float>,
        rotationRadians: Float,
        scale: SIMD2<Float>,
        pivot: SIMD2<Float>
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = cornerIDs.withUnsafeBufferPointer {
            pg_uv_transform_corners(
                rawRef,
                $0.baseAddress,
                cornerIDs.count,
                PGVec2f(x: translate.x, y: translate.y),
                rotationRadians,
                PGVec2f(x: scale.x, y: scale.y),
                PGVec2f(x: pivot.x, y: pivot.y),
                &outMesh,
                &diagList
            )
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "UV transform failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvEqualizeTexelDensity(targetTexelsPerMeter: Double, textureSize: UInt32 = 2048) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_uv_equalize_texel_density(rawRef, targetTexelsPerMeter, textureSize, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Equalize texel density failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvPackIslands(textureSize: UInt32 = 2048, paddingPixels: UInt32 = 4) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_uv_pack_islands(rawRef, textureSize, paddingPixels, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "UV pack failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvStitchEdges(edgeIDs: [UInt64]) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = edgeIDs.withUnsafeBufferPointer {
            pg_uv_stitch_edges(rawRef, $0.baseAddress, edgeIDs.count, &outMesh, &diagList)
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "UV stitch failed"))
        }
        return .success((MeshHandle(takingOwnership: ref), diags))
    }

    public func uvAnalyze() -> Result<UVAnalysisReport, PolyCoreError> {
        var analysis = PGUVAnalysis(
            overlappingFaces: PGIDList(ids: nil, count: 0),
            flippedFaces: PGIDList(ids: nil, count: 0),
            collapsedFaces: PGIDList(ids: nil, count: 0),
            islandCount: 0,
            coverage: 0
        )
        defer { pg_uv_analysis_free(&analysis) }
        let st = pg_uv_analyze(rawRef, &analysis)
        guard st == PG_OK else {
            return .failure(makeGeometryError(st, diagnostics: [], fallback: "UV analysis failed"))
        }
        return .success(UVAnalysisReport(
            overlappingFaces: extractIDs(analysis.overlappingFaces),
            flippedFaces: extractIDs(analysis.flippedFaces),
            collapsedFaces: extractIDs(analysis.collapsedFaces),
            islandCount: analysis.islandCount,
            coverage: analysis.coverage
        ))
    }

    // MARK: - Sculpting (GEO-04)

    public func beginSculptSession() -> Result<SculptSessionHandle, PolyCoreError> {
        var session: PGSculptSessionRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_sculpt_session_begin(rawRef, &session, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let session else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Failed to start sculpt session"))
        }
        return .success(SculptSessionHandle(takingOwnership: session))
    }

    public func invertMask() -> Result<MeshHandle, PolyCoreError> {
        var outMesh: PGMeshRef?
        let st = pg_mesh_mask_invert(rawRef, &outMesh)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: [], fallback: "Invert mask failed"))
        }
        return .success(MeshHandle(takingOwnership: ref))
    }

    public func clearMask() -> Result<MeshHandle, PolyCoreError> {
        var outMesh: PGMeshRef?
        let st = pg_mesh_mask_clear(rawRef, &outMesh)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: [], fallback: "Clear mask failed"))
        }
        return .success(MeshHandle(takingOwnership: ref))
    }

    // MARK: - V1.3 Advanced Modeling, Curves, Remeshing, Decimation & High-to-Low Baking

    public func boolean(
        with other: MeshHandle,
        otherToSelf: simd_double4x4 = matrix_identity_double4x4,
        op: BooleanOperation
    ) -> Result<MeshHandle, PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_mesh_boolean(rawRef, other.rawRef, otherToSelf.pgMat4d, op.pgOp, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Boolean \(op.displayName.lowercased()) failed"))
        }
        return .success(MeshHandle(takingOwnership: ref))
    }

    public func bisect(
        planeOrigin: SIMD3<Double>,
        planeNormal: SIMD3<Double>,
        clearInner: Bool = false,
        clearOuter: Bool = false,
        fillCap: Bool = true
    ) -> Result<MeshHandle, PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_mesh_bisect(
            rawRef,
            planeOrigin.pgVec3d,
            planeNormal.pgVec3d,
            clearInner,
            clearOuter,
            fillCap,
            &outMesh,
            &diagList
        )
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Mesh bisect failed"))
        }
        return .success(MeshHandle(takingOwnership: ref))
    }

    public static func curveSweep(
        id: MeshID = MeshID(),
        pathPoints: [SIMD3<Double>],
        closedPath: Bool = false,
        profilePoints: [SIMD2<Float>]? = nil,
        defaultRadius: Double = 0.1,
        defaultProfileSegments: UInt32 = 16,
        capEnds: Bool = true
    ) -> MeshHandle {
        let pgPath = pathPoints.map(\.pgVec3d)
        let pgProfile = profilePoints?.map { PGVec2f(x: $0.x, y: $0.y) }
        let ref: PGMeshRef? = id.withUUIDBytes { uuidPtr in
            pgPath.withUnsafeBufferPointer { pathBuf in
                if let prof = pgProfile {
                    return prof.withUnsafeBufferPointer { profBuf in
                        pg_mesh_create_curve_sweep(
                            uuidPtr,
                            pathBuf.baseAddress,
                            pgPath.count,
                            closedPath,
                            profBuf.baseAddress,
                            prof.count,
                            defaultRadius,
                            defaultProfileSegments,
                            capEnds
                        )
                    }
                } else {
                    return pg_mesh_create_curve_sweep(
                        uuidPtr,
                        pathBuf.baseAddress,
                        pgPath.count,
                        closedPath,
                        nil,
                        0,
                        defaultRadius,
                        defaultProfileSegments,
                        capEnds
                    )
                }
            }
        }
        if let ref {
            return MeshHandle(takingOwnership: ref)
        }
        return MeshHandle.empty(id: id)
    }

    public static func lathe(
        id: MeshID = MeshID(),
        profileRY: [SIMD2<Float>],
        radialSegments: UInt32 = 32,
        sweepRadians: Double = 2.0 * .pi,
        capEnds: Bool = true
    ) -> MeshHandle {
        let pgProfile = profileRY.map { PGVec2f(x: $0.x, y: $0.y) }
        let ref: PGMeshRef? = id.withUUIDBytes { uuidPtr in
            pgProfile.withUnsafeBufferPointer { profBuf in
                pg_mesh_create_lathe(
                    uuidPtr,
                    profBuf.baseAddress,
                    pgProfile.count,
                    radialSegments,
                    sweepRadians,
                    capEnds
                )
            }
        }
        if let ref {
            return MeshHandle(takingOwnership: ref)
        }
        return MeshHandle.empty(id: id)
    }

    public static func extrude2DPolygons(
        id: MeshID = MeshID(),
        polygons: [[SIMD2<Float>]],
        depth: Double,
        bevelSize: Double = 0.0
    ) -> Result<MeshHandle, PolyCoreError> {
        let validPolys = polygons.filter { $0.count >= 3 }
        guard !validPolys.isEmpty else {
            return .failure(.invalidOperation("At least one 2D polygon with >= 3 vertices is required for extrusion."))
        }
        var flatPoints: [PGVec2f] = []
        var counts: [UInt32] = []
        counts.reserveCapacity(validPolys.count)
        for poly in validPolys {
            counts.append(UInt32(poly.count))
            for pt in poly {
                flatPoints.append(PGVec2f(x: pt.x, y: pt.y))
            }
        }
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = id.withUUIDBytes { uuidPtr in
            flatPoints.withUnsafeBufferPointer { ptsBuf in
                counts.withUnsafeBufferPointer { cntBuf in
                    pg_mesh_extrude_2d_polygons(
                        uuidPtr,
                        ptsBuf.baseAddress,
                        flatPoints.count,
                        cntBuf.baseAddress,
                        counts.count,
                        depth,
                        bevelSize,
                        &outMesh,
                        &diagList
                    )
                }
            }
        }
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "2D polygon extrusion failed"))
        }
        return .success(MeshHandle(takingOwnership: ref))
    }

    public func voxelRemesh(
        voxelSize: Double,
        maxResolution: UInt32 = 128
    ) -> Result<MeshHandle, PolyCoreError> {
        guard voxelSize.isFinite && voxelSize > 1e-6 else {
            return .failure(.invalidOperation("Voxel size must be finite and greater than 1e-6 m."))
        }
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_mesh_voxel_remesh(rawRef, voxelSize, maxResolution, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "Voxel remesh failed"))
        }
        let result = MeshHandle(takingOwnership: ref)
        return hasFaceSets ? Result { try result.takingFaceSets(from: self) }.mapError { $0 as? PolyCoreError ?? .invalidOperation($0.localizedDescription) }
            : .success(result)
    }

    public func decimateQEM(
        targetRatio: Double,
        preserveBoundaries: Bool = true
    ) -> Result<MeshHandle, PolyCoreError> {
        guard targetRatio.isFinite && targetRatio > 0.01 && targetRatio < 1.0 else {
            return .failure(.invalidOperation("Decimation targetRatio must be strictly between 0.01 and 1.0."))
        }
        var outMesh: PGMeshRef?
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagList) }
        let st = pg_mesh_decimate_qem(rawRef, targetRatio, preserveBoundaries, &outMesh, &diagList)
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ref = outMesh else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "QEM decimation failed"))
        }
        return .success(MeshHandle(takingOwnership: ref))
    }

    public func bakeMaps(
        from highPoly: MeshHandle,
        highToLow: simd_double4x4 = matrix_identity_double4x4,
        mapType: BakeMapType,
        width: Int,
        height: Int,
        cageDistance: Double = 0.15,
        aoSamples: Int = 32,
        marginPixels: Int = 8
    ) -> Result<Data, PolyCoreError> {
        guard width >= 16 && width <= 8192 && height >= 16 && height <= 8192 else {
            return .failure(.invalidOperation("Bake map dimensions must be in 16...8192."))
        }
        guard cageDistance.isFinite && cageDistance > 0 else {
            return .failure(.invalidOperation("Bake cageDistance must be finite and positive."))
        }
        var outBuf = PGByteBuffer(data: nil, size: 0)
        var diagList = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_byte_buffer_free(&outBuf)
            pg_diagnostic_list_free(&diagList)
        }
        let st = pg_bake_high_to_low(
            rawRef,
            highPoly.rawRef,
            highToLow.pgMat4d,
            mapType.pgMapType,
            UInt32(width),
            UInt32(height),
            cageDistance,
            UInt32(max(1, aoSamples)),
            UInt32(max(0, marginPixels)),
            &outBuf,
            &diagList
        )
        let diags = extractDiagnostics(diagList)
        guard st == PG_OK, let ptr = outBuf.data, outBuf.size == width * height * 4 else {
            return .failure(makeGeometryError(st, diagnostics: diags, fallback: "High-to-low map baking failed"))
        }
        return .success(Data(bytes: ptr, count: outBuf.size))
    }

    public func bakeMapPNG(
        from highPoly: MeshHandle,
        highToLow: simd_double4x4 = matrix_identity_double4x4,
        mapType: BakeMapType,
        width: Int,
        height: Int,
        cageDistance: Double = 0.15,
        aoSamples: Int = 32,
        marginPixels: Int = 8,
        isSRGB: Bool? = nil
    ) -> Result<Data, PolyCoreError> {
        switch bakeMaps(
            from: highPoly,
            highToLow: highToLow,
            mapType: mapType,
            width: width,
            height: height,
            cageDistance: cageDistance,
            aoSamples: aoSamples,
            marginPixels: marginPixels
        ) {
        case .success(let rgba8):
            return Self.encodeRGBA8ToPNG(
                rgba8: rgba8,
                width: width,
                height: height,
                isSRGB: isSRGB ?? mapType.prefersSRGBEncoding,
                preserveAlpha: false
            )
        case .failure(let err):
            return .failure(err)
        }
    }

    /// Encodes tightly packed 8-bit RGBA pixels (`width * height * 4`) to a color-tagged sRGB or linear-sRGB PNG via CoreGraphics + ImageIO.
    public static func encodeRGBA8ToPNG(
        rgba8: Data,
        width: Int,
        height: Int,
        isSRGB: Bool = true,
        preserveAlpha: Bool = true
    ) -> Result<Data, PolyCoreError> {
        guard width > 0, height > 0, rgba8.count == width * height * 4 else {
            return .failure(.invalidOperation("RGBA8 pixel buffer size mismatch for \(width)x\(height)."))
        }
        let colorSpaceName: CFString = isSRGB ? CGColorSpace.sRGB : CGColorSpace.linearSRGB
        guard let colorSpace = CGColorSpace(name: colorSpaceName) else {
            return .failure(.invalidOperation("Failed to create CGColorSpace for PNG encoding."))
        }
        let alphaInfo: CGImageAlphaInfo = preserveAlpha ? .last : .noneSkipLast
        let bitmapInfo = CGBitmapInfo(rawValue: alphaInfo.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)

        guard let provider = CGDataProvider(data: rgba8 as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return .failure(.invalidOperation("Failed to construct CGImage from RGBA8 pixel buffer."))
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return .failure(.invalidOperation("Failed to create PNG CGImageDestination."))
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return .failure(.invalidOperation("Failed to finalize PNG image encoding."))
        }
        return .success(mutableData as Data)
    }

    // MARK: - V1.9 One-Click Mesh Auto-Repair

    public struct MeshRepairReport: Sendable, Hashable, Codable {
        public let weldedVertices: Int
        public let removedDegenerateFaces: Int
        public let removedDuplicateFaces: Int
        public let filledHoles: Int
        public let flippedFaces: Int
        public let openBoundaryEdgesAfter: Int
        public let isManifoldAfter: Bool
        public let isWatertightAfter: Bool

        public init(
            weldedVertices: Int,
            removedDegenerateFaces: Int,
            removedDuplicateFaces: Int,
            filledHoles: Int,
            flippedFaces: Int,
            openBoundaryEdgesAfter: Int,
            isManifoldAfter: Bool,
            isWatertightAfter: Bool
        ) {
            self.weldedVertices = weldedVertices
            self.removedDegenerateFaces = removedDegenerateFaces
            self.removedDuplicateFaces = removedDuplicateFaces
            self.filledHoles = filledHoles
            self.flippedFaces = flippedFaces
            self.openBoundaryEdgesAfter = openBoundaryEdgesAfter
            self.isManifoldAfter = isManifoldAfter
            self.isWatertightAfter = isWatertightAfter
        }
    }

    public func autoRepair(
        weldTolerance: Double = 1e-5,
        fillHoles: Bool = true,
        maxHoleEdges: UInt32 = 32,
        recalculateNormals: Bool = true
    ) -> Result<(mesh: MeshHandle, report: MeshRepairReport), PolyCoreError> {
        var outRef: PGMeshRef?
        var pgRep = PGMeshRepairReport(
            weldedVertices: 0,
            removedDegenerateFaces: 0,
            removedDuplicateFaces: 0,
            filledHoles: 0,
            flippedFaces: 0,
            openBoundaryEdgesAfter: 0,
            isManifoldAfter: false,
            isWatertightAfter: false
        )
        var diags = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diags) }

        let status = pg_mesh_auto_repair(
            rawRef,
            weldTolerance,
            fillHoles,
            maxHoleEdges,
            recalculateNormals,
            &outRef,
            &pgRep,
            &diags
        )
        guard status == PG_OK, let ref = outRef else {
            let parsedDiags = extractDiagnostics(diags)
            return .failure(makeGeometryError(status, diagnostics: parsedDiags, fallback: "Mesh auto-repair failed"))
        }
        let report = MeshRepairReport(
            weldedVertices: Int(pgRep.weldedVertices),
            removedDegenerateFaces: Int(pgRep.removedDegenerateFaces),
            removedDuplicateFaces: Int(pgRep.removedDuplicateFaces),
            filledHoles: Int(pgRep.filledHoles),
            flippedFaces: Int(pgRep.flippedFaces),
            openBoundaryEdgesAfter: Int(pgRep.openBoundaryEdgesAfter),
            isManifoldAfter: pgRep.isManifoldAfter,
            isWatertightAfter: pgRep.isWatertightAfter
        )
        return .success((MeshHandle(takingOwnership: ref), report))
    }

    // MARK: - V2.4 One-Click Smart UV Auto-Seam, LSCM Unwrap, Texel Equalizer & Island Pack

    public struct SmartUVUnwrapReport: Sendable, Hashable {
        public let autoSeamEdgeCount: Int
        public let islandCount: Int
        public let uvCoverageFraction: Double
        public let overlappingFaceCount: Int
        public let flippedFaceCount: Int
        public let targetTexelsPerMeter: Double
    }

    /// One-click Smart UV Auto-Seam + LSCM Unwrap + Texel Density Normalization + Gutter Pack.
    public func uvSmartUnwrap(
        angleThresholdDegrees: Double = 45.0,
        textureSize: UInt32 = 2048,
        paddingPixels: UInt32 = 4,
        equalizeTexelDensity: Bool = true,
        targetTexelsPerMeter: Double = 512.0,
        clearExistingSeams: Bool = false
    ) -> Result<(mesh: MeshHandle, report: SmartUVUnwrapReport), PolyCoreError> {
        let clampedAngle = max(5.0, min(175.0, angleThresholdDegrees))
        let cosThresh = cos(clampedAngle * .pi / 180.0)
        let seamFlag = UInt32(PG_EDGE_SEAM.rawValue)

        var working = self
        if clearExistingSeams {
            let existingSeams = working.edges.filter { ($0.flags & seamFlag) != 0 }.map(\.id)
            if !existingSeams.isEmpty {
                if case .success(let cleared) = working.setEdgeFlags(edgeIDs: existingSeams, setFlags: 0, clearFlags: seamFlag) {
                    working = cleared.mesh
                }
            }
        }

        // Fast O(F + E) dihedral angle seam detection using local vertex/face arrays
        let verts = working.vertices
        let faces = working.faces
        let corners = working.corners
        var vIdxByID: [UInt64: Int] = [:]
        vIdxByID.reserveCapacity(verts.count)
        for (i, v) in verts.enumerated() { vIdxByID[v.id] = i }

        var faceNormals = [SIMD3<Double>](repeating: SIMD3<Double>(0, 1, 0), count: faces.count)
        var edgeFaces: [UInt64: [Int]] = [:]
        edgeFaces.reserveCapacity(working.edgeCount)

        for (fi, f) in faces.enumerated() {
            let start = Int(f.cornerStart), cnt = Int(f.cornerCount)
            guard cnt >= 3, start + cnt <= corners.count else { continue }
            var n = SIMD3<Double>.zero
            for k in 0..<cnt {
                let c0 = corners[start + k]
                let c1 = corners[start + ((k + 1) % cnt)]
                edgeFaces[c0.edgeID, default: []].append(fi)
                if let i0 = vIdxByID[c0.vertexID], let i1 = vIdxByID[c1.vertexID] {
                    let p0 = SIMD3<Double>(verts[i0].position.x, verts[i0].position.y, verts[i0].position.z)
                    let p1 = SIMD3<Double>(verts[i1].position.x, verts[i1].position.y, verts[i1].position.z)
                    n.x += (p0.y - p1.y) * (p0.z + p1.z)
                    n.y += (p0.z - p1.z) * (p0.x + p1.x)
                    n.z += (p0.x - p1.x) * (p0.y + p1.y)
                }
            }
            let len = simd_length(n)
            faceNormals[fi] = len > 1e-12 ? (n / len) : SIMD3<Double>(0, 1, 0)
        }

        var seamEdgeIDs: [UInt64] = []
        for (eid, fis) in edgeFaces where fis.count == 2 {
            if simd_dot(faceNormals[fis[0]], faceNormals[fis[1]]) < cosThresh {
                seamEdgeIDs.append(eid)
            }
        }
        // A smooth shape has none of these. It is cut where it would fold.
        let safeTexels = max(16.0, min(8192.0, targetTexelsPerMeter)), added: Set<UInt64>
        do {
            (working, added) = try working.uvUnfolded(cutting: seamEdgeIDs, textureSize: textureSize, paddingPixels: paddingPixels,
                                                      texelsPerMeter: equalizeTexelDensity ? safeTexels : nil)
        } catch let error as PolyCoreError { return .failure(error) } catch { return .failure(.invalidOperation("The unwrap was cancelled.")) }

        let islands = (try? working.uvGetIslands().get()) ?? []
        let analysis = try? working.uvAnalyze().get()
        let report = SmartUVUnwrapReport(
            autoSeamEdgeCount: added.count,
            islandCount: max(1, analysis?.islandCount ?? islands.count),
            uvCoverageFraction: analysis?.coverage ?? 0.0,
            overlappingFaceCount: analysis?.overlappingFaces.count ?? 0,
            flippedFaceCount: analysis?.flippedFaces.count ?? 0,
            targetTexelsPerMeter: safeTexels
        )
        return .success((working, report))
    }

    /// Flattens the whole mesh so that no face lies on another, scales the pieces and packs them.
    /// Pieces that would fold get more cuts, all others keep the ones they have.
    /// - Parameters:
    ///   - edges: Cuts to start with, besides those the mesh has.
    ///   - texelsPerMeter: The same detail for every piece, or nil to leave their sizes to the unwrap.
    /// - Returns: The mesh, and the edges that were cut.
    public func uvUnfolded(cutting edges: [UInt64] = [], textureSize: UInt32 = 2048, paddingPixels: UInt32 = 4,
                           texelsPerMeter: Double? = 512) throws -> (mesh: MeshHandle, cuts: Set<UInt64>) {
        func lay(_ flat: MeshHandle) -> MeshHandle {
            var flat = flat
            if let texelsPerMeter, case .success(let even) = flat.uvEqualizeTexelDensity(targetTexelsPerMeter: texelsPerMeter, textureSize: textureSize) { flat = even.mesh }
            if case .success(let packed) = flat.uvPackIslands(textureSize: textureSize, paddingPixels: paddingPixels) { flat = packed.mesh }
            return flat
        }
        let seam = UInt32(PG_EDGE_SEAM.rawValue)
        let cut = edges.isEmpty ? self : try setEdgeFlags(edgeIDs: edges.sorted(), setFlags: seam, clearFlags: 0).get().mesh
        var unfolding = UVUnfolding(cut, lay: lay)
        try unfolding.run()
        return (unfolding.mesh, unfolding.cuts.union(edges))
    }

    // MARK: - V9.1 Blender Parity Edit-Mode Modeling Operations

    /// Replace positions on a validated topology clone, retaining every
    /// persistent ID, sculpt mask, edge, corner and face attribute.
    public func rebuildingWithPositions(_ newPositions: [SIMD3<Double>]) -> Result<MeshHandle, PolyCoreError> {
        guard newPositions.count == vertexCount else {
            return .failure(.invalidOperation("Vertex count mismatch in mesh rebuild."))
        }
        var outMesh: PGMeshRef?
        var diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = newPositions.map(\.pgVec3d).withUnsafeBufferPointer {
            pg_mesh_replace_positions(rawRef, $0.baseAddress, $0.count, &outMesh, &diagnostics)
        }
        guard status == PG_OK, let result = outMesh else {
            return .failure(makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics),
                                              fallback: "Invalid vertex positions"))
        }
        return .success(MeshHandle(takingOwnership: result))
    }

    /// Does now what the first frame of a moving mesh would otherwise wait for. Changes nothing one can see.
    public func prepareForBending() {
        for mesh in [self, splitForBending()].compactMap({ $0 }) {
            _ = mesh.contentHashHex
            _ = mesh.validateForModifierApplication()
        }
    }

    /// `rebuildingWithPositions` for one frame of a moving mesh: the same answer, quickly and without reasons.
    public func deformed(to positions: [SIMD3<Double>]) -> MeshHandle? {
        var moved: PGMeshRef?
        let status = positions.map(\.pgVec3d).withUnsafeBufferPointer { pg_mesh_deform_positions(rawRef, $0.baseAddress, $0.count, &moved) }
        guard status == PG_OK, let moved else { return nil }
        return MeshHandle(takingOwnership: moved)
    }

    /// `deformed` for a surface that goes straight into Subdivide. Four-sided faces that fold over themselves stay, so that
    /// the smooth surface comes from the same faces in every frame.
    public func deformedKeepingFolds(to positions: [SIMD3<Double>]) -> MeshHandle? {
        var moved: PGMeshRef?
        let status = positions.map(\.pgVec3d).withUnsafeBufferPointer { pg_mesh_deform_positions_keeping_folds(rawRef, $0.baseAddress, $0.count, &moved) }
        guard status == PG_OK, let moved else { return nil }
        return MeshHandle(takingOwnership: moved)
    }

    /// `deformed`, in triangles where a larger face folds over itself.
    public func bent(to positions: [SIMD3<Double>]) -> MeshHandle? { deformed(to: positions) ?? splitForBending()?.deformed(to: positions) }

    /// Computes area-weighted smooth vertex normals across all vertices in index order.
    private func computeSmoothVertexNormals() -> ([SIMD3<Double>], [SIMD3<Double>]) {
        let verts = self.vertices
        let positions = verts.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        var vIdxByID: [UInt64: Int] = [:]
        vIdxByID.reserveCapacity(verts.count)
        for (i, v) in verts.enumerated() { vIdxByID[v.id] = i }

        var accum = Array(repeating: SIMD3<Double>.zero, count: verts.count)
        let faces = self.faces
        let corners = self.corners
        for f in faces {
            let start = Int(f.cornerStart), cnt = Int(f.cornerCount)
            guard cnt >= 3, start + cnt <= corners.count else { continue }
            var n = SIMD3<Double>.zero
            var fVerts: [Int] = []
            fVerts.reserveCapacity(cnt)
            for k in 0..<cnt {
                if let idx = vIdxByID[corners[start + k].vertexID] {
                    fVerts.append(idx)
                }
            }
            guard fVerts.count >= 3 else { continue }
            for k in 0..<fVerts.count {
                let p0 = positions[fVerts[k]]
                let p1 = positions[fVerts[(k + 1) % fVerts.count]]
                n.x += (p0.y - p1.y) * (p0.z + p1.z)
                n.y += (p0.z - p1.z) * (p0.x + p1.x)
                n.z += (p0.x - p1.x) * (p0.y + p1.y)
            }
            for idx in fVerts {
                accum[idx] += n
            }
        }
        let normals = accum.map { v -> SIMD3<Double> in
            let len = simd_length(v)
            return len > 1e-12 ? (v / len) : SIMD3<Double>(0, 1, 0)
        }
        return (positions, normals)
    }

    public func pokeFaces(faceIDs: [UInt64]?, offset: Double = 0.0) -> Result<MeshHandle, PolyCoreError> {
        refineFaces(faceIDs: faceIDs, cuts: 0, offset: offset)
    }

    private func refineFaces(faceIDs: [UInt64]?, cuts: UInt32, offset: Double) -> Result<MeshHandle, PolyCoreError> {
        var outMesh: PGMeshRef?
        var diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = (faceIDs ?? []).withUnsafeBufferPointer {
            pg_mesh_refine_faces(rawRef, $0.baseAddress, $0.count, cuts, offset,
                                 UInt64(MeshBudget.triangles), &outMesh, &diagnostics)
        }
        guard status == PG_OK, let result = outMesh else {
            return .failure(makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics),
                                              fallback: "Face refinement failed"))
        }
        return .success(MeshHandle(takingOwnership: result))
    }

    /// Blender-parity Shrink / Fatten (Alt+S): moves selected vertices (or all vertices if nil/empty) along their smooth vertex normals.
    public func shrinkFatten(vertexIDs: [UInt64]?, distance: Double) -> Result<MeshHandle, PolyCoreError> {
        guard distance.isFinite else { return .failure(.invalidOperation("Shrink/Fatten distance must be finite.")) }
        let verts = self.vertices
        guard !verts.isEmpty else { return .failure(.invalidOperation("Mesh has no vertices.")) }
        let targetSet: Set<UInt64>? = (vertexIDs != nil && !(vertexIDs!.isEmpty)) ? Set(vertexIDs!) : nil
        var (positions, normals) = computeSmoothVertexNormals()
        for (i, v) in verts.enumerated() {
            if targetSet == nil || targetSet!.contains(v.id) {
                positions[i] += normals[i] * distance
            }
        }
        return rebuildingWithPositions(positions)
    }

    /// Blender-parity Laplacian Smooth Vertices: iteratively relaxes selected vertices (or all if nil/empty) toward neighbor averages.
    public func smoothVertices(vertexIDs: [UInt64]?, factor: Double = 0.5, iterations: Int = 3) -> Result<MeshHandle, PolyCoreError> {
        let clampedFactor = max(0.0, min(1.0, factor))
        let clampedIter = max(1, min(64, iterations))
        let verts = self.vertices
        guard !verts.isEmpty else { return .failure(.invalidOperation("Mesh has no vertices.")) }
        let targetSet: Set<UInt64>? = (vertexIDs != nil && !(vertexIDs!.isEmpty)) ? Set(vertexIDs!) : nil

        var positions = verts.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        var vIdxByID: [UInt64: Int] = [:]
        vIdxByID.reserveCapacity(verts.count)
        for (i, v) in verts.enumerated() { vIdxByID[v.id] = i }

        var neighbors = Array(repeating: [Int](), count: verts.count)
        for e in self.edges {
            if let a = vIdxByID[e.v0], let b = vIdxByID[e.v1] {
                neighbors[a].append(b)
                neighbors[b].append(a)
            }
        }

        let activeFlags = verts.map { targetSet == nil || targetSet!.contains($0.id) }
        for _ in 0..<clampedIter {
            var nextPos = positions
            for i in 0..<positions.count where activeFlags[i] {
                let adj = neighbors[i]
                guard !adj.isEmpty else { continue }
                var avg = SIMD3<Double>.zero
                for nIdx in adj { avg += positions[nIdx] }
                avg /= Double(adj.count)
                nextPos[i] = positions[i] + (avg - positions[i]) * clampedFactor
            }
            positions = nextPos
        }
        return rebuildingWithPositions(positions)
    }

    /// Blender-parity To Sphere / Circularize (Shift+Alt+S): morphs selected vertices toward a sphere of best-fit or explicit radius.
    public func toSphere(vertexIDs: [UInt64]?, factor: Double = 1.0, center: SIMD3<Double>? = nil, radius: Double? = nil) -> Result<MeshHandle, PolyCoreError> {
        let t = max(0.0, min(1.0, factor))
        let verts = self.vertices
        guard !verts.isEmpty else { return .failure(.invalidOperation("Mesh has no vertices.")) }
        let targetSet: Set<UInt64>? = (vertexIDs != nil && !(vertexIDs!.isEmpty)) ? Set(vertexIDs!) : nil

        var positions = verts.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        var activeIndices: [Int] = []
        activeIndices.reserveCapacity(verts.count)
        for (i, v) in verts.enumerated() where targetSet == nil || targetSet!.contains(v.id) {
            activeIndices.append(i)
        }
        guard !activeIndices.isEmpty else { return .failure(.invalidOperation("No vertices selected for To Sphere.")) }

        let sphereCenter: SIMD3<Double>
        if let c = center {
            sphereCenter = c
        } else {
            var sum = SIMD3<Double>.zero
            for i in activeIndices { sum += positions[i] }
            sphereCenter = sum / Double(activeIndices.count)
        }

        let sphereRadius: Double
        if let r = radius, r > 1e-6 {
            sphereRadius = r
        } else {
            var sumR = 0.0
            for i in activeIndices { sumR += simd_length(positions[i] - sphereCenter) }
            sphereRadius = max(sumR / Double(activeIndices.count), 1e-4)
        }

        for i in activeIndices {
            let delta = positions[i] - sphereCenter
            let len = simd_length(delta)
            guard len > 1e-9 else { continue }
            let targetPos = sphereCenter + (delta / len) * sphereRadius
            positions[i] = positions[i] + (targetPos - positions[i]) * t
        }
        return rebuildingWithPositions(positions)
    }

    /// Blender-parity Symmetrize: bisects along `axis = 0`, keeps the chosen half, mirrors it across the plane, and welds center vertices.
    public func symmetrize(axis: Axis3D = .x, positiveToNegative: Bool = true, weldTolerance: Double = 1e-4) -> Result<MeshHandle, PolyCoreError> {
        let normal = axis.unitVector
        // If positiveToNegative is true, we keep the +side (clearInner = true clears the negative half).
        let clearInner = positiveToNegative
        let clearOuter = !positiveToNegative
        let halfMesh: MeshHandle
        switch self.bisect(planeOrigin: .zero, planeNormal: normal, clearInner: clearInner, clearOuter: clearOuter, fillCap: false) {
        case .success(let cut):
            halfMesh = cut
        case .failure:
            // If mesh lies entirely on the kept side, bisect may report no intersection; mirror directly!
            halfMesh = self
        }
        return halfMesh.applyMirror(axis: axis, weldCenter: true, weldTolerance: max(1e-6, weldTolerance), bisect: false)
            .map(\.mesh)
    }

    /// Split selected faces and insert their shared edge samples into adjacent
    /// unselected faces so the result stays connected without T-junctions.
    public func subdivideFaces(faceIDs: [UInt64]?, cuts: Int = 1) -> Result<MeshHandle, PolyCoreError> {
        refineFaces(faceIDs: faceIDs, cuts: UInt32(min(4, max(1, cuts))), offset: 0)
    }

    /// Blender-parity Spin Tool: radially duplicates/sweeps selected faces (or entire mesh) around `axis` through `center`.
    public func spinFaces(
        faceIDs: [UInt64]?,
        axis: Axis3D = .y,
        center: SIMD3<Double> = .zero,
        angleDegrees: Double = 360.0,
        steps: Int = 8
    ) -> Result<MeshHandle, PolyCoreError> {
        let clampedSteps = max(2, min(64, steps))
        let clampedAngle = max(-720.0, min(720.0, angleDegrees))
        guard abs(clampedAngle) > 1e-4 else { return .failure(.invalidOperation("Spin angle must be non-zero.")) }

        // If a subset of faces is selected, separate their geometry cleanly into a sub-mesh and spin-join it onto self.
        let sourceMesh: MeshHandle
        if let fids = faceIDs, !fids.isEmpty, fids.count < self.faceCount {
            switch self.separateFaces(faceIDs: fids) {
            case .success(let sep): sourceMesh = sep.separated
            case .failure(let error): return .failure(error)
            }
        } else {
            sourceMesh = self
        }

        var accum = self
        let isFullCircle = abs(abs(clampedAngle) - 360.0) < 1e-3
        let count = isFullCircle ? (clampedSteps - 1) : clampedSteps
        let stepDeg = clampedAngle / Double(clampedSteps)
        let triangles = cornerCount - 2 * faceCount + count * (sourceMesh.cornerCount - 2 * sourceMesh.faceCount)
        guard triangles <= MeshBudget.triangles else {
            return .failure(.invalidOperation("Spin exceeds the triangle budget. Reduce the step count."))
        }
        for s in 1...max(1, count) {
            let q = Quatd(axis: axis.unitVector, angleDegrees: stepDeg * Double(s))
            let tToOrigin = Transform(translation: -center).matrix
            let rMat = Transform(rotation: q).matrix
            let tBack = Transform(translation: center).matrix
            let xform = tBack * rMat * tToOrigin
            switch accum.join(secondary: sourceMesh, secondaryToPrimary: xform) {
            case .success(let joined): accum = joined.mesh
            case .failure(let error): return .failure(error)
            }
        }
        return .success(accum)
    }

    // MARK: - V9.4 Blender Parity Global Sculpt Mesh Filters (Smooth, Inflate, Sharpen, Relax, Surface Noise)

    /// Applies a global Blender-parity Sculpt Mesh Filter respecting per-vertex sculpt masks.
    public func applySculptFilter(
        kind: SculptMeshFilterKind,
        strength: Double = 0.25,
        iterations: Int = 2,
        seed: UInt32 = 17
    ) -> Result<MeshHandle, PolyCoreError> {
        let verts = self.vertices
        guard !verts.isEmpty else { return .failure(.invalidOperation("Mesh has no vertices.")) }
        let clampedIter = max(1, min(24, iterations))
        var (positions, normals) = computeSmoothVertexNormals()
        let masks = verts.map { 1.0 - max(0.0, min(1.0, Double($0.mask))) }

        var vIdxByID: [UInt64: Int] = [:]
        vIdxByID.reserveCapacity(verts.count)
        for (i, v) in verts.enumerated() { vIdxByID[v.id] = i }
        var neighbors = Array(repeating: [Int](), count: verts.count)
        for e in self.edges {
            if let a = vIdxByID[e.v0], let b = vIdxByID[e.v1], a != b {
                neighbors[a].append(b)
                neighbors[b].append(a)
            }
        }

        switch kind {
        case .smooth:
            let alpha = max(0.0, min(1.0, abs(strength)))
            for _ in 0..<clampedIter {
                var next = positions
                for i in 0..<positions.count where masks[i] > 1e-6 && !neighbors[i].isEmpty {
                    var avg = SIMD3<Double>.zero
                    for nb in neighbors[i] { avg += positions[nb] }
                    avg /= Double(neighbors[i].count)
                    next[i] = positions[i] + (avg - positions[i]) * (alpha * masks[i])
                }
                positions = next
            }
        case .inflate:
            for i in 0..<positions.count where masks[i] > 1e-6 {
                positions[i] += normals[i] * (strength * masks[i])
            }
        case .sharpen:
            // Unsharp-mask Laplacian sharpening: amplifies local curvature detail!
            let alpha = max(0.0, min(0.85, abs(strength)))
            for _ in 0..<clampedIter {
                var next = positions
                for i in 0..<positions.count where masks[i] > 1e-6 && !neighbors[i].isEmpty {
                    var avg = SIMD3<Double>.zero
                    for nb in neighbors[i] { avg += positions[nb] }
                    avg /= Double(neighbors[i].count)
                    let detail = positions[i] - avg
                    next[i] = positions[i] + detail * (alpha * masks[i])
                }
                positions = next
            }
        case .relax:
            // Tangential Laplacian relaxation: equalizes edge lengths while preserving surface volume!
            let alpha = max(0.0, min(1.0, abs(strength)))
            for _ in 0..<clampedIter {
                var next = positions
                for i in 0..<positions.count where masks[i] > 1e-6 && !neighbors[i].isEmpty {
                    var avg = SIMD3<Double>.zero
                    for nb in neighbors[i] { avg += positions[nb] }
                    avg /= Double(neighbors[i].count)
                    let diff = avg - positions[i]
                    let n = normals[i]
                    let tang = diff - n * simd_dot(diff, n)
                    next[i] = positions[i] + tang * (alpha * masks[i])
                }
                positions = next
            }
        case .surfaceNoise:
            // Multi-octave 3D trigonometric organic rock/stone/clay surface texture along vertex normals!
            let sOff = Double(seed) * 1.37
            for i in 0..<positions.count where masks[i] > 1e-6 {
                let p = positions[i]
                let n1 = sin(p.x * 5.2 + sOff) * cos(p.y * 5.7 - sOff * 0.5) * sin(p.z * 5.4 + sOff * 0.3)
                let n2 = 0.5 * sin(p.x * 11.3 - p.z * 9.7 + sOff) * cos(p.y * 10.9 + sOff)
                let n3 = 0.25 * cos((p.x + p.y + p.z) * 19.1 + sOff)
                positions[i] += normals[i] * ((n1 + n2 + n3) * strength * masks[i])
            }
        }
        return rebuildingWithPositions(positions)
    }
}
