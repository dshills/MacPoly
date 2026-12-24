import Foundation
import PolyGeometry
import simd

/// The part of a mesh where a shape key works. The key follows the weights of a vertex group, so soft edges stay soft.
/// The key itself keeps its whole shape, so the area can change or go away at any time.
public struct ShapeKeyArea: Sendable, Hashable, Codable {
    public var group: VertexGroupID
    /// Everywhere but in the group.
    public var inverted: Bool

    public init(_ group: VertexGroupID, inverted: Bool = false) {
        self.group = group
        self.inverted = inverted
    }
}

/// Where a shape key should work from now on.
public enum ShapeKeyLimit: Sendable {
    case everywhere
    case group(VertexGroupID, inverted: Bool = false)
    /// Makes a vertex group named after the key. `fade` is the width of the soft edge around the points, in the object's
    /// own units. Nil chooses one that fits, and 0 leaves the edge hard. No points makes an empty area to paint.
    case points([UInt64: Float], fade: Double? = nil, inverted: Bool = false)
}

public extension MeshObjectData {
    /// The shape keys as they show, with their areas worked into the offsets. Everything that bends or writes the mesh reads these.
    /// `whole` names a key that is being shaped and shows in full.
    func shownShapeKeys(whole: ShapeKeyID? = nil) -> [ShapeKey] {
        guard shapeKeys.contains(where: { $0.area != nil }) else { return shapeKeys }
        var known = [VertexGroupID: [UInt64: Float]]()
        return shapeKeys.map { key in
            guard let area = key.area else { return key }
            var key = key
            key.area = nil
            guard key.id != whole, let group = vertexGroups.first(where: { $0.id == area.group }) else { return key }
            let weights = known[area.group] ?? group.weights.dictionary
            known[area.group] = weights
            key.vertexDeltas = Self.limit(key.vertexDeltas, weights, area.inverted)
            return key
        }
    }

    private static func limit(_ deltas: [UInt64: SIMD3<Double>], _ weights: [UInt64: Float], _ inverted: Bool) -> [UInt64: SIMD3<Double>] {
        var result = [UInt64: SIMD3<Double>](minimumCapacity: inverted ? deltas.count : min(deltas.count, weights.count))
        for (id, delta) in deltas {
            let inside = Double(weights[id] ?? 0), share = inverted ? 1 - inside : inside
            if share > 0 { result[id] = share == 1 ? delta : delta * share }
        }
        return result
    }

    /// Changes whenever painting changes what a key shows. The keys themselves only name their group.
    var shapeAreaDigests: [String] {
        shapeKeys.compactMap { key in key.area.map { area in vertexGroups.first { $0.id == area.group }?.weights.digest ?? "" } }
    }

    func validateShapeAreas() throws {
        let known = Set(vertexGroups.map(\.id))
        if let key = shapeKeys.first(where: { key in key.area.map { !known.contains($0.group) } ?? false }) {
            throw PolyCoreError.invalidOperation("‘\(key.name)’ is limited to a vertex group that this object does not have. Choose another area for it first.")
        }
    }

    /// The keys without this group. They work everywhere again. Nil when no key uses it.
    func shapeKeys(leaving group: VertexGroupID) -> [ShapeKey]? {
        guard shapeKeys.contains(where: { $0.area?.group == group }) else { return nil }
        return shapeKeys.map { key in
            var key = key
            if key.area?.group == group { key.area = nil }
            return key
        }
    }
}

public extension VertexWeights {
    /// The same area with an edge that fades out over `width`, measured along the edges of the mesh. What it covers in full stays full.
    func softened(by width: Double, on mesh: MeshHandle) -> VertexWeights {
        guard width.isFinite, width > 0, !isEmpty else { return self }
        // The fade is a smooth step of the distance. Weights that are there already take the place on it that they would have.
        let start = dictionary.mapValues { 0.5 - sin(asin(1 - 2 * Double($0)) / 3) }
        let spread = Self.spread(start, over: Self.neighbors(on: mesh)) { $0 - $1 / width }
        return VertexWeights(spread.mapValues { t in let t = min(1, max(0, t)); return Float(t * t * (3 - 2 * t)) }.merging(dictionary, uniquingKeysWith: max))
    }

    /// A width for a soft edge that suits this area: a share of its size, and never less than the next points around it.
    func fittingFade(on mesh: MeshHandle) -> Double {
        var places = [UInt64: SIMD3<Double>](minimumCapacity: mesh.vertexCount)
        for vertex in mesh.vertices { places[vertex.id] = SIMD3(pgVec3d: vertex.position) }
        let inside = Set(ids)
        let box = BoundingBox3d(points: ids.compactMap { places[$0] })
        var total = 0.0, count = 0.0
        for edge in mesh.edges where inside.contains(edge.v0) != inside.contains(edge.v1) {
            guard let a = places[edge.v0], let b = places[edge.v1] else { continue }
            total += simd_distance(a, b); count += 1
        }
        let size = box.isValid ? simd_length(box.max - box.min) : 0
        return max(size * 0.15, count > 0 ? total / count * 1.75 : 0)
    }

    /// One step softer than now. Pressed again, the edge gets wider again.
    func softer(on mesh: MeshHandle) -> VertexWeights {
        let inside = dictionary, core = inside.filter { $0.value > 0.999 }
        guard !core.isEmpty else { return softened(by: fittingFade(on: mesh), on: mesh) }
        let around = Self.neighbors(on: mesh).filter { inside[$0.key] != nil }.mapValues { $0.filter { inside[$0.id] != nil } }
        let reach = -(Self.spread(core.mapValues { _ in 0 }, over: around, floor: -.infinity) { $0 - $1 }.values.min() ?? 0)
        return softened(by: max(reach * 2, VertexWeights(core).fittingFade(on: mesh)), on: mesh)
    }

    private static func neighbors(on mesh: MeshHandle) -> [UInt64: [(id: UInt64, length: Double)]] {
        var places = [UInt64: SIMD3<Double>](minimumCapacity: mesh.vertexCount)
        for vertex in mesh.vertices { places[vertex.id] = SIMD3(pgVec3d: vertex.position) }
        var result = [UInt64: [(id: UInt64, length: Double)]](minimumCapacity: mesh.vertexCount)
        for edge in mesh.edges {
            guard let a = places[edge.v0], let b = places[edge.v1] else { continue }
            let length = simd_distance(a, b)
            result[edge.v0, default: []].append((edge.v1, length))
            result[edge.v1, default: []].append((edge.v0, length))
        }
        return result
    }

    /// Carries values from point to point until no point gets a higher one.
    private static func spread(_ start: [UInt64: Double], over neighbors: [UInt64: [(id: UInt64, length: Double)]], floor: Double = 0,
                               step: (Double, Double) -> Double) -> [UInt64: Double] {
        var best = start, front = Set(start.keys)
        while !front.isEmpty {
            var next = Set<UInt64>()
            for id in front {
                guard let value = best[id] else { continue }
                for other in neighbors[id] ?? [] {
                    let reached = step(value, other.length)
                    guard reached > floor, reached > (best[other.id] ?? -.infinity) + 1e-12 else { continue }
                    best[other.id] = reached
                    next.insert(other.id)
                }
            }
            front = next
        }
        return best
    }
}
