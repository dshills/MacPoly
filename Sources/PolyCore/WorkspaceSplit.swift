/// Window-local layout. Auxiliary areas never enter a scene package or its undo stack.
public struct WorkspaceSplit: Sendable, Equatable {
    public enum Edge: String, Sendable, CaseIterable { case right = "Right", below = "Below" }
    public enum Content: String, Sendable, CaseIterable {
        case blank = "Empty", scene = "Outliner", properties = "Properties", reports = "Operations"
    }
    public static let grip = 6.0
    public private(set) var edge: Edge?
    public var content: Content = .blank
    public private(set) var width = 336.0
    public private(set) var height = 248.0
    public private(set) var focusRequest: UInt64 = 0
    public init() {}

    public mutating func split(_ newEdge: Edge) { edge = newEdge }

    public mutating func join() {
        guard edge != nil else { return }
        edge = nil
        content = .blank
        focusViewport()
    }

    /// Asks the 3D view to take the keyboard, so that its keys work without another click.
    public mutating func focusViewport() { focusRequest &+= 1 }

    public mutating func resize(_ requested: Double, available: Double) {
        guard requested.isFinite, available.isFinite else { return }
        switch edge {
        case .right: width = max(300, min(requested, available - Self.grip))
        case .below: height = max(200, min(requested, available - Self.grip))
        case nil: break
        }
    }

    /// Reserve the viewport before sizing the auxiliary area. The ordinary
    /// sidebars, timeline and node drawer yield to a deliberately opened split.
    public func reservation(width w: Double, height h: Double, uv: Bool = false,
                            viewportOnly: Bool = false) -> (right: Double, below: Double) {
        guard !viewportOnly, w.isFinite, h.isFinite else { return (0,0) }
        let x = w - (uv ? 741 : 480)
        let y = h - 320
        guard x >= 0, y >= 0 else { return (0,0) }
        switch edge {
        case .right where x >= 300 + Self.grip: return (min(x,width+Self.grip),0)
        case .below where y >= 200 + Self.grip: return (0,min(y,height+Self.grip))
        default: return (0,0)
        }
    }
}
