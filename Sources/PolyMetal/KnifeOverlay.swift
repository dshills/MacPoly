import PolyCore
import simd

public extension SketchOverlayState {
    /// The cut so far, the segments under the pointer and the clicked points,
    /// lifted off the surface toward the eye.
    init(_ session: KnifeSession, view: QuadDrawView, meshToWorld: simd_double4x4) {
        self.init()
        func world(_ point: SIMD3<Double>, _ lift: Double = 1) -> SIMD3<Double> {
            meshToWorld.transformPoint(view.lifted(point, by: session.lift * lift))
        }
        let cut = SIMD4<Float>(1, 0.72, 0.15, 1), live = SIMD4<Float>(0.35, 0.85, 1, 1)
        let snapped = SIMD4<Float>(0.25, 0.95, 0.4, 1), bad = SIMD4<Float>(1, 0.25, 0.2, 1)
        lines.append(.init(session.segments.flatMap { [world($0.start), world($0.end)] }, color: cut))
        lines.append(.init(session.live.flatMap { [world($0.start), world($0.end)] }, color: live))
        // Where the cut crosses each edge.
        points.append(.init(session.segments.map { world($0.end, 4) }, color: cut, size: 5))
        points.append(.init(session.live.map { world($0.end, 4) }, color: live, size: 5))
        points.append(.init(session.points.map { world($0.position, 6) }, color: cut, size: 9))
        if let target = session.hovered {
            let color = session.problem != nil ? bad : [.face, .edge].contains(target.snap) ? live : snapped
            points.append(.init([world(target.position, 7)], color: color, size: 11))
        }
    }
}
