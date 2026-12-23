import PolyCore
import PolyEvaluation
import simd

/// Collision shapes, joints and pins as the interactive viewport shows them. No render, export or thumbnail reads this.
public struct PhysicsOverlayState: Sendable {
    /// The lines of one collision shape. They stay on the graphics processor while the object moves.
    public final class Lines: Sendable {
        let points: [SIMD3<Float>]
        public init(_ segments: [SIMD3<Double>]) { points = segments.map { SIMD3<Float>($0) } }
        public var isEmpty: Bool { points.isEmpty }
    }

    public struct Shape: Sendable {
        public var lines: Lines
        public var place: simd_double4x4
        public var color: SIMD4<Float>
        public var width: Float

        public init(lines: Lines, place: simd_double4x4, color: SIMD4<Float>, width: Float = 1.6) {
            self.lines = lines
            self.place = place
            self.color = color
            self.width = width
        }
    }

    /// A line in the world with a width in screen points. Two equal ends and a round cap make a dot.
    public struct Stroke: Sendable, Equatable {
        public var a: SIMD3<Double>
        public var b: SIMD3<Double>
        public var color: SIMD4<Float>
        public var width: Float
        public var isRound: Bool
    }

    public struct Fill: Sendable, Equatable {
        /// Triples.
        public var triangles: [SIMD3<Double>]
        public var color: SIMD4<Float>
    }

    /// Hidden parts of these show faintly.
    public var shapes: [Shape] = []
    public var pins: [Stroke] = []
    /// Drawn over the model, because most joints sit inside one.
    public var fills: [Fill] = []
    public var symbols: [Stroke] = []

    public init() {}

    public var isEmpty: Bool { shapes.isEmpty && pins.isEmpty && fills.isEmpty && symbols.isEmpty }

    /// Pins of cloth: a round head on a short stem that stands on the point.
    public mutating func addPins(_ points: [SIMD3<Double>], view: PhysicsView, style: PhysicsOverlayStyle) {
        // More would cover the cloth instead of explaining it.
        let step = max(1, (points.count + Self.pinLimit - 1) / Self.pinLimit)
        let shown = stride(from: 0, to: points.count, by: step).map { points[$0] }
        for (color, extra) in [(style.halo, Float(2.5)), (style.pin, 0)] {
            for point in shown {
                let up = (view.up * 0.92 + view.right * 0.38) * view.scale(at: point)
                pins.append(.init(a: point, b: point + up * 8, color: color, width: 1.6 + extra, isRound: false))
                pins.append(.init(a: point + up * 10, b: point + up * 10, color: color, width: 7 + extra, isRound: true))
            }
        }
    }

    public static let pinLimit = 2_000
}

/// What a symbol of constant screen size needs to know about the view.
public struct PhysicsView: Sendable {
    public let camera: EvaluatedCamera
    /// In points.
    public let size: SIMD2<Double>
    let right: SIMD3<Double>
    let up: SIMD3<Double>

    public init(camera: EvaluatedCamera, size: SIMD2<Double>) {
        self.camera = camera
        self.size = simd_max(size, .one)
        let m = camera.viewMatrix
        right = simd_normalize(SIMD3(m.columns.0.x, m.columns.1.x, m.columns.2.x))
        up = simd_normalize(SIMD3(m.columns.0.y, m.columns.1.y, m.columns.2.y))
    }

    /// Metres that cover one point on screen at a place in the world.
    func scale(at point: SIMD3<Double>) -> Double {
        GizmoController.gizmoWorldScale(pivotWorld: point, camera: camera, viewportSizePoints: size) / GizmoController.targetScreenSizePoints
    }

    /// Nil behind the camera.
    func screen(_ point: SIMD3<Double>) -> SIMD2<Double>? {
        CameraMath.project(worldPoint: point, viewProjection: camera.viewProjMatrix, viewportSize: size).map { SIMD2($0.x, $0.y) }
    }
}

public struct PhysicsOverlayStyle: Sendable, Equatable {
    public var body: SIMD4<Float>
    public var obstacle: SIMD4<Float>
    public var joint: SIMD4<Float>
    public var selected: SIMD4<Float>
    public var pin: SIMD4<Float>
    /// Runs along both sides of every symbol, so that it stands out from whatever is behind it.
    public var halo: SIMD4<Float>

    public init(backdrop: ViewportBackdrop? = nil) {
        if backdrop?.isLight == true {
            body = [0, 0.5, 0.36, 1]
            obstacle = [0.55, 0.16, 0.75, 1]
            joint = [0, 0.36, 0.85, 1]
            selected = [0.88, 0.36, 0, 1]
            pin = [0.85, 0.08, 0.3, 1]
            halo = [1, 1, 1, 0.8]
        } else {
            body = [0.3, 0.95, 0.7, 1]
            obstacle = [0.83, 0.55, 1, 1]
            joint = [0.4, 0.78, 1, 1]
            selected = [1, 0.62, 0.1, 1]
            pin = [1, 0.35, 0.5, 1]
            halo = [0.02, 0.03, 0.05, 0.7]
        }
    }
}
