import Foundation
import PolyCore
import simd

/// A flat part of the filmed place, in the space of a solution.
public struct FootagePlane: Sendable, Equatable {
    public let point: SIMD3<Double>
    /// Towards the camera.
    public let normal: SIMD3<Double>
    /// How many points lie on it.
    public let support: Int

    public func hit(from eye: SIMD3<Double>, along way: SIMD3<Double>) -> SIMD3<Double>? {
        let slope = simd_dot(way, normal)
        guard slope < -1e-6 else { return nil }
        return eye + way * (simd_dot(point - eye, normal) / slope)
    }
}

public extension FootageSolution {
    /// People hold a phone about this high, in meters. It gives a size until somebody measures one.
    static let usualHeight = 1.5

    /// From the camera through a place in the picture.
    func ray(_ pixel: SIMD2<Double>, frame: Int) throws -> (eye: SIMD3<Double>, way: SIMD3<Double>) {
        guard let pose = pose(at: frame) else { throw TrackingError("Choose a picture inside the clip.") }
        let q = try camera.normalized(pixel)
        return (pose.translation, simd_normalize(pose.rotation.rotate([q.x, -q.y, -1])))
    }

    /// The ground: the flat part below the camera that holds most points. Nil when there is none.
    func ground() -> FootagePlane? {
        let up = poses.reduce(SIMD3<Double>.zero) { $0 + $1.rotation.rotate([0, 1, 0]) }.normalized() ?? [0, 1, 0]
        // A phone may look up or down a lot, but is seldom held sideways.
        return plane(among: points.sorted { $0.key < $1.key }.map(\.value)) { simd_dot($0, up) > 0.5 }
    }

    /// The ground around a place that somebody clicked. It may slope.
    func plane(at pixel: SIMD2<Double>, frame: Int) throws -> FootagePlane {
        guard let pose = pose(at: frame) else { throw TrackingError("Choose a picture inside the clip.") }
        let near = points.sorted { $0.key < $1.key }.compactMap { _, p in (try? camera.project(p, pose: pose)).map { (point: p, far: simd_distance(SIMD2($0.x, $0.y), pixel)) } }.sorted { $0.far < $1.far }
        let some = near.prefix(while: { $0.far < Double(camera.width) * 0.25 }).prefix(40).map(\.point)
        // The part of the ground that was clicked may hold only a few points of a large floor.
        guard some.count >= 5, let found = plane(among: some, all: near.map(\.point), where: { _ in true }) else {
            throw TrackingError("There are too few points around this place. Click where the ground shows more detail.")
        }
        guard simd_dot(found.normal, pose.rotation.rotate([0, 1, 0])) > 0.35 else { throw TrackingError("That place looks like a wall. Click on the ground.") }
        return found
    }

    /// The same solution with this plane as the floor at height zero, and this place in its middle.
    /// - Parameter scale: Meters for each unit of the solution.
    func standing(on plane: FootagePlane, middle: SIMD3<Double>, scale: Double) throws -> FootageSolution {
        guard scale.isFinite, scale > 0, let first = poses.first else { throw TrackingError("Give a size above zero.") }
        let up = plane.normal
        // The first picture looks along −Z, so that front and side in the scene feel natural.
        let look = first.rotation.rotate([0, 0, -1]), flat = (look - up * simd_dot(look, up)).normalized() ?? simd_normalize(simd_cross(up, abs(up.x) < 0.9 ? [1, 0, 0] : [0, 0, 1]))
        let back = -flat, right = simd_normalize(simd_cross(up, back)), turn = simd_double3x3(right, up, back).transpose
        let q = FootageSolver.quaternion(turn)
        func moved(_ p: SIMD3<Double>) -> SIMD3<Double> { turn * (p - middle) * scale }
        var result = self
        result.poses = poses.map { Transform(translation: moved($0.translation), rotation: (q * $0.rotation).normalized() ?? $0.rotation) }
        result.points = points.mapValues(moved)
        return result
    }

    /// Stands on the ground that was found, or on the plane that was clicked.
    /// - Parameter scale: Meters for each unit of this solution, when it was measured before. Otherwise a usual size.
    func standing(at click: (pixel: SIMD2<Double>, frame: Int)? = nil, scale: Double? = nil) throws -> FootageSolution {
        if let click {
            let plane = try plane(at: click.pixel, frame: click.frame), sight = try ray(click.pixel, frame: click.frame)
            guard let middle = plane.hit(from: sight.eye, along: sight.way) else { throw TrackingError("Click on the ground in front of the camera.") }
            return try standing(on: plane, middle: middle, scale: scale ?? size(above: plane))
        }
        guard let plane = ground() else { throw TrackingError("No flat ground was found. Click on the ground in the picture.") }
        // Where the camera looks on the way, or else below what was seen.
        let sight = try ray(camera.center + [0, Double(camera.height) * 0.2], frame: firstFrame + poses.count / 2)
        let foot = points.values.reduce(SIMD3<Double>.zero, +) / Double(max(1, points.count)), below = foot - plane.normal * simd_dot(foot - plane.point, plane.normal)
        var middle = plane.hit(from: sight.eye, along: sight.way) ?? below
        if simd_distance(middle, below) > 4 * height(above: plane) { middle = below }
        return try standing(on: plane, middle: middle, scale: scale ?? size(above: plane))
    }

    /// How high the camera is over a plane, in the middle of all pictures.
    private func height(above plane: FootagePlane) -> Double {
        let all = poses.map { simd_dot($0.translation - plane.point, plane.normal) }.sorted()
        return max(1e-9, all[all.count / 2])
    }

    private func size(above plane: FootagePlane) -> Double { Self.usualHeight / height(above: plane) }

    /// Gives the scene its true size: two places on the floor that are this many meters apart. The middle stays.
    func sized(from a: SIMD2<Double>, to b: SIMD2<Double>, frame: Int, meters: Double) throws -> FootageSolution {
        let now = simd_distance(try floor(at: a, frame: frame), try floor(at: b, frame: frame))
        guard meters.isFinite, meters > 0, now > 1e-9 else { throw TrackingError("Choose two different places and a length above zero.") }
        return scaled(by: meters / now)
    }

    /// How much larger this solution is than another one of the same clip.
    func scale(over other: FootageSolution) -> Double {
        func spread(_ s: FootageSolution) -> Double {
            let all = s.points.sorted { $0.key < $1.key }.map(\.value), middle = all.reduce(SIMD3<Double>.zero, +) / Double(max(1, all.count))
            return all.reduce(0) { $0 + simd_distance($1, middle) }
        }
        return spread(self) / max(1e-12, spread(other))
    }

    /// How far the bend of the lens moves things at the corners, in pixels. The scene is drawn without it.
    var cornerSlip: Double {
        let r = simd_length(camera.center) / camera.focal
        return abs(camera.radial.x) * r * r * r * camera.focal
    }

    func scaled(by scale: Double) -> FootageSolution {
        var result = self
        result.poses = poses.map { Transform(translation: $0.translation * scale, rotation: $0.rotation) }
        result.points = points.mapValues { $0 * scale }
        return result
    }

    /// Where a place in the picture is on the floor of a solution that stands.
    func floor(at pixel: SIMD2<Double>, frame: Int) throws -> SIMD3<Double> {
        let sight = try ray(pixel, frame: frame)
        guard let place = FootagePlane(point: .zero, normal: [0, 1, 0], support: 0).hit(from: sight.eye, along: sight.way) else {
            throw TrackingError("That place is not on the floor. Click lower in the picture.")
        }
        return place
    }

    // MARK: - Planes

    /// - Parameter all: Points that make the plane more exact when they lie on it as well.
    private func plane(among some: [SIMD3<Double>], all: [SIMD3<Double>]? = nil, where fits: (SIMD3<Double>) -> Bool) -> FootagePlane? {
        guard some.count >= 5 else { return nil }
        let eye = poses.reduce(SIMD3<Double>.zero) { $0 + $1.translation } / Double(poses.count)
        let ways = some.map { simd_distance($0, eye) }.sorted(), limit = ways[ways.count / 2] * 0.012
        var best = (count: 0, point: SIMD3<Double>.zero, normal: SIMD3<Double>.zero), seed: UInt64 = 1
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        func facing(_ n: SIMD3<Double>, _ p: SIMD3<Double>) -> SIMD3<Double> { simd_dot(eye - p, n) < 0 ? -n : n }
        for _ in 0..<600 {
            let a = some[next(some.count)], b = some[next(some.count)], c = some[next(some.count)]
            guard let raw = simd_cross(b - a, c - a).normalized() else { continue }
            let n = facing(raw, a)
            guard fits(n) else { continue }
            let count = some.count { abs(simd_dot($0 - a, n)) < limit }
            if count > best.count { best = (count, a, n) }
        }
        guard best.count >= max(5, some.count / 12) else { return nil }
        // The best plane through all points on it, a few times over.
        var point = best.point, normal = best.normal, support = best.count
        for round in 0..<8 {
            // Things that stand on the ground start close to it. Only what is truly flat counts in the end.
            let offs = (all ?? some).map { abs(simd_dot($0 - point, normal)) }, close = offs.filter { $0 < limit }.sorted()
            let near = round < 2 || close.isEmpty ? limit : min(limit, max(limit * 0.1, close[close.count / 2] * 3))
            let on = zip(all ?? some, offs).filter { $0.1 < near }.map(\.0)
            guard on.count >= 5 else { break }
            let middle = on.reduce(SIMD3<Double>.zero, +) / Double(on.count)
            var spread = simd_double3x3()
            for p in on { let d = p - middle; spread += simd_double3x3(d * d.x, d * d.y, d * d.z) }
            // The direction in which the points spread least.
            let trace = spread[0][0] + spread[1][1] + spread[2][2]
            let turned = (spread + simd_double3x3(diagonal: SIMD3(repeating: trace * 1e-9 + 1e-300))).inverse
            var n = normal
            for _ in 0..<40 { n = (turned * n).normalized() ?? n }
            (point, normal, support) = (middle, facing(n, middle), on.count)
        }
        return fits(normal) ? FootagePlane(point: point, normal: normal, support: support) : nil
    }
}
