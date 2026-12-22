import PolyCore
import simd

public extension SketchOverlayState {
    /// The whole cage and the pending edit, lifted off the surface toward the eye.
    init(_ session: QuadDrawSession, view: QuadDrawView, cageToWorld: simd_double4x4) {
        self.init()
        let cage = session.cage, preview = session.preview
        func world(_ points: [SIMD3<Double>], _ lift: Double = 1) -> [SIMD3<Double>] {
            points.map { cageToWorld.transformPoint(view.lifted($0, by: session.surface.tolerance * lift)) }
        }
        // A long edge sags below a bulge. Lift it by its length to keep it in sight.
        func ribbon(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> [SIMD3<Double>] {
            [a, b].map { cageToWorld.transformPoint(view.lifted($0, by: session.surface.tolerance + 0.25 * simd_distance(a, b))) }
        }
        let line = SIMD4<Float>(0.10, 0.55, 1, 0.95), hot = SIMD4<Float>(1, 0.72, 0.15, 1)
        let bad = SIMD4<Float>(1, 0.25, 0.2, 1), weld = SIMD4<Float>(0.25, 0.95, 0.4, 1)
        lines.append(.init(cage.edges.flatMap { ribbon(cage.points[$0.a]!, cage.points[$0.b]!) }, color: line))
        points.append(.init(world(cage.ids.map { cage.points[$0]! }), color: line, size: 6))
        let accent = preview.deletes ? bad : hot
        if preview.face.count >= 3 {
            let sag = 0.25 * preview.face.map { simd_distance($0, preview.face[0]) }.max()! / session.surface.tolerance
            let ring = world(preview.face, 1.5 + sag)
            triangles.append(.init((1..<ring.count - 1).flatMap { [ring[0], ring[$0], ring[$0 + 1]] },
                                   color: SIMD4(accent.x, accent.y, accent.z, 0.35)))
            lines.append(.init(ring.indices.flatMap { [ring[$0], ring[($0 + 1) % ring.count]] }, color: accent))
        }
        lines.append(.init(stride(from: 0, to: preview.lines.count - 1, by: 2).flatMap {
            ribbon(preview.lines[$0], preview.lines[$0 + 1])
        }, color: accent))
        points.append(.init(world(preview.points, 2), color: accent, size: 9))
        points.append(.init(world(preview.weldTargets, 2.5), color: weld, size: 12))
    }
}
