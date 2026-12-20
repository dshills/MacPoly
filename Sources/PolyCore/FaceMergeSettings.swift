public enum FaceMergeMode: String, CaseIterable, Identifiable, Sendable {
    case dissolveFaces = "model.dissolveFaces"
    case trianglesToQuads = "model.trianglesToQuads"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .dissolveFaces: return "Dissolve Faces"
        case .trianglesToQuads: return "Triangles to Quads"
        }
    }
}

/// Conservative by default. Explicitly disabling a comparison permits removing its boundary.
public struct FaceMergeSettings: Sendable {
    public let mode: FaceMergeMode
    public var faceAngleDegrees = 40.0
    public var shapeAngleDegrees = 40.0
    public var compareUVs = true
    public var compareColors = true
    public var compareSeams = true
    public var compareSharp = true
    public var compareMaterials = true
    public var deselectJoined = false

    public init(_ mode: FaceMergeMode) {
        self.mode = mode
    }
}
