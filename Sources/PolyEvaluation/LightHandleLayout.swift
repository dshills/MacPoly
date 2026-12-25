import Foundation
import PolyCore
import simd

/// What can be dragged on the selected light, and where it is on screen. All sizes are in points.
public struct LightHandleLayout {
    public enum Part: String, CaseIterable { case size, cone, fade, width, height, reach }
    public static let gap = 26.0, openReach = 150.0, sunScale = 4.0

    public let light: LightData
    let place: SIMD3<Double>, axis: SIMD3<Double>, right: SIMD3<Double>, up: SIMD3<Double>
    let camera: EvaluatedCamera
    let viewport: SIMD2<Double>
    public let center: SIMD2<Double>
    /// Points on screen for each meter at the light.
    let scale: Double
    private let side: SIMD3<Double>

    public init?(light: LightData, world: simd_double4x4, camera: EvaluatedCamera, viewport: SIMD2<Double>) {
        func axis(_ c: SIMD4<Double>) -> SIMD3<Double> { SIMD3(c.x, c.y, c.z).normalized() ?? SIMD3(0, 0, 1) }
        func screen(_ p: SIMD3<Double>) -> SIMD2<Double>? {
            CameraMath.project(worldPoint: p, viewProjection: camera.viewProjMatrix, viewportSize: viewport).map { SIMD2($0.x, $0.y) }
        }
        let place = SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z)
        let m = camera.viewMatrix, across = simd_normalize(SIMD3(m.columns.0.x, m.columns.1.x, m.columns.2.x))
        let step = max(1e-4, simd_distance(place, camera.position) * 0.01)
        guard viewport.min() > 1, let center = screen(place), let beside = screen(place + across * step) else { return nil }
        let scale = simd_distance(center, beside) / step
        guard scale.isFinite, scale > 1e-9 else { return nil }
        self.light = light
        self.place = place
        self.axis = -axis(world.columns.2)
        right = axis(world.columns.0)
        up = axis(world.columns.1)
        self.camera = camera
        self.viewport = viewport
        self.center = center
        self.scale = scale
        side = simd_cross(self.axis, camera.position - place).normalized() ?? axis(world.columns.0)
    }

    private static let down = simd_normalize(SIMD2(-1.0, 1)), out = simd_normalize(SIMD2(1.0, -1))

    func screen(_ p: SIMD3<Double>) -> SIMD2<Double>? {
        CameraMath.project(worldPoint: p, viewProjection: camera.viewProjMatrix, viewportSize: viewport).map { SIMD2($0.x, $0.y) }
    }

    /// How far along its beam the cone of a spot light is drawn.
    var beam: Double { light.range ?? Self.openReach / scale }

    private func edge(_ degrees: Double, _ sign: Double) -> SIMD3<Double> {
        let a = degrees * .pi / 180
        return place + (axis * cos(a) + side * (sin(a) * sign)) * beam
    }

    public func position(_ part: Part) -> SIMD2<Double>? {
        switch (part, light.kind) {
        case (.size, .directional): center + Self.down * (Self.gap + light.shaping.sunAngleDegrees * Self.sunScale)
        case (.size, .point), (.size, .spot): center + Self.down * (Self.gap + light.shaping.sourceRadius * scale)
        case (.cone, .spot(_, let outer)): screen(edge(outer, 1))
        case (.fade, .spot(let inner, _)): screen(edge(inner, -1))
        case (.width, .area(let width, _)): screen(place + right * (width / 2))
        case (.height, .area(_, let height)): screen(place + up * (height / 2))
        case (.reach, .point): center + Self.out * (light.range.map { $0 * scale } ?? Self.openReach)
        case (.reach, .spot), (.reach, .area): screen(place + axis * beam)
        default: nil
        }
    }

    /// The light after `part` was dragged to `point`.
    public func dragging(_ part: Part, to point: SIMD2<Double>) -> LightData? {
        var next = light
        func ray() -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
            CameraMath.screenRay(screenPoint: point, inverseViewProjection: camera.viewProjMatrix.inverse, viewportSize: viewport)
        }
        /// Meters along a line from the light, at the place closest to the pointer.
        func along(_ line: SIMD3<Double>) -> Double? {
            guard let ray = ray() else { return nil }
            let w = place - ray.origin, b = simd_dot(line, ray.direction), d = 1 - b * b
            guard d > 1e-6 else { return nil }
            return (b * simd_dot(ray.direction, w) - simd_dot(line, w)) / d
        }
        func angle(_ sign: Double) -> Double? {
            guard let ray = ray() else { return nil }
            let normal = simd_cross(axis, side), slope = simd_dot(ray.direction, normal)
            guard abs(slope) > 1e-6 else { return nil }
            let rel = ray.origin + ray.direction * (simd_dot(place - ray.origin, normal) / slope) - place
            return atan2(max(0, simd_dot(rel, side) * sign), simd_dot(rel, axis)) * 180 / .pi
        }
        switch (part, light.kind) {
        case (.size, .directional):
            next.shaping.sunAngleDegrees = min(90, Self.tidy(max(0, simd_dot(point - center, Self.down) - Self.gap) / Self.sunScale))
        case (.size, .point), (.size, .spot):
            next.shaping.sourceRadius = min(LightShaping.radiusRange.upperBound, Self.tidy(max(0, simd_dot(point - center, Self.down) - Self.gap) / scale))
        case (.cone, .spot(let inner, let outer)):
            guard let a = angle(1) else { return nil }
            let end = min(89, max(1, Self.tidy(a)))
            next.kind = .spot(innerConeDegrees: outer > 0 ? min(end, inner / outer * end) : 0, outerConeDegrees: end)
        case (.fade, .spot(_, let outer)):
            guard let a = angle(-1) else { return nil }
            next.kind = .spot(innerConeDegrees: min(outer, Self.tidy(a)), outerConeDegrees: outer)
        case (.width, .area(_, let height)):
            guard let a = along(right) else { return nil }
            next.kind = .area(width: max(0.01, Self.tidy(abs(a) * 2)), height: height)
        case (.height, .area(let width, _)):
            guard let a = along(up) else { return nil }
            next.kind = .area(width: width, height: max(0.01, Self.tidy(abs(a) * 2)))
        case (.reach, .point): next.range = max(0.05, Self.tidy(simd_dot(point - center, Self.out) / scale))
        case (.reach, .spot), (.reach, .area):
            guard let a = along(axis) else { return nil }
            next.range = max(0.05, Self.tidy(a))
        default: return nil
        }
        return next
    }

    /// Three digits are enough for something set by hand.
    public static func tidy(_ value: Double) -> Double {
        guard value > 0, value.isFinite else { return 0 }
        let step = pow(10, (log10(value)).rounded(.down) - 2)
        return (value / step).rounded() * step
    }

    /// Outlines in screen points. Dashed ones show how far the light goes.
    public var outlines: [(points: [SIMD2<Double>], dashed: Bool)] {
        func ring(_ radius: Double) -> [SIMD2<Double>] {
            (0...64).map { let a = Double($0) / 32 * .pi; return center + SIMD2(cos(a), sin(a)) * radius }
        }
        func path(_ points: [SIMD3<Double>]) -> [SIMD2<Double>] {
            let shown = points.map(screen)
            return shown.contains { $0 == nil } ? [] : shown.compactMap { $0 }
        }
        switch light.kind {
        case .directional:
            return [(ring(9 + light.shaping.sunAngleDegrees * Self.sunScale), false), (path([place, place + axis * (Self.openReach / scale)]), true)]
        case .point:
            return [(ring(max(3, light.shaping.sourceRadius * scale)), false)] + (light.range.map { [(ring($0 * scale), true)] } ?? [])
        case .spot(let inner, let outer):
            let other = simd_cross(axis, side)
            func rim(_ degrees: Double) -> [SIMD2<Double>] {
                let a = degrees * .pi / 180
                return path((0...64).map { let t = Double($0) / 32 * .pi; return place + (axis * cos(a) + (side * cos(t) + other * sin(t)) * sin(a)) * beam })
            }
            return [(ring(max(3, light.shaping.sourceRadius * scale)), false), (rim(outer), false), (rim(inner), true),
                    (path([edge(outer, 1), place, edge(outer, -1)]), false)]
        case .area(let width, let height):
            let x = right * (width / 2), y = up * (height / 2)
            let frame = light.shaping.outline == .ellipse
                ? (0...64).map { let t = Double($0) / 32 * .pi; return place + x * cos(t) + y * sin(t) }
                : [place + x + y, place - x + y, place - x - y, place + x - y, place + x + y]
            return [(path(frame), false), (path([place, place + axis * beam]), true)]
        }
    }
}
