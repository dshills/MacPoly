import PolyCore

/// One step between the beautiful view and the plain one for working. Each side comes back as it was left.
public struct ViewSwitch: Sendable, Equatable {
    public struct View: Sendable, Equatable {
        public var shading: ShadingMode
        public var xRay: Bool

        public init(shading: ShadingMode, xRay: Bool = false) {
            self.shading = shading
            self.xRay = xRay
        }

        /// Lines, plain surfaces and X-ray are for working. Everything else shows materials.
        public var isWorking: Bool { xRay || shading == .solid || shading == .wireframe }
        /// Materials without the stage and without the scene's own light, which is neither one view nor the other.
        public func missesItsLight(staged: Bool) -> Bool { !staged && shading == .materialPreview }
    }

    private var working = View(shading: .solid)
    /// Nil until the artist has left a beautiful view, so that the scene decides which one comes first.
    private var beautiful: View?

    public init() {}

    /// - Parameter staged: Whether the scene stands on the stage. One with its own light is shown in that light.
    public mutating func turn(_ current: View, staged: Bool) -> View {
        if current.isWorking || current.missesItsLight(staged: staged) {
            working = current
            let next = beautiful ?? Self.first(staged: staged)
            return next.missesItsLight(staged: staged) ? Self.first(staged: staged) : next
        }
        beautiful = current
        return working
    }

    public static func first(staged: Bool) -> View { View(shading: staged ? .materialPreview : .sceneLit) }
}
