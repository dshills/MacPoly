import Foundation
import PolyEvaluation
import PolyGeometry
import simd

/// How round a mesh with flat facets is, for the bright edge of drawn materials. A low-poly ball is round although each facet is flat,
/// while the side of a crate is flat even if a narrow bevel runs along it.
enum DrawnFacets {
    /// Facets that meet at more than this belong to a corner, not to a round form.
    static let widest: Float = 0.5   // cosine of 60 degrees

    /// One value for each corner, 0 flat to 1 round, or nil when the mesh has no round facets. Smooth parts stay at 0, because the shaders
    /// see for themselves how those turn. `reach` is half the length of the mesh.
    static func bends(_ mesh: EvaluatedRenderMesh) -> [SIMD2<Float>]? {
        let size = mesh.localBounds.max - mesh.localBounds.min
        return bends(mesh.displayMesh.vertices, mesh.displayMesh.indices, reach: Float(size.max()) / 2)
    }

    static func bends(_ vertices: UnsafeBufferPointer<PGDisplayVertex>, _ indices: UnsafeBufferPointer<UInt32>, reach: Float) -> [SIMD2<Float>]? {
        func normal(_ index: UInt32) -> SIMD3<Float> { let n = vertices[Int(index)].normal; return SIMD3(n.x, n.y, n.z) }
        func place(_ index: UInt32) -> SIMD3<Float> { let p = vertices[Int(index)].position; return SIMD3(p.x, p.y, p.z) }
        let same: Float = 0.99999
        // Triangles with the same normal at all three corners.
        var flat = [Int](), normals = [SIMD3<Float>](), areas = [Float]()
        for start in stride(from: 0, to: indices.count - 2, by: 3) {
            let n = normal(indices[start])
            guard simd_dot(n, normal(indices[start + 1])) > same, simd_dot(n, normal(indices[start + 2])) > same else { continue }
            let a = place(indices[start])
            flat.append(start)
            normals.append(n)
            areas.append(simd_length(simd_cross(place(indices[start + 1]) - a, place(indices[start + 2]) - a)) / 2)
        }
        guard flat.count > 1, reach > 0 else { return nil }

        // Triangles that touch and look the same way form one facet.
        var owner = Array(flat.indices)
        func root(_ triangle: Int) -> Int {
            var at = triangle
            while owner[at] != at { owner[at] = owner[owner[at]]; at = owner[at] }
            return at
        }
        var around: [SIMD3<Float>: [Int]] = [:]   // one triangle for each direction at a place
        for (triangle, start) in flat.enumerated() {
            for corner in 0..<3 {
                let at = place(indices[start + corner])
                if let twin = around[at]?.first(where: { simd_dot(normals[$0], normals[triangle]) > same }) {
                    owner[root(triangle)] = root(twin)
                } else {
                    around[at, default: []].append(triangle)
                }
            }
        }
        var area = [Float](repeating: 0, count: flat.count)
        for triangle in flat.indices { area[root(triangle)] += areas[triangle] }

        // A facet turns toward its neighbors, more toward large ones. Beside its own size that tells how round the form is there.
        var turn = [Float](repeating: 0, count: flat.count)
        for facets in around.values where facets.count > 1 {
            for a in facets {
                let mine = root(a)
                for b in facets where b != a {
                    let c = simd_dot(normals[a], normals[b]), other = root(b)
                    guard c > widest, other != mine else { continue }
                    turn[mine] = max(turn[mine], acos(min(c, 1)) * area[other] / max(area[mine] + area[other], .leastNormalMagnitude))
                }
            }
        }
        var bends = [SIMD2<Float>](repeating: .zero, count: vertices.count), any = false
        for (triangle, start) in flat.enumerated() {
            let facet = root(triangle)
            let round = turn[facet] * reach / max(area[facet].squareRoot(), .leastNormalMagnitude), part = min(max((round - 0.1) / 0.15, 0), 1)
            let bend = part * part * (3 - 2 * part)
            guard bend > 0 else { continue }
            any = true
            for corner in 0..<3 { bends[Int(indices[start + corner])].x = max(bends[Int(indices[start + corner])].x, bend) }
        }
        return any ? bends : nil
    }
}
