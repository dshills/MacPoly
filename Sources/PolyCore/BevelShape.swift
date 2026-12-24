import PolyGeometry

/// What the Bevel modifier rounds and how.
public struct BevelShape: Sendable, Hashable, Codable {
    public static let segmentRange = 1...32
    static let plainSegments = 1...8

    /// Cuts the corners where the chosen edges meet, instead of the edges.
    public var points: Bool { didSet { settle() } }
    /// 0 is hollow, 0.25 straight, 0.5 round and 1 square.
    public var profile: Double { didSet { settle() } }
    public var corner: MeshBevelCorner { didSet { settle() } }
    /// Projects from before these choices keep their exact corners, which are slightly
    /// dented. Any other choice here moves the bevel on to the round ones.
    public private(set) var earlierCorners: Bool

    public static let earlier = BevelShape(earlierCorners: true)

    public init(points: Bool = false, profile: Double = 0.5, corner: MeshBevelCorner = .smooth, earlierCorners: Bool = false) {
        self.points = points
        self.profile = profile
        self.corner = corner
        self.earlierCorners = earlierCorners
        settle()
    }

    private mutating func settle() {
        if points || profile != 0.5 || corner != .smooth { earlierCorners = false }
    }

    private enum CodingKeys: String, CodingKey { case points, profile, corner, earlierCorners }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(points: try values.decode(Bool.self, forKey: .points), profile: try values.decode(Double.self, forKey: .profile),
                  corner: try values.decode(MeshBevelCorner.self, forKey: .corner),
                  earlierCorners: try values.decodeIfPresent(Bool.self, forKey: .earlierCorners) ?? false)
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(points, forKey: .points)
        try values.encode(profile, forKey: .profile)
        try values.encode(corner, forKey: .corner)
        if earlierCorners { try values.encode(true, forKey: .earlierCorners) }
    }

    /// Whether the bevel is made just as versions before these choices made it.
    func isMadeAsBefore(segments: Int, filter: BevelFilter) -> Bool {
        earlierCorners && filter != .weight && Self.plainSegments.contains(segments)
    }

    public var isValid: Bool { (0...1).contains(profile) }
}

extension ModifierKind {
    /// A bevel that earlier versions of MacPoly cannot make.
    public var isShapedBevel: Bool {
        guard case .bevel(_, let segments, let filter, _, let shape) = self else { return false }
        return !shape.isMadeAsBefore(segments: segments, filter: filter)
    }
}

extension MeshHandle {
    public func preflightBevel(segments: UInt32, filter: BevelFilter, angleDegrees: Double, shape: BevelShape,
                               maxTriangles: UInt64 = UInt64(MeshBudget.triangles)) -> MeshPreflightResult {
        guard !shape.isMadeAsBefore(segments: Int(segments), filter: filter) else {
            return preflightBevel(segments: segments, filter: filter, angleDegrees: angleDegrees, maxTriangles: maxTriangles)
        }
        return Self.convertPreflight(pg_modifier_preflight_bevel_shaped(rawRef, shape.points ? PG_DOMAIN_VERTEX : PG_DOMAIN_EDGE, segments,
                                                                        filter.pgFilter, angleDegrees * .pi / 180, maxTriangles))
    }

    public func applyBevel(width: Double, segments: UInt32, filter: BevelFilter, angleDegrees: Double, shape: BevelShape,
                           maxTriangles: UInt64 = UInt64(MeshBudget.triangles)) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError> {
        guard !shape.isMadeAsBefore(segments: Int(segments), filter: filter) else {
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
