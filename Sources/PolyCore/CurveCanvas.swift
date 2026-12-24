import Foundation
import simd

/// The view through which a canvas tool sees the scene. Places are view points from the top left.
public struct CanvasLens: Sendable {
    public let viewProjection: simd_double4x4
    public let size: SIMD2<Double>
    private let inverse: simd_double4x4

    public init(viewProjection: simd_double4x4, size: SIMD2<Double>) {
        self.viewProjection = viewProjection
        self.size = size
        inverse = viewProjection.inverse
    }

    /// Place and depth of a world point. Nil behind the eye.
    public func seen(_ p: SIMD3<Double>) -> SIMD3<Double>? {
        CameraMath.project(worldPoint: p, viewProjection: viewProjection, viewportSize: size)
    }

    public func screen(_ p: SIMD3<Double>) -> SIMD2<Double>? { seen(p).map { SIMD2($0.x, $0.y) } }

    public func world(_ place: SIMD2<Double>, depth: Double) -> SIMD3<Double>? {
        CameraMath.unproject(screenPoint: place, ndcDepth: depth, inverseViewProjection: inverse, viewportSize: size)
    }

    public func ray(at place: SIMD2<Double>) -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
        CameraMath.screenRay(screenPoint: place, inverseViewProjection: inverse, viewportSize: size)
    }

    /// World length of one view point at the depth of `p`.
    public func pointLength(at p: SIMD3<Double>) -> Double? {
        guard let here = seen(p), let a = world(SIMD2(here.x, here.y), depth: here.z), let b = world(SIMD2(here.x + 1, here.y), depth: here.z) else { return nil }
        let length = simd_distance(a, b)
        return length.isFinite && length > 1e-12 ? length : nil
    }

    /// Where the line of sight meets a plane in front of the eye. Nil when the plane is seen edge on.
    public func hit(at place: SIMD2<Double>, plane point: SIMD3<Double>, normal: SIMD3<Double>) -> SIMD3<Double>? {
        guard let ray = ray(at: place) else { return nil }
        let across = simd_dot(ray.direction, normal)
        guard abs(across) > 1e-3 else { return nil }
        let t = simd_dot(point - ray.origin, normal) / across
        return t > 0 && t < 1e5 ? ray.origin + ray.direction * t : nil
    }

    /// Points from the scene to the eye at the middle of the view.
    public var towardEye: SIMD3<Double> { ray(at: size / 2).map { -$0.direction } ?? [0, 0, 1] }
}

public extension CurveSource {
    /// The whole path without trim, for drawing it. Closed curves end where they begin.
    func path(maxSamples: Int = 8192) -> [SIMD3<Double>] {
        guard points.count > 1, segmentCount > 0 else { return points.map(\.position) }
        let steps = basis == .poly ? 1 : max(1, min(max(resolution, 8), maxSamples / segmentCount)), count = segmentCount * steps
        return (0...count).map { location(at: Double($0) / Double(count)) }
    }

    /// Continues the chosen ends by the motion of a move. Nil while it has not moved.
    func extruded(by request: MeshEditTransform, world: simd_double4x4, _ selection: CurveSelection) throws -> (CurveSource, CurveSelection)? {
        let inverse = world.inverse
        guard world.isFinite, inverse.isFinite else {
            throw PolyCoreError.invalidOperation("This object has a zero or invalid scale. Fix its scale first.")
        }
        let motion = try request.matrix().columns.3
        let offset = inverse.transformDirection(SIMD3(motion.x, motion.y, motion.z))
        return simd_length(offset) > 1e-9 ? try applying(.extrude(offset), to: selection) : nil
    }

    /// The end that is chosen alone, true for the last point. Nil for anything else.
    func chosenEnd(_ selection: CurveSelection) -> Bool? {
        guard !cyclic, selection.touched.count == 1, let i = selection.touched.first, points.indices.contains(i), i == 0 || i == points.count - 1 else { return nil }
        return i > 0
    }

    /// The segment to add a point to: between two chosen neighbours, or next to the active point.
    func segment(for selection: CurveSelection) -> Int? {
        let chosen = Set(selection.touched), n = points.count, segments = cyclic ? n : n - 1
        guard segments > 0 else { return nil }
        if let pair = (0..<segments).first(where: { chosen.contains($0) && chosen.contains(($0 + 1) % n) }) { return pair }
        guard let i = selection.active ?? chosen.min(), points.indices.contains(i) else { return nil }
        return min(i, segments - 1)
    }

    /// World direction of the path at a point.
    internal func direction(at i: Int, world: simd_double4x4) -> SIMD3<Double>? {
        guard points.indices.contains(i) else { return nil }
        let n = points.count
        func beside(_ part: CurveSelection.Part, _ j: Int) -> SIMD3<Double>? {
            if let handle = position(of: .init(i, part)), simd_distance(handle, points[i].position) > 1e-9 { return handle }
            if points.indices.contains(j) { return points[j].position }
            return cyclic ? points[(j + n) % n].position : nil
        }
        let here = points[i].position
        return world.transformDirection((beside(.outgoing, i + 1) ?? here) - (beside(.incoming, i - 1) ?? here)).normalized()
    }

    /// Radius of the tube at a point, in view points.
    fileprivate func seenRadius(at i: Int, world: simd_double4x4, lens: CanvasLens) -> Double? {
        guard let length = lens.pointLength(at: world.transformPoint(points[i].position)) else { return nil }
        let t = Double(i) / Double(max(1, cyclic ? points.count : points.count - 1))
        return bevelRadius * points[i].radius * taper(at: t) * cbrt(abs(simd_determinant(world.upperLeft3x3))) / length
    }
}

/// How far a drag scales a size. A small ring would otherwise jump at the slightest move.
public enum CurveGrip {
    public static func factor(from start: Double, to now: Double) -> Double { max(0.01, 1 + (now - start) / max(start, 40)) }
}

/// The ring on the active point. Its edge changes the radius, its knob the tilt.
public struct CurveRing: Sendable {
    public enum Part: Sendable { case radius, tilt }
    public let index: Int
    public let center: SIMD2<Double>
    public let depth: Double
    public let size: Double
    public let knob: SIMD2<Double>
    /// Turns an angle on screen, where y points down, into tilt.
    public let sense: Double

    public init?(_ curve: CurveSource, at index: Int, world: simd_double4x4, lens: CanvasLens) {
        guard curve.points.indices.contains(index), !curve.fill else { return nil }
        let place = world.transformPoint(curve.points[index].position)
        guard let seen = lens.seen(place), let radius = curve.seenRadius(at: index, world: world, lens: lens), radius.isFinite else { return nil }
        self.index = index
        center = SIMD2(seen.x, seen.y)
        depth = seen.z
        size = max(30, radius)
        // Seen against the path, a positive tilt turns anticlockwise. A mirrored object turns the other way.
        let away = curve.direction(at: index, world: world).map { simd_dot($0, lens.towardEye) < 0 } ?? true
        sense = (away ? 1 : -1) * (simd_determinant(world.upperLeft3x3) < 0 ? -1 : 1)
        let angle = -Double.pi / 2 + sense * curve.points[index].tilt
        knob = center + SIMD2(cos(angle), sin(angle)) * (size + 16)
    }

    public func part(at place: SIMD2<Double>) -> Part? {
        if simd_distance(place, knob) <= 9 { return .tilt }
        return abs(simd_distance(place, center) - size) <= 5 ? .radius : nil
    }

    /// The tilt added by moving the pointer, for less than half a turn.
    public func turn(from a: SIMD2<Double>, to b: SIMD2<Double>) -> Double {
        let u = a - center, v = b - center
        guard simd_length(u) > 1e-6, simd_length(v) > 1e-6 else { return 0 }
        return sense * atan2(u.x * v.y - u.y * v.x, simd_dot(u, v))
    }
}

/// A grip beside an open end that changes the taper there.
public struct CurveTaperGrip: Sendable {
    public let isEnd: Bool
    public let center: SIMD2<Double>
    public let depth: Double
    public let place: SIMD2<Double>
    private let side: SIMD2<Double>

    public static func all(_ curve: CurveSource, world: simd_double4x4, lens: CanvasLens) -> [CurveTaperGrip] {
        guard !curve.points.isEmpty, !curve.closed, !curve.cyclic, !curve.fill else { return [] }
        return [false, true].compactMap { CurveTaperGrip(curve, isEnd: $0, world: world, lens: lens) }
    }

    private init?(_ curve: CurveSource, isEnd: Bool, world: simd_double4x4, lens: CanvasLens) {
        let i = isEnd ? curve.points.count - 1 : 0, p = world.transformPoint(curve.points[i].position)
        guard let seen = lens.seen(p), let radius = curve.seenRadius(at: i, world: world, lens: lens), radius.isFinite,
              let length = lens.pointLength(at: p), let way = curve.direction(at: i, world: world) else { return nil }
        self.isEnd = isEnd
        center = SIMD2(seen.x, seen.y)
        depth = seen.z
        let along = lens.screen(p + way * length * 10).map { $0 - SIMD2(seen.x, seen.y) } ?? .zero
        side = simd_length(along) > 0.5 ? simd_normalize(SIMD2(along.y, -along.x)) : SIMD2(1, 0)
        place = center + side * (max(6, radius) + 26)
    }

    public func contains(_ p: SIMD2<Double>) -> Bool { simd_distance(p, place) <= 8 }
    public func reach(_ p: SIMD2<Double>) -> Double { simd_dot(p - center, side) }
}

public extension DocumentSnapshot {
    /// The two ends of two curve objects that are closest in the scene. True is the last point.
    func nearestCurveEnds(_ a: ObjectID, _ b: ObjectID) -> (end: Bool, otherEnd: Bool)? {
        guard let first = curveSource(for: a), let second = curveSource(for: b), let p = first.points.first, let q = first.points.last,
              let r = second.points.first, let s = second.points.last else { return nil }
        let m = worldMatrix(objectID: a), n = worldMatrix(objectID: b)
        let pairs = [(true, false, q, r), (false, false, p, r), (true, true, q, s), (false, true, p, s)].map { end, other, x, y in
            (end, other, simd_distance(m.transformPoint(x.position), n.transformPoint(y.position)))
        }
        return pairs.min { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }
}
