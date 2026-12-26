import Foundation
import PolyCore
import PolyGeometry
import simd

/// The hard, outward edges around every face of a mesh. A material with soft edges turns the direction of the surface near them toward
/// their neighbor, so that they catch light. The mesh itself stays as it is. See `softEdges` in the shaders, which must do the same.
public struct HardEdges: Sendable {
    public struct Edge: Sendable {
        public var from, to: SIMD3<Float>
        /// The direction of the neighbor at both ends.
        public var first, last: SIMD3<Float>
        /// How far the face reaches away from this edge, less where the neighbor turns only a little.
        public var reach: Float
    }

    public private(set) var edges: [Edge] = []
    /// For each corner of the mesh the edges near its face.
    public private(set) var near: [Range<Int>] = []

    public static let mostPerFace = 24
    /// Neighbors that meet at less than this angle look like one bent surface.
    static let leastTurn = cos(30 * Float.pi / 180)
    /// From here on an edge gets its whole width. Below, the facets of a low-poly barrel are its form and stay clear.
    static let fullTurn: Float = 60 * .pi / 180
    /// The widest rounding, as a share of the face. The middle of a small facet stays flat.
    static let share: Float = 0.25

    /// Nil when the mesh has none.
    public init?(_ handle: MeshHandle, displayMesh: DisplayMeshHandle) {
        // The display buffer is borrowed. Keep the triangulation alive through its last read.
        defer { withExtendedLifetime(displayMesh) {} }
        let display = displayMesh.vertices
        let faces = handle.faces, links = handle.corners
        guard display.count == links.count, !faces.isEmpty else { return nil }
        func place(_ corner: Int) -> SIMD3<Float> { let p = display[corner].position; return SIMD3(p.x, p.y, p.z) }
        func way(_ corner: Int) -> SIMD3<Float> { let n = display[corner].normal; return SIMD3(n.x, n.y, n.z) }
        var owner = [Int32](repeating: 0, count: links.count), middles = [SIMD3<Float>](repeating: .zero, count: faces.count)
        for f in 0..<faces.count {
            let start = Int(faces[f].cornerStart), count = Int(faces[f].cornerCount)
            for corner in start..<start + count { owner[corner] = Int32(f); middles[f] += place(corner) / Float(count) }
        }
        func next(_ corner: Int) -> Int {
            let face = faces[Int(owner[corner])]
            return corner + 1 < Int(face.cornerStart + face.cornerCount) ? corner + 1 : Int(face.cornerStart)
        }
        // What each corner's own side sees of its hard edge. Pairs of sides lie next to each other once sorted by edge.
        var own = [Int32](repeating: -1, count: links.count), seen = [Edge]()
        let sides = (0..<links.count).map { (id: links[$0].edgeID, corner: $0) }.sorted { ($0.id, $0.corner) < ($1.id, $1.corner) }
        var i = 0
        while i < sides.count {
            var end = i + 1
            while end < sides.count, sides[end].id == sides[i].id { end += 1 }
            defer { i = end }
            guard end - i == 2 else { continue }
            for (a, b) in [(sides[i].corner, sides[i + 1].corner), (sides[i + 1].corner, sides[i].corner)] {
                let same = links[a].vertexID == links[b].vertexID, p0 = place(a), p1 = place(next(a))
                let n0 = way(same ? b : next(b)), n1 = way(same ? next(b) : b), along = p1 - p0, length = simd_length_squared(along)
                guard min(simd_dot(way(a), n0), simd_dot(way(next(a)), n1)) < Self.leastTurn, length > 1e-16,
                      // An inner edge lies in a groove and catches no light.
                      simd_dot(way(a) + way(next(a)), middles[Int(owner[b])] - (p0 + p1) / 2) < 0 else { continue }
                let face = faces[Int(owner[a])]
                var reach: Float = 0
                for corner in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                    let away = place(corner) - p0
                    reach = max(reach, simd_length(away - along * (simd_dot(away, along) / length)))
                }
                let turn = acos(min(max(min(simd_dot(way(a), n0), simd_dot(way(next(a)), n1)), -1), 1)), least = acos(Self.leastTurn)
                reach *= min(max((turn - least) / (Self.fullTurn - least), 0), 1)
                own[a] = Int32(seen.count)
                seen.append(Edge(from: p0, to: p1, first: n0, last: n1, reach: reach))
            }
        }
        if seen.isEmpty { return nil }
        let around = (0..<links.count).map { (id: links[$0].vertexID, corner: $0) }.sorted { ($0.id, $0.corner) < ($1.id, $1.corner) }
        var spot = [Int32](repeating: 0, count: links.count)
        for (k, entry) in around.enumerated() { spot[entry.corner] = k > 0 && around[k - 1].id == entry.id ? spot[around[k - 1].corner] : Int32(k) }
        near = .init(repeating: 0..<0, count: links.count)
        var list = [Int32]()
        for f in 0..<faces.count {
            let corners = Int(faces[f].cornerStart)..<Int(faces[f].cornerStart + faces[f].cornerCount)
            list.removeAll(keepingCapacity: true)
            for corner in corners where own[corner] >= 0 { list.append(own[corner]) }
            // A flat side can be cut into several faces. An edge of the next one still lies close to this one.
            for corner in corners {
                var k = Int(spot[corner])
                while k < around.count, around[k].id == links[corner].vertexID {
                    let other = around[k].corner, face = faces[Int(owner[other])]
                    k += 1
                    guard Int(owner[other]) != f, simd_dot(way(other), way(corner)) > Self.leastTurn else { continue }
                    for side in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) where own[side] >= 0 && list.count < Self.mostPerFace && !list.contains(own[side]) {
                        list.append(own[side])
                    }
                }
            }
            guard !list.isEmpty else { continue }
            let start = edges.count
            for index in list.prefix(Self.mostPerFace) { edges.append(seen[Int(index)]) }
            for corner in corners { near[corner] = start..<edges.count }
        }
    }

    public init?(_ mesh: EvaluatedRenderMesh) { self.init(mesh.meshHandle, displayMesh: mesh.displayMesh) }

    /// The softened direction. `n` and the result belong to the space of the mesh stretched by `scale`, `at` to the mesh itself.
    public func soften(_ n: SIMD3<Double>, at: SIMD3<Double>, corner: Int, width: Double, scale: SIMD3<Double>) -> SIMD3<Double> {
        guard near.indices.contains(corner), width > 0 else { return n }
        var turn = SIMD3<Double>.zero
        for edge in edges[near[corner]] {
            let from = SIMD3<Double>(edge.from), along = (SIMD3<Double>(edge.to) - from) * scale, away = (at - from) * scale
            let t = min(max(simd_dot(away, along) / max(simd_length_squared(along), 1e-20), 0), 1)
            let radius = min(width, Double(Self.share * edge.reach) * scale.min()), close = 1 - simd_length(away - along * t) / max(radius, 1e-12)
            guard close > 0 else { continue }
            let other = simd_normalize((SIMD3<Double>(edge.first) * (1 - t) + SIMD3<Double>(edge.last) * t) / scale)
            turn += other * max(0, close * Self.weight(simd_dot(n, other)) - simd_dot(turn, other))
        }
        return simd_normalize(n + turn)
    }

    /// A blade keeps some of its bite: the sharper an edge, the less of it turns.
    static func weight(_ facing: Double) -> Double { 1 + 0.6 * min(facing, 0) }
}
