import Foundation
import PolyCore
import simd

/// Flat storage of a convex polyhedron, laid out for the inner loops of the collision tests.
final class PhysicsHullData: @unchecked Sendable {
    let vertexCount: Int
    let faceCount: Int
    let largestFace: Int
    let radius: Double
    let vertices: UnsafeMutablePointer<SIMD3<Double>>
    /// Outward unit normal and the distance of the plane from the origin.
    let planes: UnsafeMutablePointer<SIMD4<Double>>
    /// `loops[starts[f]..<starts[f + 1]]` runs counterclockwise seen from outside.
    let starts: UnsafeMutablePointer<Int32>
    let loops: UnsafeMutablePointer<Int32>
    private let vertexBlocks: UnsafeMutablePointer<Block>
    private let planeBlocks: UnsafeMutablePointer<Block>
    private let vertexBlockCount: Int
    private let planeBlockCount: Int

    private struct Block { var x: SIMD4<Double>, y: SIMD4<Double>, z: SIMD4<Double>, w: SIMD4<Double> }

    init(points: [SIMD3<Double>], faces: [[Int]]) {
        vertexCount = points.count
        faceCount = faces.count
        largestFace = faces.map(\.count).max() ?? 0
        radius = points.map(simd_length).max() ?? 0
        vertices = .allocate(capacity: points.count)
        vertices.initialize(from: points, count: points.count)
        planes = .allocate(capacity: faces.count)
        starts = .allocate(capacity: faces.count + 1)
        loops = .allocate(capacity: faces.reduce(0) { $0 + $1.count })
        var cursor = 0
        var normals = [SIMD4<Double>]()
        for (f, face) in faces.enumerated() {
            starts[f] = Int32(cursor)
            let origin = points[face[0]]
            var sum = SIMD3<Double>.zero
            for k in 1..<(face.count - 1) { sum += simd_cross(points[face[k]] - origin, points[face[k + 1]] - origin) }
            let n = simd_length(sum) > 0 ? simd_normalize(sum) : SIMD3(0, 1, 0)
            // The plane touches the outermost corner, so the hull never sticks out of it.
            normals.append(SIMD4(n, face.map { simd_dot(n, points[$0]) }.max() ?? 0))
            for v in face { (loops + cursor).initialize(to: Int32(v)); cursor += 1 }
        }
        starts[faces.count] = Int32(cursor)
        planes.initialize(from: normals, count: normals.count)
        func blocks(_ source: [SIMD4<Double>]) -> (UnsafeMutablePointer<Block>, Int) {
            let count = (source.count + 3) / 4
            let result = UnsafeMutablePointer<Block>.allocate(capacity: count)
            for b in 0..<count {
                var block = Block(x: .zero, y: .zero, z: .zero, w: .zero)
                for k in 0..<4 {
                    // Padding repeats the first entry, which the search below finds first.
                    let s = b * 4 + k < source.count ? source[b * 4 + k] : source[0]
                    block.x[k] = s.x; block.y[k] = s.y; block.z[k] = s.z; block.w[k] = s.w
                }
                (result + b).initialize(to: block)
            }
            return (result, count)
        }
        (vertexBlocks, vertexBlockCount) = blocks(points.map { SIMD4($0, 0) })
        (planeBlocks, planeBlockCount) = blocks(normals)
    }

    deinit {
        vertices.deallocate()
        planes.deallocate()
        starts.deallocate()
        loops.deallocate()
        vertexBlocks.deallocate()
        planeBlocks.deallocate()
    }

    @inline(__always)
    private static func largest(_ blocks: UnsafeMutablePointer<Block>, _ count: Int, _ d: SIMD3<Double>, _ w: Double) -> (Int, Double) {
        var best = -Double.infinity, index = 0
        for b in 0..<count {
            let block = blocks[b]
            let value = block.x * d.x + block.y * d.y + block.z * d.z - block.w * w
            let low = simd_max(value.lowHalf, value.highHalf)
            let top = max(low.x, low.y)
            if top > best {
                best = top
                index = b * 4 + (value.x == top ? 0 : value.y == top ? 1 : value.z == top ? 2 : 3)
            }
        }
        return (index, best)
    }

    /// The corner farthest along `d`.
    func support(_ d: SIMD3<Double>) -> Int { Self.largest(vertexBlocks, vertexBlockCount, d, 0).0 }
    /// The face that points most along `d`.
    func face(along d: SIMD3<Double>) -> Int { Self.largest(planeBlocks, planeBlockCount, d, 0).0 }
    /// The plane that `point` is farthest outside of, or least inside of.
    func plane(at point: SIMD3<Double>) -> (face: Int, distance: Double) {
        let r = Self.largest(planeBlocks, planeBlockCount, point, 1)
        return (r.0, r.1)
    }

    func containsInFace(_ f: Int, _ point: SIMD3<Double>) -> Bool {
        let n = SIMD3(planes[f].x, planes[f].y, planes[f].z)
        let a = Int(starts[f]), b = Int(starts[f + 1])
        var previous = vertices[Int(loops[b - 1])]
        for k in a..<b {
            let next = vertices[Int(loops[k])]
            if simd_dot(simd_cross(next - previous, point - previous), n) < 0 { return false }
            previous = next
        }
        return true
    }
}

/// Volume, center and inertia per unit of mass of a uniform solid.
struct PhysicsMass {
    var volume: Double
    var center: SIMD3<Double>
    /// About `center`.
    var inertia: simd_double3x3

    /// Integrates over a closed surface. Nil when it encloses nothing.
    static func closed(_ points: [SIMD3<Double>], _ triangles: some Sequence<SIMD3<Int>>) -> PhysicsMass? {
        guard let first = points.first else { return nil }
        // Working near the shape keeps the precision of small shapes far from the origin.
        let origin = points.reduce(SIMD3<Double>.zero) { $0 + ($1 - first) / Double(points.count) } + first
        var volume = 0.0, moment = SIMD3<Double>.zero, size = 0.0
        var c = simd_double3x3(0)
        for t in triangles {
            let p = points[t.x] - origin, q = points[t.y] - origin, r = points[t.z] - origin
            let v = simd_dot(p, simd_cross(q, r)) / 6
            volume += v
            size += abs(v)
            let s = p + q + r
            moment += s * (v / 4)
            // Covariance of a tetrahedron with one corner at the origin.
            for k in 0..<3 { c[k] += (p * p[k] + q * q[k] + r * r[k] + s * s[k]) * (v / 20) }
        }
        guard abs(volume) > 1e-9 * size, volume != 0, volume.isFinite else { return nil }
        let center = moment / volume
        c = c * (1 / volume)
        for k in 0..<3 { c[k] -= center * center[k] }
        return .init(volume: abs(volume), center: origin + center, inertia: inertia(covariance: c))
    }

    static func inertia(covariance c: simd_double3x3) -> simd_double3x3 {
        simd_double3x3(diagonal: SIMD3(repeating: c[0][0] + c[1][1] + c[2][2])) - c
    }

    static func covariance(inertia i: simd_double3x3) -> simd_double3x3 {
        simd_double3x3(diagonal: SIMD3(repeating: (i[0][0] + i[1][1] + i[2][2]) / 2)) - i
    }
}

extension PhysicsHullData {
    static let vertexLimit = 128

    /// The hull of a point cloud about its center of mass. Flat and straight clouds get a small thickness.
    static func make(_ cloud: [SIMD3<Double>]) throws -> (data: PhysicsHullData, mass: PhysicsMass) {
        let cloud = try solid(cloud)
        let hull = try outline(of: cloud)
        guard let mass = PhysicsMass.closed(hull.points, hull.triangles) else {
            throw SimulationCacheError("The collision hull has no volume. Choose Box instead.")
        }
        let points = hull.points.map { $0 - mass.center }
        return (PhysicsHullData(points: points, faces: polygons(points, hull.triangles)), mass)
    }

    /// Large clouds are thinned to the points that can matter, which is much faster and gives the same corners.
    private static func outline(of cloud: [SIMD3<Double>]) throws -> ConvexHull {
        guard cloud.count > 2000 else { return try ConvexHull(of: cloud, vertexLimit: vertexLimit) }
        var chosen = Set<Int>()
        let count = 512
        for i in 0..<count {
            let y = 1 - 2 * (Double(i) + 0.5) / Double(count), r = (1 - y * y).squareRoot(), turn = Double(i) * 2.399963229728653
            let d = SIMD3(r * cos(turn), y, r * sin(turn))
            var best = 0, value = -Double.infinity
            for (k, p) in cloud.enumerated() { let v = simd_dot(p, d); if v > value { value = v; best = k } }
            chosen.insert(best)
        }
        while true {
            try Task.checkCancellation()
            let hull = try ConvexHull(of: chosen.sorted().map { cloud[$0] }, vertexLimit: vertexLimit)
            guard hull.points.count < vertexLimit else { return hull }
            // Whatever still sticks out joins, farthest first for each face.
            let origin = hull.points[0], tolerance = 1e-6 * (hull.points.map { simd_distance($0, origin) }.max() ?? 0)
            let planes = hull.triangles.compactMap { t -> SIMD4<Double>? in
                let n = simd_cross(hull.points[t.y] - hull.points[t.x], hull.points[t.z] - hull.points[t.x]), l = simd_length(n)
                return l > 0 ? SIMD4(n / l, simd_dot(n / l, hull.points[t.x])) : nil
            }
            var far = planes.map { _ in (index: -1, distance: tolerance) }
            for (k, p) in cloud.enumerated() {
                for f in planes.indices {
                    let distance = simd_dot(SIMD3(planes[f].x, planes[f].y, planes[f].z), p) - planes[f].w
                    if distance > far[f].distance { far[f] = (k, distance) }
                }
            }
            let before = chosen.count
            for f in far where f.index >= 0 { chosen.insert(f.index) }
            if chosen.count == before { return hull }
        }
    }

    /// Thickness given to shapes without any: a millimetre, or less for tiny ones.
    static func thickness(for extent: Double) -> Double { min(1e-3, extent * 0.01) }

    private static func solid(_ cloud: [SIMD3<Double>]) throws -> [SIMD3<Double>] {
        guard let first = cloud.first else { throw SimulationCacheError("The mesh has no points. Add geometry or turn physics off.") }
        func farthest(_ measure: (SIMD3<Double>) -> Double) -> (point: SIMD3<Double>, value: Double) {
            var best = (point: first, value: -Double.infinity)
            for p in cloud { let v = measure(p); if v > best.value { best = (p, v) } }
            return best
        }
        let a = farthest { simd_distance_squared($0, first) }.point
        let b = farthest { simd_distance_squared($0, a) }.point
        let extent = simd_distance(a, b)
        guard extent > 1e-9 else { throw SimulationCacheError("The mesh has no size. Scale it up or turn physics off.") }
        let axis = (b - a) / extent, half = thickness(for: extent) / 2
        let side = farthest { simd_length_squared(simd_cross($0 - a, axis)) }
        if side.value.squareRoot() < extent * 1e-5 {
            let (u, v) = physicsTangents(axis)
            return [a, b].flatMap { p in [u + v, u - v, v - u, -u - v].map { p + $0 * half } }
        }
        let normal = simd_normalize(simd_cross(axis, side.point - a))
        if farthest({ abs(simd_dot($0 - a, normal)) }).value < extent * 1e-5 {
            return cloud.map { $0 + normal * half } + cloud.map { $0 - normal * half }
        }
        return cloud
    }

    /// Joins triangles that lie in one plane.
    private static func polygons(_ points: [SIMD3<Double>], _ triangles: [SIMD3<Int>]) -> [[Int]] {
        let n = points.count
        var owner = [Int32](repeating: -1, count: n * n)
        func cross(_ t: SIMD3<Int>) -> SIMD3<Double> { simd_cross(points[t.y] - points[t.x], points[t.z] - points[t.x]) }
        for (i, t) in triangles.enumerated() {
            for k in 0..<3 { owner[t[k] * n + t[(k + 1) % 3]] = Int32(i) }
        }
        let areas = triangles.map { simd_length(cross($0)) }
        let tolerance = (points.map(simd_length).max() ?? 0) * 1e-6
        var used = [Bool](repeating: false, count: triangles.count), result = [[Int]]()
        for seed in triangles.indices.sorted(by: { areas[$0] != areas[$1] ? areas[$0] > areas[$1] : $0 < $1 }) where !used[seed] {
            used[seed] = true
            var group = [seed], cursor = 0
            let plane = areas[seed] > 0 ? cross(triangles[seed]) / areas[seed] : .zero
            let origin = points[triangles[seed].x]
            while cursor < group.count, areas[seed] > 0 {
                let t = triangles[group[cursor]]
                cursor += 1
                for k in 0..<3 {
                    let twin = Int(owner[t[(k + 1) % 3] * n + t[k]])
                    guard twin >= 0, !used[twin] else { continue }
                    let u = triangles[twin]
                    guard (0..<3).allSatisfy({ abs(simd_dot(points[u[$0]] - origin, plane)) <= tolerance }),
                          simd_dot(cross(u), plane) >= -tolerance * tolerance else { continue }
                    used[twin] = true
                    group.append(twin)
                }
            }
            if group.count > 1, let loop = outline(group.map { triangles[$0] }, n) {
                result.append(loop)
            } else {
                result += group.filter { areas[$0] > 0 }.map { [triangles[$0].x, triangles[$0].y, triangles[$0].z] }
            }
        }
        return result
    }

    private static func outline(_ group: [SIMD3<Int>], _ n: Int) -> [Int]? {
        var edges = Set<Int>()
        for t in group { for k in 0..<3 { edges.insert(t[k] * n + t[(k + 1) % 3]) } }
        var next = [Int](repeating: -1, count: n), count = 0, start = n
        for t in group {
            for k in 0..<3 {
                let a = t[k], b = t[(k + 1) % 3]
                if edges.contains(b * n + a) { continue }
                guard next[a] < 0 else { return nil }
                next[a] = b
                count += 1
                start = min(start, a)
            }
        }
        guard count >= 3, start < n else { return nil }
        var loop = [start], v = next[start]
        while v != start, v >= 0, loop.count < count { loop.append(v); v = next[v] }
        return v == start && loop.count == count ? loop : nil
    }
}

/// Two unit vectors that form a right-handed frame with the unit vector `n`: u × v = n.
@inline(__always)
func physicsTangents(_ n: SIMD3<Double>) -> (u: SIMD3<Double>, v: SIMD3<Double>) {
    let sign = n.z >= 0 ? 1.0 : -1.0
    let a = -1 / (sign + n.z), b = n.x * n.y * a
    return (SIMD3(1 + sign * n.x * n.x * a, sign * b, -sign * n.x), SIMD3(b, sign + n.y * n.y * a, -n.y))
}
