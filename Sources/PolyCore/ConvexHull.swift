import Foundation
import simd

/// A closed triangle hull of a point cloud, bounded in size for game physics.
///
/// Points are added farthest first. When the vertex limit is reached the hull is
/// therefore the best available inner approximation, never a random subset.
public struct ConvexHull: Sendable, Equatable {
    public let points: [SIMD3<Double>]
    /// Counterclockwise seen from outside.
    public let triangles: [SIMD3<Int>]

    /// PhysX accepts at most 64 vertices for hulls that also run on its GPU
    /// solver, so this is the default used for generated collision.
    public static let gameVertexLimit = 64

    private struct Face {
        var corners: SIMD3<Int>
        var normal: SIMD3<Double>
        var offset: Double
        var outside: [Int] = []
        var alive = true

        func distance(_ p: SIMD3<Double>) -> Double { simd_dot(normal, p) - offset }
    }

    private struct Edge: Hashable {
        let a: Int, b: Int
    }

    public init(of cloud: [SIMD3<Double>], vertexLimit: Int = ConvexHull.gameVertexLimit) throws {
        guard vertexLimit >= 4, cloud.count >= 4, cloud.allSatisfy(\.isFinite) else {
            throw PolyCoreError.invalidOperation("A convex hull needs at least four finite points.")
        }
        var low = cloud[0], high = cloud[0]
        for p in cloud { low = simd_min(low, p); high = simd_max(high, p) }
        let extent = simd_length(high - low)
        let epsilon = extent * 1e-7
        let flat = PolyCoreError.invalidOperation("A convex hull needs a shape with volume. Use a box for flat geometry.")
        func farthest(_ measure: (SIMD3<Double>) -> Double) -> (index: Int, value: Double) {
            var best = (index: 0, value: -Double.infinity)
            for (i, p) in cloud.enumerated() {
                let value = measure(p)
                if value > best.value { best = (i, value) }
            }
            return best
        }
        let centre = (low + high) / 2
        let a = farthest { simd_distance_squared($0, centre) }.index
        let b = farthest { simd_distance_squared($0, cloud[a]) }.index
        guard simd_distance(cloud[a], cloud[b]) > epsilon else { throw flat }
        let axis = simd_normalize(cloud[b] - cloud[a])
        let line = farthest { simd_length(simd_cross($0 - cloud[a], axis)) }
        guard line.value > epsilon else { throw flat }
        let c = line.index
        let plane = simd_normalize(simd_cross(cloud[b] - cloud[a], cloud[c] - cloud[a]))
        let apex = farthest { abs(simd_dot($0 - cloud[a], plane)) }
        guard apex.value > epsilon * 10 else { throw flat }
        let d = apex.index

        var faces = [Face](), owner = [Edge: Int]()
        func add(_ x: Int, _ y: Int, _ z: Int) -> Int {
            let cross = simd_cross(cloud[y] - cloud[x], cloud[z] - cloud[x])
            let length = simd_length(cross)
            let normal = length > 0 ? cross / length : .zero
            let index = faces.count
            faces.append(Face(corners: [x, y, z], normal: normal, offset: simd_dot(normal, cloud[x])))
            owner[Edge(a: x, b: y)] = index
            owner[Edge(a: y, b: z)] = index
            owner[Edge(a: z, b: x)] = index
            return index
        }
        let above = simd_dot(cloud[d] - cloud[a], plane) > 0
        let base = above ? [a, c, b] : [a, b, c]
        var fresh = [add(base[0], base[1], base[2])]
        for i in 0..<3 { fresh.append(add(base[(i + 1) % 3], base[i], d)) }

        func assign(_ indices: some Sequence<Int>, to candidates: [Int]) {
            for i in indices {
                var target: Int?, best = epsilon
                for face in candidates {
                    let distance = faces[face].distance(cloud[i])
                    if distance > best { best = distance; target = face }
                }
                if let target { faces[target].outside.append(i) }
            }
        }
        assign(cloud.indices, to: fresh)

        var used = 4
        while used < vertexLimit {
            var start: Int?, next = 0, best = epsilon
            for (i, face) in faces.enumerated() where face.alive {
                for p in face.outside {
                    let distance = face.distance(cloud[p])
                    if distance > best { best = distance; start = i; next = p }
                }
            }
            guard let start else { break }
            var visible = [start], seen: Set<Int> = [start], cursor = 0
            var horizon = [Edge]()
            while cursor < visible.count {
                let v = faces[visible[cursor]].corners
                cursor += 1
                for edge in [Edge(a: v.x, b: v.y), Edge(a: v.y, b: v.z), Edge(a: v.z, b: v.x)] {
                    guard let twin = owner[Edge(a: edge.b, b: edge.a)] else {
                        throw PolyCoreError.invalidOperation("Could not close the convex hull.")
                    }
                    if seen.contains(twin) { continue }
                    if faces[twin].distance(cloud[next]) > epsilon {
                        seen.insert(twin)
                        visible.append(twin)
                    } else {
                        horizon.append(edge)
                    }
                }
            }
            // An edge recorded before its neighbor became visible is interior.
            horizon.removeAll { seen.contains(owner[Edge(a: $0.b, b: $0.a)] ?? -1) }
            var orphans = [Int]()
            for index in visible {
                let v = faces[index].corners
                for edge in [Edge(a: v.x, b: v.y), Edge(a: v.y, b: v.z), Edge(a: v.z, b: v.x)] { owner[edge] = nil }
                orphans += faces[index].outside
                faces[index].outside = []
                faces[index].alive = false
            }
            assign(orphans.filter { $0 != next }, to: horizon.map { add($0.a, $0.b, next) })
            used += 1
        }

        var remap = [Int: Int](), kept = [SIMD3<Double>](), result = [SIMD3<Int>]()
        for face in faces where face.alive {
            var corners = SIMD3<Int>()
            for k in 0..<3 {
                let source = face.corners[k]
                if remap[source] == nil {
                    remap[source] = kept.count
                    kept.append(cloud[source])
                }
                corners[k] = remap[source] ?? 0
            }
            result.append(corners)
        }
        points = kept
        triangles = result
    }

    public var volume: Double {
        triangles.reduce(0) { $0 + simd_dot(points[$1.x], simd_cross(points[$1.y], points[$1.z])) / 6 }
    }
}
