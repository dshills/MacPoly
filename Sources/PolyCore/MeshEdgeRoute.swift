public enum MeshEdgeRoute: String, CaseIterable, Sendable {
    case rotateClockwise = "model.rotateEdgeClockwise"
    case rotateCounterClockwise = "model.rotateEdgeCounterClockwise"
    case connectPath = "model.connectPath"

    public var domain: ComponentDomain { self == .connectPath ? .vertex : .edge }

    public var title: String {
        switch self {
        case .rotateClockwise: return "Rotate Edge Clockwise"
        case .rotateCounterClockwise: return "Rotate Edge Counterclockwise"
        case .connectPath: return "Connect Vertex Path"
        }
    }

    public var prompt: String {
        self == .connectPath
            ? "Select at least two vertices on each participating edit cage."
            : "Select interior edges that do not share faces."
    }
}
