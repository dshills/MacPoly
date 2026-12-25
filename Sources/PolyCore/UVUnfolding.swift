import Foundation
import simd
import PolyGeometry

/// Lays a surface flat without letting it fold over itself. Pieces that come out right are left alone.
/// One that folds is cut a little more and flattened again: a band gets one straight cut, then a piece is
/// parted into the six sides of a box, then into flatter and flatter patches.
struct UVUnfolding {
    /// Flattened, but not yet given its even scale by the caller.
    private(set) var mesh: MeshHandle
    /// Edges that got a cut here.
    private(set) var cuts = Set<UInt64>()

    private let lay: (MeshHandle) -> MeshHandle
    private let faces: [PGFaceRecord], corners: [PGCornerRecord], normals: [SIMD3<Double>], areas: [Double]
    private let points: [SIMD3<Double>]
    /// Point index of every corner.
    private let point: [Int]
    /// The corner across the edge, or -1.
    private let twin: [Int]
    private let faceOfCorner: [Int], next: [Int]
    /// Index of every face by its ID.
    private let indexOfFace: [UInt64: Int]
    private var seams: Set<UInt64>
    private var level: [Level]

    private enum Level: Int { case whole, opened, sides, patches, flat, single }
    private static let seamFlag = UInt32(PG_EDGE_SEAM.rawValue)

    /// - Parameter lay: Scales and packs the pieces, so that only real folds are left lying on each other.
    init(_ mesh: MeshHandle, lay: @escaping (MeshHandle) -> MeshHandle) {
        self.mesh = mesh
        self.lay = lay
        // The mesh changes while this runs, so these are copies.
        faces = withExtendedLifetime(mesh) { Array(mesh.faces) }
        corners = withExtendedLifetime(mesh) { Array(mesh.corners) }
        let vertices = withExtendedLifetime(mesh) { Array(mesh.vertices) }
        points = vertices.map { [$0.position.x, $0.position.y, $0.position.z] }
        let indexOfPoint = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
        point = corners.map { indexOfPoint[$0.vertexID] ?? 0 }
        indexOfFace = Dictionary(uniqueKeysWithValues: faces.enumerated().map { ($1.id, $0) })
        seams = withExtendedLifetime(mesh) { Set(mesh.edges.lazy.filter { $0.flags & Self.seamFlag != 0 }.map(\.id)) }
        level = Array(repeating: .whole, count: faces.count)

        var owner = [Int](repeating: 0, count: corners.count), next = owner, twin = [Int](repeating: -1, count: corners.count)
        var normals = [SIMD3<Double>](), areas = [Double](), waiting = [UInt64: Int](), crowded = Set<UInt64>()
        for (f, face) in faces.enumerated() {
            let start = Int(face.cornerStart), end = start + Int(face.cornerCount)
            var normal = SIMD3<Double>.zero
            for c in start..<end {
                owner[c] = f
                next[c] = c + 1 < end ? c + 1 : start
                normal += simd_cross(points[point[c]] - points[point[start]], points[point[next[c]]] - points[point[start]])
            }
            let length = simd_length(normal)
            normals.append(length > 0 ? normal / length : [0, 1, 0])
            areas.append(length / 2)
        }
        for c in corners.indices {
            let edge = corners[c].edgeID
            guard let other = waiting[edge] else { waiting[edge] = c; continue }
            // Three faces at one edge, or two that face opposite ways, do not continue each other.
            if twin[other] >= 0 { crowded.insert(edge) }
            else if point[c] == point[next[other]], point[other] == point[next[c]] { twin[c] = other; twin[other] = c }
        }
        for c in corners.indices where crowded.contains(corners[c].edgeID) { twin[c] = -1 }
        (self.twin, self.next, faceOfCorner, self.normals, self.areas) = (twin, next, owner, normals, areas)
    }

    /// Flattens the whole mesh. Fails only when it is cancelled or the mesh cannot be edited.
    mutating func run() throws {
        var pending = pieces()
        while !pending.isEmpty {
            try Task.checkCancellation()
            var failed = [[Int]]()
            try flatten(pending, failed: &failed)
            mesh = lay(mesh)
            let folded = try folded().union(failed.compactMap(\.first)).union(strained(pending))
            guard !folded.isEmpty else { return }
            var changed = Set<Int>(), added = Set<UInt64>(), removed = Set<UInt64>()
            // What only opened a band goes when the band is parted along other lines.
            for piece in pieces() where piece.contains(where: folded.contains) {
                guard let level = part(piece, added: &added, removed: &removed) else { continue }
                for f in piece { self.level[f] = level }
                changed.formUnion(piece)
            }
            guard !changed.isEmpty else { return }
            try mark(added: added, removed: removed)
            pending = pieces().filter { changed.contains($0[0]) }
        }
    }

    // MARK: - Flattening

    private mutating func flatten(_ pieces: [[Int]], failed: inout [[Int]]) throws {
        let single = pieces.filter { level[$0[0]] == .single }, rest = pieces.filter { level[$0[0]] != .single }
        // A face on its own cannot fold. Seen from the side it faces most, it also never fails.
        if !single.isEmpty { mesh = try mesh.uvProjectBox(faceIDs: ids(single), scale: 1).get().mesh }
        if !rest.isEmpty { try solve(rest[...], failed: &failed) }
    }

    /// One piece that cannot be solved fails the whole call, so the halves are tried until it stands alone.
    private mutating func solve(_ pieces: ArraySlice<[Int]>, failed: inout [[Int]]) throws {
        try Task.checkCancellation()
        if case .success(let flat) = mesh.uvUnwrapLSCM(faceIDs: ids(pieces)) { mesh = flat.mesh; return }
        guard pieces.count > 1 else { failed += pieces; return }
        let middle = pieces.startIndex + pieces.count / 2
        try solve(pieces[..<middle], failed: &failed)
        try solve(pieces[middle...], failed: &failed)
    }

    private func ids(_ pieces: some Sequence<[Int]>) -> [UInt64] { pieces.flatMap { $0.map { faces[$0].id } } }

    /// Faces that lie on others, and faces of a noticeable size that were squeezed to nothing.
    private func folded() throws -> Set<Int> {
        let report = try mesh.uvAnalyze().get(), noticeable = areas.reduce(0, +) * 1e-6
        return Set(report.overlappingFaces.compactMap { indexOfFace[$0] })
            .union(report.collapsedFaces.compactMap { indexOfFace[$0] }.filter { areas[$0] > noticeable })
    }

    /// The first face of each piece that lies flat but badly out of shape, such as a tall cone pressed into a disk.
    /// Only pieces that have not been parted yet count, because small patches gain nothing from more cuts.
    private func strained(_ pieces: [[Int]]) -> Set<Int> {
        let uv = withExtendedLifetime(mesh) { mesh.corners.map { SIMD2(Double($0.uv.x), Double($0.uv.y)) } }
        var found = Set<Int>()
        for piece in pieces where piece.count > 1 && level[piece[0]].rawValue < Level.sides.rawValue {
            var strain = 0.0, area = 0.0, flat = 0.0
            for f in piece {
                let ring = ring(of: f), a = ring.lowerBound
                for b in ring.dropFirst().dropLast() {
                    let e1 = points[point[b]] - points[point[a]], e2 = points[point[b + 1]] - points[point[a]]
                    let u1 = uv[b] - uv[a], u2 = uv[b + 1] - uv[a], twice = u1.x * u2.y - u1.y * u2.x, size = simd_length(simd_cross(e1, e2)) / 2
                    guard abs(twice) > 1e-16 else { continue }
                    // How far a step of one across the map leads on the surface, squared and averaged over both directions.
                    let across = (e1 * u2.y - e2 * u1.y) / twice, down = (e2 * u1.x - e1 * u2.x) / twice
                    strain += size * (simd_length_squared(across) + simd_length_squared(down)) / 2
                    area += size
                    flat += abs(twice) / 2
                }
            }
            // One for a piece that keeps its shape. Twice that is a square drawn about four times as long as wide.
            if area > 0, strain * flat / (area * area) > 4 { found.insert(piece[0]) }
        }
        return found
    }

    private mutating func mark(added: Set<UInt64>, removed: Set<UInt64>) throws {
        let removed = removed.subtracting(added)
        if !added.isEmpty { mesh = try mesh.setEdgeFlags(edgeIDs: added.sorted(), setFlags: Self.seamFlag, clearFlags: 0).get().mesh }
        if !removed.isEmpty { mesh = try mesh.setEdgeFlags(edgeIDs: removed.sorted(), setFlags: 0, clearFlags: Self.seamFlag).get().mesh }
        seams.formUnion(added)
        seams.subtract(removed)
        cuts.formUnion(added)
        cuts.subtract(removed)
    }

    // MARK: - Pieces

    private func ring(of face: Int) -> Range<Int> {
        Int(faces[face].cornerStart)..<Int(faces[face].cornerStart + faces[face].cornerCount)
    }

    /// The face across an edge that has no cut.
    private func neighbor(_ corner: Int) -> Int? {
        twin[corner] >= 0 && !seams.contains(corners[corner].edgeID) ? faceOfCorner[twin[corner]] : nil
    }

    /// Faces that hang together without crossing a cut.
    private func pieces() -> [[Int]] {
        var seen = [Bool](repeating: false, count: faces.count), all = [[Int]]()
        for start in faces.indices where !seen[start] {
            var piece = [start], at = 0
            seen[start] = true
            while at < piece.count {
                for corner in ring(of: piece[at]) {
                    if let other = neighbor(corner), !seen[other] { seen[other] = true; piece.append(other) }
                }
                at += 1
            }
            all.append(piece)
        }
        return all
    }

    /// Chooses the next cuts for a piece that folded, or nil when it is a single face already.
    private func part(_ piece: [Int], added: inout Set<UInt64>, removed: inout Set<UInt64>) -> Level? {
        guard piece.count > 1 else { return level[piece[0]] == .single ? nil : .single }
        let now = level[piece[0]]
        if now == .whole, let path = opening(piece) {
            added.formUnion(path)
            return .opened
        }
        for f in piece { for c in ring(of: f) where cuts.contains(corners[c].edgeID) && now == .opened { removed.insert(corners[c].edgeID) } }
        for next in [Level.sides, .patches, .flat, .single] where next.rawValue > now.rawValue {
            let group: [Int: Int]
            switch next {
            case .sides: group = Dictionary(uniqueKeysWithValues: piece.map { ($0, side(normals[$0])) })
            case .patches: group = patches(piece, spread: 30)
            case .flat: group = patches(piece, spread: 12)
            default: group = Dictionary(uniqueKeysWithValues: piece.map { ($0, $0) })
            }
            var lines = Set<UInt64>()
            for f in piece {
                for c in ring(of: f) where twin[c] >= 0 && group[f] != group[faceOfCorner[twin[c]], default: group[f]!] { lines.insert(corners[c].edgeID) }
            }
            if lines.contains(where: { !seams.contains($0) }) {
                added.formUnion(lines.subtracting(seams).union(lines.intersection(removed)))
                return next
            }
        }
        return .single
    }

    /// The side of a box a direction belongs to. Directions right between two sides always go to the same one.
    private func side(_ normal: SIMD3<Double>) -> Int {
        let size = simd_abs(normal)
        let axis = size.y >= max(size.x, size.z) - 1e-4 ? 1 : size.x >= size.z - 1e-4 ? 0 : 2
        return axis * 2 + (normal[axis] < 0 ? 1 : 0)
    }

    /// Patches whose faces all look within `spread` degrees of the way their first face looks.
    private func patches(_ piece: [Int], spread: Double) -> [Int: Int] {
        let limit = cos(spread * .pi / 180)
        var patch = [Int: Int]()
        for start in piece where patch[start] == nil {
            var queue = [start], at = 0
            patch[start] = start
            while at < queue.count {
                for corner in ring(of: queue[at]) {
                    if let other = neighbor(corner), patch[other] == nil, simd_dot(normals[other], normals[start]) >= limit {
                        patch[other] = start
                        queue.append(other)
                    }
                }
                at += 1
            }
        }
        return patch
    }

    // MARK: - Opening a band

    /// The shortest cuts that join all borders of a piece into one, so that a pipe or a ring can be rolled out.
    /// Nil when the piece has at most one border: another cut of this kind would not help it.
    private func opening(_ piece: [Int]) -> Set<UInt64>? {
        var border = Set<Int>(), start = [Int: [Int]]()
        for f in piece {
            for c in ring(of: f) where neighbor(c) == nil {
                border.insert(c)
                start[point[c], default: []].append(c)
            }
        }
        // Loops of border edges. Borders that touch in a point count as one, since no cut is missing there.
        var loops = [Set<Int>](), left = border
        while let first = left.min() {
            var loop = Set<Int>(), queue = [first]
            while let c = queue.popLast() {
                guard left.remove(c) != nil else { continue }
                loop.formUnion([point[c], point[next[c]]])
                queue += (start[point[next[c]]] ?? []).filter(left.contains)
            }
            if let same = loops.firstIndex(where: { !$0.isDisjoint(with: loop) }) { loops[same].formUnion(loop) } else { loops.append(loop) }
        }
        guard loops.count > 1 else { return nil }

        var ways = [Int: [(to: Int, edge: UInt64, length: Double)]]()
        let depths = piece.flatMap { ring(of: $0).map { points[point[$0]].z } }
        let near = depths.max() ?? 0, reach = max(1e-12, near - (depths.min() ?? 0))
        for f in piece {
            for c in ring(of: f) where neighbor(c) != nil && c < twin[c] {
                let a = point[c], b = point[next[c]]
                // Among equal ways, the one at the back wins, where a cut shows least.
                let front = ((points[a].z + points[b].z) / 2 - near) / reach + 1
                let length = simd_distance(points[a], points[b]) * (1 + 0.01 * front) + 1e-12
                ways[a, default: []].append((b, corners[c].edgeID, length))
                ways[b, default: []].append((a, corners[c].edgeID, length))
            }
        }
        var joined = loops.removeFirst(), cut = Set<UInt64>()
        while !loops.isEmpty {
            var distance = [Int: Double](), from = [Int: (Int, UInt64)](), done = Set<Int>(), heap = Heap(), end: Int?
            let goals = loops.reduce(into: Set<Int>()) { $0.formUnion($1) }
            for p in joined.sorted() { distance[p] = 0; heap.push(p, 0) }
            while let (p, d) = heap.pop() {
                guard done.insert(p).inserted else { continue }
                if goals.contains(p) { end = p; break }
                for way in ways[p] ?? [] where d + way.length < distance[way.to] ?? .infinity {
                    distance[way.to] = d + way.length
                    from[way.to] = (p, way.edge)
                    heap.push(way.to, d + way.length)
                }
            }
            guard var p = end else { return cut.isEmpty ? nil : cut }
            let found = loops.firstIndex { $0.contains(p) }!
            joined.formUnion(loops.remove(at: found))
            while let (before, edge) = from[p] { cut.insert(edge); joined.insert(p); p = before }
        }
        return cut
    }

    /// The nearest point first.
    private struct Heap {
        private var items = [(Int, Double)]()
        mutating func push(_ point: Int, _ distance: Double) {
            items.append((point, distance))
            var i = items.count - 1
            while i > 0, items[i].1 < items[(i - 1) / 2].1 { items.swapAt(i, (i - 1) / 2); i = (i - 1) / 2 }
        }
        mutating func pop() -> (Int, Double)? {
            guard let first = items.first, let last = items.popLast() else { return nil }
            guard !items.isEmpty else { return first }
            items[0] = last
            var i = 0
            while true {
                var least = i
                for child in [2 * i + 1, 2 * i + 2] where child < items.count && items[child].1 < items[least].1 { least = child }
                if least == i { return first }
                items.swapAt(i, least)
                i = least
            }
        }
    }
}
