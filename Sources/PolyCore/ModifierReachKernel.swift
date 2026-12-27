import Foundation
import PolyGeometry

public extension ModifierKind {
    /// How a modifier works on part of a mesh. Nil means it always changes the whole mesh.
    enum ReachStyle: Sendable { // `faces` are given the weights and choose for themselves
        case blend, bevel, solidify, faces
    }

    var reachStyle: ReachStyle? {
        switch self {
        case .simpleDeform, .displace, .smooth, .surface(.shrinkwrap), .surface(.lattice), .surface(.curve): return .blend
        case .bevel: return .bevel
        case .solidify: return .solidify
        case .surface(.shape(let operation)):
            switch operation {
            case .relief, .waves, .span, .follow: return .blend
            case .hide, .build, .body, .project: return .faces
            case .triangulate: return nil
            }
        default: return nil
        }
    }

    /// The kernel gives every new vertex the mask of the place it came from. The others build a surface of their own.
    var carriesMask: Bool {
        switch self {
        case .mirror, .array, .bevel, .solidify, .subdivide, .decimate, .surface(.weld), .surface(.curveArray): return true
        default: return false
        }
    }
}

public extension MeshHandle {
    typealias ReachResult = Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError>

    /// A copy whose sculpt mask holds `values`, one for each vertex in mesh order.
    func withMask(_ values: [Float]) -> MeshHandle? {
        var out: PGMeshRef?
        guard pg_mesh_with_mask(rawRef, values, values.count, &out) == PG_OK, let out else { return nil }
        return MeshHandle(takingOwnership: out)
    }

    func preflightBevel(segments: UInt32, filter: BevelFilter, angleDegrees: Double, shape: BevelShape,
                        within weights: [Float], maxTriangles: UInt64) -> MeshPreflightResult {
        let options = PGBevelOptions(width: 0, segments: segments, profile: shape.profile, corner: shape.corner.pgCorner)
        return Self.convertPreflight(pg_modifier_preflight_bevel_within_options(rawRef, shape.points ? PG_DOMAIN_VERTEX : PG_DOMAIN_EDGE,
            options, filter.pgFilter, angleDegrees * .pi / 180, weights, weights.count, maxTriangles))
    }

    func preflightSolidify(createRim: Bool, within weights: [Float], maxTriangles: UInt64) -> MeshPreflightResult {
        Self.convertPreflight(pg_modifier_preflight_solidify_within(rawRef, createRim, weights, weights.count, maxTriangles))
    }

    /// Request extra storage synchronously only if the candidate needs a second surface to repair folds.
    func applySolidify(thickness: Double, offset: Double, createRim: Bool, within weights: [Float],
                       reserveFoldScratch: (UInt64) -> Bool) -> ReachResult {
        withoutActuallyEscaping(reserveFoldScratch) { reserve in
            var request = reserve
            return withUnsafeMutablePointer(to: &request) { context in
                run("Solidify modifier failed") { output, diagnostics in
                    pg_modifier_solidify_within_reserving(rawRef, thickness, offset, createRim, weights, weights.count, { ptr, bytes in
                        ptr!.assumingMemoryBound(to: ((UInt64) -> Bool).self).pointee(bytes)
                    }, context, output, diagnostics)
                }
            }
        }
    }

    func applyBevel(width: Double, segments: UInt32, filter: BevelFilter, angleDegrees: Double, shape: BevelShape,
                    within weights: [Float]) -> ReachResult {
        let options = PGBevelOptions(width: width, segments: segments, profile: shape.profile, corner: shape.corner.pgCorner)
        return run("Bevel modifier failed") {
            pg_modifier_bevel_within(rawRef, shape.points ? PG_DOMAIN_VERTEX : PG_DOMAIN_EDGE, options,
                                     shape.isMadeAsBefore(segments: Int(segments), filter: filter), filter.pgFilter,
                                     angleDegrees * .pi / 180, weights, weights.count, $0, $1)
        }
    }

    /// Closed round tubes around every edge, joined into one body. Weights scale the radius at each vertex.
    func bodyAroundEdges(radius: Double, detail: UInt32, smoothing: UInt32, weights: [Float]?) -> ReachResult {
        run("Body from Edges failed") { out, list in
            guard let weights else { return pg_mesh_edge_body(rawRef, radius, detail, smoothing, nil, 0, out, list) }
            return pg_mesh_edge_body(rawRef, radius, detail, smoothing, weights, weights.count, out, list)
        }
    }

    func applySolidify(thickness: Double, offset: Double, createRim: Bool, within weights: [Float]) -> ReachResult {
        run("Solidify modifier failed") {
            pg_modifier_solidify_within(rawRef, thickness, offset, createRim, weights, weights.count, $0, $1)
        }
    }

    private func run(_ fallback: String, _ body: (UnsafeMutablePointer<PGMeshRef?>, UnsafeMutablePointer<PGDiagnosticList>) -> PGStatus) -> ReachResult {
        var out: PGMeshRef?
        var list = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&list) }
        let status = body(&out, &list), diagnostics = extractDiagnostics(list)
        guard status == PG_OK, let out else { return .failure(makeGeometryError(status, diagnostics: diagnostics, fallback: fallback)) }
        return .success((MeshHandle(takingOwnership: out), diagnostics))
    }
}

public extension MeshHandle {
    /// The mesh without some faces. Parts that then touch in one point each get a point of their own.
    func removing(faces ids: [UInt64]) throws -> MeshHandle {
        guard !ids.isEmpty else { return self }
        if case .success(let result) = deleteElements(domain: .face, elementIDs: ids) { return result.mesh }
        let gone = Set(ids), values = Dictionary(uniqueKeysWithValues: zip(faces.map(\.id), faceSetValues)), isHiding = hasHiddenFaces
        // Faces that are only out of sight while sculpting stay.
        let whole = isHiding ? try settingFaceSetValues(faceSetValues.map { $0 & Self.faceSetBits }) : self
        let kept = try whole.hidingSculptedFaces(whole.faces.enumerated().filter { gone.contains($1.id) }.map { UInt32($0.offset) })
        return isHiding ? try kept.settingFaceSetValues(kept.faces.map { values[$0.id] ?? 0 }) : kept
    }
}
