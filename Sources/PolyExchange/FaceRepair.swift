import Foundation
import PolyCore
import simd

/// Changes the faces of a file only as far as the mesh kernel needs to edit them. The surface looks the same afterwards.
/// A face is a list of places in `corners`, and a corner names its point.
struct FaceRepair {
    let corners: [UInt32]
    let pointCount: Int

    /// Removes faces without area and turns faces that cross themselves into triangles.
    func repairFaces(_ faces: inout [[Int]], _ owners: inout [Int], placed: [SIMD3<Double>]) -> Int {
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for p in placed { low = simd_min(low, p); high = simd_max(high, p) }
        let tolerance = max(1e-9, simd_distance(low, high) * 1e-10), smallest = tolerance * tolerance
        var kept = [[Int]](), keptOwners = [Int](), removed = 0
        func normal(_ face: [Int]) -> SIMD3<Double> {
            let origin = placed[Int(corners[face[0]])]
            return (1..<(face.count - 1)).reduce(.zero) { $0 + simd_cross(placed[Int(corners[face[$1]])] - origin, placed[Int(corners[face[$1 + 1]])] - origin) / 2 }
        }
        for (face, owner) in zip(faces, owners) {
            // A vertex used twice in a row, or twice at all, has no place in a simple outline.
            var outline = [Int](), seen = Set<UInt32>()
            for corner in face where seen.insert(corners[corner]).inserted { outline.append(corner) }
            guard outline.count >= 3 else { removed += 1; continue }
            let total = normal(outline)
            if outline.count == 3 || outline.count == face.count && Self.simple(outline.map { placed[Int(corners[$0])] }, normal: total, smallest: smallest) {
                if simd_length(total) > smallest { kept.append(outline); keptOwners.append(owner) } else { removed += 1 }
                continue
            }
            // Try every corner as the fan's centre and keep the one with the best worst triangle.
            var best = [[Int]](), score = -Double.infinity
            for centre in outline.indices.prefix(64) {
                let turned = Array(outline[centre...] + outline[..<centre])
                let fan = (1..<(turned.count - 1)).map { [turned[0], turned[$0], turned[$0 + 1]] }
                let worst = fan.map { simd_dot(normal($0), total) }.min() ?? 0
                if worst > score { (best, score) = (fan, worst) }
            }
            let solid = best.filter { simd_length(normal($0)) > smallest }
            if solid.isEmpty { removed += 1 }
            kept += solid
            keptOwners += solid.map { _ in owner }
        }
        faces = kept
        owners = keptOwners
        return removed
    }

    /// Whether an outline can stay one face: no edges cross and no corner is flat enough to leave an empty triangle.
    private static func simple(_ p: [SIMD3<Double>], normal: SIMD3<Double>, smallest: Double) -> Bool {
        guard let n = normal.normalized(), p.count <= 64 else { return false }
        // The kernel tests crossings in the dominant-axis projection. A warped
        // quad can be simple in its tangent plane and cross in that projection.
        // Match projectFace's fallback if dropping the axis collapses an edge.
        let axis = abs(n.x) >= max(abs(n.y), abs(n.z)) ? 0 : abs(n.y) >= abs(n.z) ? 1 : 2
        let u = (axis + 1) % 3, v = (axis + 2) % 3
        let collapsed = p.indices.contains { i in
            let a = p[i], b = p[(i + 1) % p.count]
            return a[u] == b[u] && a[v] == b[v]
        }
        func side(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Double {
            let cross = simd_cross(b - a, c - a)
            return collapsed ? simd_dot(cross, n) : cross[axis]
        }
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            if abs(side(a, b, p[(i + 2) % p.count])) <= smallest * 2 { return false }
            for j in p.indices where j > i + 1 && (j + 1) % p.count != i {
                let c = p[j], d = p[(j + 1) % p.count]
                if side(a, b, c) * side(a, b, d) <= 0, side(c, d, a) * side(c, d, b) <= 0 { return false }
            }
        }
        return true
    }

    /// Gives every fan of connected faces its own vertices. Returns how many were added.
    func separate(_ faces: [[Int]], _ pointOf: inout [Int], _ sources: inout [Int]) -> Int {
        struct Edge: Hashable { let a: UInt32, b: UInt32 }
        var alone = Set<Int>(), seen = Set<[UInt32]>()
        // Two faces on the same vertices, such as a leaf with a separate back.
        for (index, face) in faces.enumerated() where !seen.insert(face.map { corners[$0] }.sorted()).inserted { alone.insert(index) }
        for attempt in 0..<8 {
            if attempt == 7 { alone = Set(faces.indices) }
            var uses = [Edge: [(face: Int, from: Int, to: Int)]]()
            for (index, face) in faces.enumerated() where !alone.contains(index) {
                for k in face.indices {
                    let from = face[k], to = face[(k + 1) % face.count], a = corners[from], b = corners[to]
                    uses[Edge(a: min(a, b), b: max(a, b)), default: []].append((index, from, to))
                }
            }
            var link = Array(corners.indices)
            func root(_ i: Int) -> Int {
                var i = i
                while link[i] != i { link[i] = link[link[i]]; i = link[i] }
                return i
            }
            for pair in uses.values where pair.count == 2 && corners[pair[0].from] == corners[pair[1].to] {
                link[root(pair[0].from)] = root(pair[1].to)
                link[root(pair[0].to)] = root(pair[1].from)
            }
            // Faces that still share an edge badly after joining their fans have to stand alone.
            var after = [SIMD2<Int>: Int](), bad = Set<Int>()
            for (index, face) in faces.enumerated() where !alone.contains(index) {
                var used = Set<Int>()
                for k in face.indices {
                    let from = root(face[k]), to = root(face[(k + 1) % face.count])
                    if !used.insert(from).inserted || after.updateValue(index, forKey: [from, to]) != nil { bad.insert(index) }
                }
            }
            if !bad.isEmpty, attempt < 7 { alone.formUnion(bad); continue }

            var vertex = [Int: Int](), first = Set<Int>(), added = 0
            pointOf = corners.map(Int.init)
            sources = Array(0..<pointCount)
            for corner in faces.flatMap({ $0 }) {
                let r = root(corner), point = Int(corners[corner])
                if let known = vertex[r] { pointOf[corner] = known; continue }
                if first.insert(point).inserted { vertex[r] = point } else {
                    vertex[r] = sources.count
                    sources.append(point)
                    added += 1
                }
                pointOf[corner] = vertex[r]!
            }
            return added
        }
        return 0
    }
}
