import PolyGeometry
import simd

/// Exact values for several edges at once. A value that is nil stays as it is.
public struct MeshEdgeValues: Sendable, Equatable {
    /// How sharp the edge stays under Subdivide, from 0 to 1.
    public var crease: Double?
    /// The share of the width of a Bevel modifier that works on weighted edges, from 0 to 1.
    public var bevelWeight: Double?
    /// Length of each edge in meters in the scene.
    public var length: Double?

    public init(crease: Double? = nil, bevelWeight: Double? = nil, length: Double? = nil) {
        self.crease = crease
        self.bevelWeight = bevelWeight
        self.length = length
    }

    public static let lengthRange = 1e-6...1e6
}

/// What the selected edges have now.
public struct MeshEdgeSummary: Sendable, Equatable {
    public let count: Int
    public let creases, bevelWeights, lengths: ClosedRange<Double>

    /// The value that all of them share, or nil.
    public static func shared(_ range: ClosedRange<Double>) -> Double? {
        range.upperBound - range.lowerBound <= 1e-6 * max(1, abs(range.upperBound)) ? range.lowerBound : nil
    }
}

extension MeshHandle {
    public func settingBevelWeights(edgeIDs: [UInt64], weights: [Float]) throws -> MeshHandle {
        var made: PGMeshRef?
        guard edgeIDs.count == weights.count, pg_mesh_set_edge_bevel_weights(rawRef, edgeIDs, weights, weights.count, &made) == PG_OK, let made else {
            throw PolyCoreError.invalidOperation("Use existing editable edges and bevel weights from 0 to 1.")
        }
        return MeshHandle(takingOwnership: made)
    }

    public func edgeSummary(_ edgeIDs: Set<UInt64>, world: simd_double4x4) -> MeshEdgeSummary? {
        let chosen = edges.filter { edgeIDs.contains($0.id) }
        guard !chosen.isEmpty else { return nil }
        func range(_ value: (PGEdgeRecord) -> Double) -> ClosedRange<Double> {
            let all = chosen.map(value)
            return all.min()!...all.max()!
        }
        return MeshEdgeSummary(count: chosen.count, creases: range { Double(pg_edge_crease_weight($0.flags)) },
                               bevelWeights: range { Double(pg_edge_bevel_weight($0.flags)) },
                               lengths: range { edge in
                                   guard let a = findVertex(id: edge.v0), let b = findVertex(id: edge.v1) else { return 0 }
                                   return simd_distance(world.transformPoint(SIMD3(pgVec3d: a.position)), world.transformPoint(SIMD3(pgVec3d: b.position)))
                               })
    }

    func setting(_ values: MeshEdgeValues, edgeIDs: [UInt64], world: simd_double4x4) throws -> MeshHandle {
        for (name, weight) in [("crease", values.crease), ("bevel weight", values.bevelWeight)] {
            if let weight, !(0...1).contains(weight) { throw PolyCoreError.invalidOperation("Choose a \(name) from 0 to 1.") }
        }
        var mesh = self
        if let length = values.length {
            guard MeshEdgeValues.lengthRange.contains(length) else { throw PolyCoreError.invalidOperation("Choose a length above zero and up to 1,000,000 m.") }
            mesh = try mesh.settingLength(length, edgeIDs: edgeIDs, world: world)
        }
        if let crease = values.crease { mesh = try mesh.settingCreases(edgeIDs: edgeIDs, weights: edgeIDs.map { _ in Float(crease) }) }
        if let weight = values.bevelWeight { mesh = try mesh.settingBevelWeights(edgeIDs: edgeIDs, weights: edgeIDs.map { _ in Float(weight) }) }
        return mesh
    }

    /// Moves the ends of the edges. Each connected group keeps its center, and an
    /// open chain keeps the direction of every edge.
    private func settingLength(_ length: Double, edgeIDs: [UInt64], world: simd_double4x4) throws -> MeshHandle {
        let inverse = world.inverse
        guard inverse.isFinite else { throw PolyCoreError.invalidOperation("This object has a size of 0. Give it a size above 0 first.") }
        let records = vertices, chosen = Set(edgeIDs)
        let slot = Dictionary(uniqueKeysWithValues: records.enumerated().map { ($1.id, $0) })
        let start = records.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
        var place = start
        let links = try edges.filter { chosen.contains($0.id) }.map { edge -> (Int, Int) in
            guard let a = slot[edge.v0], let b = slot[edge.v1] else { throw PolyCoreError.invalidOperation("The selected parts are not there any more. Select them again.") }
            guard simd_distance(start[a], start[b]) > 1e-12 else { throw PolyCoreError.invalidOperation("Edge \(edge.id) has no length, so it has no direction to grow in.") }
            return (a, b)
        }
        var around: [Int: [Int]] = [:]
        for (a, b) in links { around[a, default: []].append(b); around[b, default: []].append(a) }

        var seen = Set<Int>()
        for first in around.keys.sorted() where !seen.contains(first) {
            var group = [first], tied = 0
            seen.insert(first)
            var next = 0
            while next < group.count {
                let from = group[next]
                next += 1
                for to in around[from]! {
                    tied += 1
                    guard seen.insert(to).inserted else { continue }
                    place[to] = place[from] + simd_normalize(start[to] - start[from]) * length
                    group.append(to)
                }
            }
            // Edges that close a ring share their ends, so ease every one toward its length.
            if tied / 2 >= group.count {
                let members = Set(group), ring = links.filter { members.contains($0.0) }
                let before = ring.reduce(0) { $0 + simd_distance(start[$1.0], start[$1.1]) } / Double(ring.count), scale = length / before
                let middle = group.reduce(SIMD3<Double>.zero) { $0 + start[$1] } / Double(group.count)
                for v in group { place[v] = middle + (start[v] - middle) * scale }
                let steps = min(20_000, max(200, 20_000_000 / ring.count))
                var worst = Double.infinity
                for _ in 0..<steps where worst > 1e-10 * length {
                    worst = 0
                    for (a, b) in ring {
                        let way = place[b] - place[a], now = simd_length(way)
                        guard now > 1e-12 * length else { worst = .infinity; break }
                        worst = max(worst, abs(now - length))
                        let shift = way * (0.5 * (now - length) / now)
                        place[a] += shift
                        place[b] -= shift
                    }
                }
                guard worst <= 1e-6 * length else {
                    throw PolyCoreError.invalidOperation("These edges form rings that cannot all have the same length. Select fewer edges.")
                }
            }
            let count = Double(group.count)
            let drift = group.reduce(SIMD3<Double>.zero) { $0 + (place[$1] - start[$1]) / count }
            for v in group { place[v] -= drift }
        }
        let moved = around.keys
        var positions = records.map { SIMD3<Double>(pgVec3d: $0.position) }
        for v in moved { positions[v] = inverse.transformPoint(place[v]) }
        return try rebuildingWithPositions(positions).get()
    }
}
