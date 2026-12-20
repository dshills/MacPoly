import Foundation
import PolyGeometry
import simd

/// All quantities use the querying mesh's local frame. Barycentric components
/// correspond to the three target corner IDs in order.
public struct SurfaceHit: Sendable {
    public let distance: Double
    public let point: SIMD3<Double>
    public let normal: SIMD3<Double>
    public let barycentric: SIMD3<Double>
    public let faceID: UInt64
    public let cornerIDs: SIMD3<UInt64>
    public let triangleInFace: UInt32

    fileprivate init?(_ hit: PGSurfaceHit) {
        guard hit.hit else { return nil }
        distance = hit.distance
        point = SIMD3(pgVec3d: hit.point)
        normal = SIMD3(pgVec3d: hit.normal)
        barycentric = SIMD3(pgVec3d: hit.barycentric)
        faceID = hit.faceID
        cornerIDs = SIMD3(hit.cornerIDs.0, hit.cornerIDs.1, hit.cornerIDs.2)
        triangleInFace = hit.triangleInFace
    }
}

public struct SurfaceTransferChannels: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let uv = Self(rawValue: PG_TRANSFER_UV.rawValue)
    public static let mask = Self(rawValue: PG_TRANSFER_MASK.rawValue)
    /// Copies numerical indices. Resolve slot bindings on the receiving object before publication.
    public static let materialSlot = Self(rawValue: PG_TRANSFER_MATERIAL_SLOT.rawValue)
    public static let normal = Self(rawValue: PG_TRANSFER_NORMAL.rawValue)
}

public struct SurfaceProjectionResult: Sendable {
    public let mesh: MeshHandle
    /// Transfer counts one sample per requested vertex, face or corner, even if
    /// a corner contributes both UV and normal. Shrinkwrap counts selected vertices.
    public let matchedCount: Int
    public let missedCount: Int
    public let diagnostics: [DiagnosticItem]
}

/// Immutable snapshot. Queries can run concurrently and the retained target
/// survives deletion. Resolve the live target before reusing a cached index.
public final class MeshSurfaceIndex: @unchecked Sendable {
    fileprivate let rawRef: PGSurfaceIndexRef
    fileprivate let broker: ResourceBroker
    fileprivate let priority: ResourcePriority
    fileprivate let documentID: DocumentID?
    private let lease: ResourceLease
    public let estimatedMemoryBytes: Int

    fileprivate init(_ ref: PGSurfaceIndexRef, broker: ResourceBroker, priority: ResourcePriority,
                     documentID: DocumentID?, lease: ResourceLease, bytes: Int) {
        self.rawRef = ref
        self.broker = broker
        self.priority = priority
        self.documentID = documentID
        self.lease = lease
        estimatedMemoryBytes = bytes
    }

    deinit { pg_surface_index_release(rawRef) }

    /// A zero search radius means unlimited distance.
    public func nearest(to point: SIMD3<Double>, maxDistance: Double = 0) -> SurfaceHit? {
        withExtendedLifetime(self) {
            SurfaceHit(pg_surface_nearest(rawRef, point.pgVec3d, maxDistance))
        }
    }

    /// A double-sided ray. Distance is measured along a normalized direction.
    public func raycast(origin: SIMD3<Double>, direction: SIMD3<Double>, maxDistance: Double = 0) -> SurfaceHit? {
        withExtendedLifetime(self) {
            SurfaceHit(pg_surface_raycast(rawRef, origin.pgVec3d, direction.pgVec3d, maxDistance))
        }
    }
}

private func surfaceRefusal(_ error: Error) -> PolyCoreError {
    .geometryFailure(status: .limitExceeded, message: error.localizedDescription, diagnostics: [])
}

public extension MeshHandle {
    /// Build one query index for many lookups. Pass inverse(sourceWorld) * targetWorld
    /// when the target and querying mesh are in different object spaces.
    func makeSurfaceIndex(
        targetToSource: simd_double4x4 = matrix_identity_double4x4,
        resourceBroker: ResourceBroker = .shared, priority: ResourcePriority = .foreground,
        documentID: DocumentID? = nil
    ) -> Result<MeshSurfaceIndex, PolyCoreError> {
        defer { withExtendedLifetime(self) {} }
        let bytes = Int(clamping: pg_surface_index_estimated_bytes(rawRef))
        let lease: ResourceLease
        do {
            lease = try resourceBroker.acquire(ResourceRequest(cpuScratchBytes: bytes),
                                               priority: priority, documentID: documentID)
        } catch { return .failure(surfaceRefusal(error)) }
        var result: PGSurfaceIndexRef?
        var diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = pg_surface_index_create(rawRef, targetToSource.pgMat4d, &result, &diagnostics)
        guard status == PG_OK, let result else {
            return .failure(makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics),
                                              fallback: "Could not index target surface"))
        }
        return .success(MeshSurfaceIndex(result, broker: resourceBroker, priority: priority,
                                         documentID: documentID, lease: lease, bytes: bytes))
    }

    /// Nil direction selects nearest surface. Offset is signed distance along
    /// the target's geometric normal. Nil vertexIDs selects the entire cage.
    func shrinkwrap(
        to index: MeshSurfaceIndex?, direction: SIMD3<Double>? = nil, bidirectional: Bool = false,
        offset: Double = 0, maxDistance: Double = 0, strength: Double = 1, vertexIDs: [UInt64]? = nil
    ) -> Result<SurfaceProjectionResult, PolyCoreError> {
        guard vertexIDs?.isEmpty != true else {
            return .failure(.invalidOperation("Select vertices to project."))
        }
        return projectSurface(index) { ref, report, mesh, diagnostics in
            (vertexIDs ?? []).withUnsafeBufferPointer { ids in
                func project(_ ray: UnsafePointer<PGVec3d>?) -> PGStatus {
                    pg_mesh_shrinkwrap(rawRef, ref, ray, bidirectional, offset, maxDistance, strength,
                                       ids.isEmpty ? nil : ids.baseAddress, ids.count, report, mesh, diagnostics)
                }
                if var ray = direction?.pgVec3d { return project(&ray) }
                return project(nil)
            }
        }
    }

    func transferAttributes(
        from index: MeshSurfaceIndex?, channels: SurfaceTransferChannels, maxDistance: Double = 0
    ) -> Result<SurfaceProjectionResult, PolyCoreError> {
        projectSurface(index) { ref, report, mesh, diagnostics in
            pg_mesh_transfer_attributes(rawRef, ref, channels.rawValue, maxDistance, report, mesh, diagnostics)
        }
    }

    private func projectSurface(
        _ index: MeshSurfaceIndex?,
        _ operation: (PGSurfaceIndexRef, UnsafeMutablePointer<PGSurfaceReport>,
                      UnsafeMutablePointer<PGMeshRef?>, UnsafeMutablePointer<PGDiagnosticList>) -> PGStatus
    ) -> Result<SurfaceProjectionResult, PolyCoreError> {
        guard let index else {
            return .failure(.invalidOperation("The surface target is missing. Choose an existing mesh."))
        }
        defer { withExtendedLifetime((self, index)) {} }
        let lease: ResourceLease
        do {
            lease = try index.broker.acquire(.init(cpuScratchBytes: estimatedMemoryBytes * 2),
                                              priority: index.priority, documentID: index.documentID)
        } catch { return .failure(surfaceRefusal(error)) }
        defer { lease.release() }
        var mesh: PGMeshRef?
        var report = PGSurfaceReport()
        var diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = operation(index.rawRef, &report, &mesh, &diagnostics)
        var items = extractDiagnostics(diagnostics)
        guard status == PG_OK, let mesh else {
            return .failure(makeGeometryError(status, diagnostics: items, fallback: "Surface projection failed"))
        }
        if report.missedCount > 0 {
            items.append(DiagnosticItem(code: "SURFACE_PARTIAL", severity: .warning,
                                        message: "\(report.missedCount) surface samples missed. Those records are unchanged."))
        }
        return .success(SurfaceProjectionResult(mesh: MeshHandle(takingOwnership: mesh),
                                                matchedCount: report.matchedCount, missedCount: report.missedCount,
                                                diagnostics: items))
    }
}
