import Foundation
import PolyGeometry
import simd

/// An editable displacement grid. Rest control points lie at unit intervals,
/// centered at the origin. U varies fastest, followed by V and W.
public struct LatticeSource: Sendable, Hashable, Codable {
    public enum Interpolation: String, Sendable, Codable, CaseIterable {
        case linear, cardinal, catmullRom, bSpline

        fileprivate var native: PGLatticeInterpolation {
            switch self {
            case .linear: PG_LATTICE_LINEAR
            case .cardinal: PG_LATTICE_CARDINAL
            case .catmullRom: PG_LATTICE_CATMULL_ROM
            case .bSpline: PG_LATTICE_BSPLINE
            }
        }
    }

    public let resolutionU: Int
    public let resolutionV: Int
    public let resolutionW: Int
    public var offsets: [SIMD3<Double>]
    public var interpolationU: Interpolation
    public var interpolationV: Interpolation
    public var interpolationW: Interpolation

    public init(resolutionU: Int = 2, resolutionV: Int = 2, resolutionW: Int = 2,
                offsets: [SIMD3<Double>]? = nil, interpolationU: Interpolation = .bSpline,
                interpolationV: Interpolation = .bSpline, interpolationW: Interpolation = .bSpline) {
        self.resolutionU = resolutionU
        self.resolutionV = resolutionV
        self.resolutionW = resolutionW
        let valid = [resolutionU, resolutionV, resolutionW].allSatisfy { (1...64).contains($0) }
        self.offsets = offsets ?? Array(repeating: .zero, count: valid ? resolutionU * resolutionV * resolutionW : 0)
        self.interpolationU = interpolationU
        self.interpolationV = interpolationV
        self.interpolationW = interpolationW
    }

    public func validate() throws {
        guard [resolutionU, resolutionV, resolutionW].allSatisfy({ (1...64).contains($0) }) else {
            throw PolyCoreError.invalidOperation("Lattice resolution must be between 1 and 64 per axis.")
        }
        guard offsets.count == resolutionU * resolutionV * resolutionW else {
            throw PolyCoreError.invalidOperation("The lattice control point count does not match its resolution.")
        }
        guard offsets.allSatisfy(\.isFinite) else {
            throw PolyCoreError.invalidOperation("Lattice displacements must be finite.")
        }
    }

    public func restPoint(at index: Int) -> SIMD3<Double>? {
        guard offsets.indices.contains(index),
              [resolutionU, resolutionV, resolutionW].allSatisfy({ (1...64).contains($0) }),
              index < resolutionU * resolutionV * resolutionW else { return nil }
        return SIMD3(Double(index % resolutionU) - Double(resolutionU-1)/2,
                     Double((index / resolutionU) % resolutionV) - Double(resolutionV-1)/2,
                     Double(index / (resolutionU * resolutionV)) - Double(resolutionW-1)/2)
    }

    /// Fit the rest grid to object-local bounds. Give planar or linear cages
    /// enough thickness for a valid inverse and an editable off-plane handle.
    public static func fitting(
        _ mesh: MeshHandle, resolutionU: Int = 2, resolutionV: Int = 2, resolutionW: Int = 2
    ) throws -> (lattice: Self, transform: Transform) {
        let lattice = Self(resolutionU: resolutionU, resolutionV: resolutionV, resolutionW: resolutionW)
        try lattice.validate()
        let bounds = mesh.bounds
        guard bounds.isValid else { throw PolyCoreError.invalidOperation("The mesh has no lattice bounds.") }
        let extents = bounds.extents
        func spacing(_ span: Double, _ resolution: Int) -> Double {
            let size = span > 0 ? span : extents.max() * 0.1
            return max(Transform.minScaleMagnitude, size / Double(max(1, resolution-1)))
        }
        let scale = SIMD3(spacing(extents.x, resolutionU), spacing(extents.y, resolutionV),
                          spacing(extents.z, resolutionW))
        let transform = Transform(translation: bounds.center, scale: scale)
        try transform.validate()
        return (lattice, transform)
    }
}

public extension MeshHandle {
    /// Apply an editable lattice without changing element IDs or connectivity.
    func applyLattice(
        _ lattice: LatticeSource, latticeToSource: simd_double4x4 = matrix_identity_double4x4,
        strength: Double = 1, resourceBroker: ResourceBroker = .shared,
        priority: ResourcePriority = .foreground, documentID: DocumentID? = nil
    ) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        do { try lattice.validate() }
        catch let error as PolyCoreError { return .failure(error) }
        catch { return .failure(.invalidOperation(error.localizedDescription)) }
        guard strength.isFinite else { return .failure(.invalidOperation("Lattice strength must be finite.")) }
        let bytes = estimatedMemoryBytes * 2 + lattice.offsets.count * MemoryLayout<PGVec3d>.stride
        let lease: ResourceLease
        do {
            lease = try resourceBroker.acquire(.init(cpuScratchBytes: bytes), priority: priority, documentID: documentID)
        } catch {
            return .failure(.geometryFailure(status: .limitExceeded, message: error.localizedDescription, diagnostics: []))
        }
        defer { lease.release() }
        let u = PGLatticeAxis(count: UInt32(lattice.resolutionU), interpolation: lattice.interpolationU.native)
        let v = PGLatticeAxis(count: UInt32(lattice.resolutionV), interpolation: lattice.interpolationV.native)
        let w = PGLatticeAxis(count: UInt32(lattice.resolutionW), interpolation: lattice.interpolationW.native)
        var result: PGMeshRef?
        var diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = lattice.offsets.map(\.pgVec3d).withUnsafeBufferPointer { offsets in
            pg_mesh_apply_lattice(rawRef, u, v, w, offsets.baseAddress, offsets.count, latticeToSource.pgMat4d,
                                  strength, &result, &diagnostics)
        }
        let items = extractDiagnostics(diagnostics)
        guard status == PG_OK, let result else {
            return .failure(makeGeometryError(status, diagnostics: items, fallback: "Lattice deformation failed"))
        }
        return .success((MeshHandle(takingOwnership: result), items))
    }
}
