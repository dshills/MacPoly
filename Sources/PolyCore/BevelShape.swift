import PolyGeometry

/// What the Bevel modifier rounds and how. The plain shape is a rounded edge, as in
/// projects from before these choices, and those keep their exact result.
public struct BevelShape: Sendable, Hashable, Codable {
    public static let segmentRange = 1...32
    static let plainSegments = 1...8

    /// Cuts the corners where the chosen edges meet, instead of the edges.
    public var points: Bool
    /// 0 is hollow, 0.25 straight, 0.5 round and 1 square.
    public var profile: Double
    public var corner: MeshBevelCorner

    public init(points: Bool = false, profile: Double = 0.5, corner: MeshBevelCorner = .smooth) {
        self.points = points
        self.profile = profile
        self.corner = corner
    }

    public var isValid: Bool { (0...1).contains(profile) }
}

extension ModifierKind {
    /// A bevel that earlier versions of MacPoly cannot make.
    public var isShapedBevel: Bool {
        guard case .bevel(_, let segments, let filter, _, let shape) = self else { return false }
        return shape != BevelShape() || filter == .weight || !BevelShape.plainSegments.contains(segments)
    }
}

extension MeshHandle {
    public func preflightBevel(segments: UInt32, filter: BevelFilter, angleDegrees: Double, shape: BevelShape,
                               maxTriangles: UInt64 = UInt64(MeshBudget.triangles)) -> MeshPreflightResult {
        guard shape != BevelShape() || filter == .weight || segments > UInt32(BevelShape.plainSegments.upperBound) else {
            return preflightBevel(segments: segments, filter: filter, angleDegrees: angleDegrees, maxTriangles: maxTriangles)
        }
        return Self.convertPreflight(pg_modifier_preflight_bevel_shaped(rawRef, shape.points ? PG_DOMAIN_VERTEX : PG_DOMAIN_EDGE, segments,
                                                                        filter.pgFilter, angleDegrees * .pi / 180, maxTriangles))
    }

    public func applyBevel(width: Double, segments: UInt32, filter: BevelFilter, angleDegrees: Double, shape: BevelShape,
                           maxTriangles: UInt64 = UInt64(MeshBudget.triangles)) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        guard shape != BevelShape() || filter == .weight || segments > UInt32(BevelShape.plainSegments.upperBound) else {
            return applyBevel(width: width, segments: segments, filter: filter, angleDegrees: angleDegrees, maxTriangles: maxTriangles)
        }
        var made: PGMeshRef?
        var list = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&list) }
        let options = PGBevelOptions(width: width, segments: segments, profile: shape.profile, corner: shape.corner.pgCorner)
        let status = pg_modifier_bevel_shaped(rawRef, shape.points ? PG_DOMAIN_VERTEX : PG_DOMAIN_EDGE, options, filter.pgFilter,
                                              angleDegrees * .pi / 180, maxTriangles, &made, &list)
        let diagnostics = extractDiagnostics(list)
        guard status == PG_OK, let made else {
            return .failure(makeGeometryError(status, diagnostics: diagnostics, fallback: "Bevel modifier failed"))
        }
        return .success((MeshHandle(takingOwnership: made), diagnostics))
    }
}
