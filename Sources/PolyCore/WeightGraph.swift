import Foundation
import simd

/// Stops long work from another thread. Solvers poll it between short steps.
public final class WeightWork: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    public init() {}
    public func cancel() { lock.withLock { stopped = true } }
    public var isCancelled: Bool { lock.withLock { stopped } }
}

/// Mesh connectivity for weight tools. Vertices at the same place, as split by
/// many importers along texture seams, share a node, so a seam cannot tear.
struct WeightGraph {
    static let maximumVertices = 2_000_000

    let ids: [UInt64]
    /// World positions of the nodes.
    let positions: [SIMD3<Double>]
    /// The node of each mesh vertex, in mesh order.
    let nodeOfVertex: [Int32]
    /// Triangles between nodes.
    let triangles: [SIMD3<Int32>]
    /// Compressed neighbor lists.
    let starts: [Int32]
    let neighbors: [Int32]
    let size: Double

    var nodeCount: Int { positions.count }

    /// `posed` replaces the mesh positions, still in object space, for painting on a posed character.
    init(mesh: MeshHandle, world: simd_double4x4, posed: [SIMD3<Double>]? = nil) throws {
        let vertices = mesh.vertices, corners = mesh.corners
        guard vertices.count <= Self.maximumVertices else {
            throw PolyCoreError.invalidOperation("Weight tools work on meshes with up to \(Self.maximumVertices) vertices.")
        }
        guard world.isFinite, posed == nil || posed?.count == vertices.count else {
            throw PolyCoreError.invalidOperation("The mesh has an invalid transform.")
        }
        // Welding always follows the shape at rest, so a pose cannot glue two lips together.
        var low = SIMD3<Double>(repeating: .infinity), high = SIMD3<Double>(repeating: -.infinity)
        var rest = [SIMD3<Double>]()
        rest.reserveCapacity(vertices.count)
        for vertex in vertices {
            let p = world.transformPoint(SIMD3(pgVec3d: vertex.position))
            guard p.isFinite else { throw PolyCoreError.invalidOperation("The mesh has a vertex without a valid position.") }
            rest.append(p)
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        size = rest.isEmpty ? 0 : max(simd_distance(low, high), 1e-9)
        let step = size * 1e-7
        var table = [SIMD3<Int64>: Int32](minimumCapacity: rest.count)
        var lookup = [UInt64: Int32](minimumCapacity: rest.count)
        var nodes = [SIMD3<Double>](), owner = [Int32](), names = [UInt64]()
        owner.reserveCapacity(rest.count)
        names.reserveCapacity(rest.count)
        for (i, p) in rest.enumerated() {
            let q = ((p - low) / step).rounded(.toNearestOrEven)
            let key = SIMD3(Int64(q.x), Int64(q.y), Int64(q.z))
            let node: Int32
            if let known = table[key] { node = known } else {
                node = Int32(nodes.count)
                table[key] = node
                let shown = posed.map { world.transformPoint($0[i]) } ?? p
                guard shown.isFinite else { throw PolyCoreError.invalidOperation("The posed mesh has a vertex without a valid position.") }
                nodes.append(shown)
            }
            owner.append(node)
            names.append(vertices[i].id)
            lookup[vertices[i].id] = node
        }
        ids = names
        nodeOfVertex = owner
        positions = nodes
        var tris = [SIMD3<Int32>]()
        tris.reserveCapacity(corners.count)
        for face in mesh.faces {
            let start = Int(face.cornerStart), count = Int(face.cornerCount)
            guard count >= 3, let first = lookup[corners[start].vertexID] else { continue }
            for k in 1..<count - 1 {
                guard let b = lookup[corners[start + k].vertexID], let c = lookup[corners[start + k + 1].vertexID] else { continue }
                if first != b, b != c, c != first { tris.append([first, b, c]) }
            }
        }
        triangles = tris
        // Neighbors follow mesh edges, not the diagonals of a face.
        var links = [UInt64]()
        links.reserveCapacity(mesh.edges.count * 2)
        for edge in mesh.edges {
            guard let a = lookup[edge.v0], let b = lookup[edge.v1], a != b else { continue }
            links.append(UInt64(a) << 32 | UInt64(b))
            links.append(UInt64(b) << 32 | UInt64(a))
        }
        links.sort()
        var offsets = [Int32](repeating: 0, count: nodes.count + 1), list = [Int32]()
        list.reserveCapacity(links.count)
        var prior: UInt64?
        for link in links where link != prior {
            prior = link
            offsets[Int(link >> 32) + 1] += 1
            list.append(Int32(link & 0xffff_ffff))
        }
        for i in 1..<offsets.count { offsets[i] += offsets[i - 1] }
        starts = offsets
        neighbors = list
    }

    func adjacent(_ node: Int) -> ArraySlice<Int32> { neighbors[Int(starts[node])..<Int(starts[node + 1])] }

    /// The connected part of every node, numbered from zero.
    func parts() -> (of: [Int32], count: Int) {
        var part = [Int32](repeating: -1, count: nodeCount), count: Int32 = 0, stack = [Int32]()
        for seed in part.indices where part[seed] < 0 {
            part[seed] = count
            stack.append(Int32(seed))
            while let node = stack.popLast() {
                for other in adjacent(Int(node)) where part[Int(other)] < 0 {
                    part[Int(other)] = count
                    stack.append(other)
                }
            }
            count += 1
        }
        return (part, Int(count))
    }
}

/// Finds nearby points without looking at all of them.
struct PointGrid {
    private let cell: Double
    private var buckets: [SIMD3<Int32>: [Int32]] = [:]
    private let points: [SIMD3<Double>]
    private let extent: Int32

    init(_ points: [SIMD3<Double>], indices: [Int32]? = nil, cell requested: Double) {
        self.points = points
        var top = 0.0
        for p in points { top = max(top, simd_reduce_max(simd_abs(p))) }
        cell = max(requested, top / 1_000_000, 1e-9)
        var reach: Int32 = 1
        for i in indices ?? points.indices.map(Int32.init) {
            let key = Self.key(points[Int(i)], cell)
            buckets[key, default: []].append(i)
            reach = max(reach, abs(key.x), abs(key.y), abs(key.z))
        }
        extent = reach
    }

    private static func key(_ p: SIMD3<Double>, _ cell: Double) -> SIMD3<Int32> {
        let q = (p / cell).rounded(.down)
        return SIMD3(Int32(q.x), Int32(q.y), Int32(q.z))
    }

    func within(_ radius: Double, of center: SIMD3<Double>, _ body: (Int, Double) -> Void) {
        let square = radius * radius
        func visit(_ list: [Int32]) {
            for i in list {
                let d = simd_distance_squared(points[Int(i)], center)
                if d <= square { body(Int(i), d.squareRoot()) }
            }
        }
        let limit = Double(extent + 1) * cell
        let low = Self.key(simd_clamp(center - radius, SIMD3(repeating: -limit), SIMD3(repeating: limit)), cell)
        let high = Self.key(simd_clamp(center + radius, SIMD3(repeating: -limit), SIMD3(repeating: limit)), cell)
        let cells = (Double(high.x - low.x) + 1) * (Double(high.y - low.y) + 1) * (Double(high.z - low.z) + 1)
        if cells > Double(buckets.count) {
            for list in buckets.values { visit(list) }
            return
        }
        for x in low.x...high.x { for y in low.y...high.y { for z in low.z...high.z {
            if let list = buckets[[x, y, z]] { visit(list) }
        } } }
    }

    /// The closest point no farther than `limit`.
    func nearest(to center: SIMD3<Double>, limit: Double) -> Int? {
        var radius = min(cell, limit)
        while true {
            var best = -1, distance = Double.infinity
            within(radius, of: center) { i, d in
                if d < distance || (d == distance && i < best) { best = i; distance = d }
            }
            if best >= 0 { return best }
            if radius >= limit { return nil }
            radius = min(radius * 2, limit)
        }
    }
}
