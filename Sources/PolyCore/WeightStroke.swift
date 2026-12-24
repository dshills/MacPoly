import Foundation
import simd

/// Painting weights by dragging. It prepares the mesh once, then every dab
/// only touches the vertices under the brush. The document changes once, when
/// the finished stroke is committed.
public final class WeightStroke {
    public struct Brush: Sendable, Hashable {
        public var radius: Double
        public var strength: Double
        public var mode: WeightPaintBrushMode
        public var mirrored: Bool
        public init(radius: Double = 0.1, strength: Double = 0.5, mode: WeightPaintBrushMode = .add, mirrored: Bool = false) {
            self.radius = radius
            self.strength = strength
            self.mode = mode
            self.mirrored = mirrored
        }
    }

    public let binding: MeshSkinBinding
    public let vertexIDs: [UInt64]
    private let graph: WeightGraph
    private let grid: PointGrid
    private let mirrorGrid: PointGrid?
    private let locked: Set<UInt16>
    private let jointCount: Int
    private let rest: UInt16?
    private let opposite: [UInt16?]
    private let center: Double
    private var nodes: [VertexSkinInfluence?]
    private var touched = Set<Int32>()

    /// `posed` holds the deformed positions in object space, so the brush meets the skin where the artist sees it.
    /// `rest` places the mesh beside the bones at rest, for finding the other side, when a figure has been moved since.
    public init(binding: MeshSkinBinding, mesh: MeshHandle, world: simd_double4x4, skeleton: SkeletonResource,
                posed: [SIMD3<Double>]? = nil, rest place: simd_double4x4? = nil) throws {
        guard binding.skeletonID == skeleton.id else { throw PolyCoreError.invalidOperation("The mesh is bound to another armature.") }
        self.binding = binding
        graph = try WeightGraph(mesh: mesh, world: world, posed: posed)
        vertexIDs = graph.ids
        grid = PointGrid(graph.positions, cell: max(graph.size / 48, 1e-6))
        locked = skeleton.lockedWeightIndices
        jointCount = skeleton.joints.count
        rest = skeleton.weightRest
        let (plane, pairs) = skeleton.mirrorSides()
        center = plane
        let lookup = Dictionary(uniqueKeysWithValues: skeleton.joints.enumerated().map { ($1.id, UInt16($0)) })
        opposite = skeleton.joints.map { pairs[$0.id].flatMap { lookup[$0] } }
        var values = [VertexSkinInfluence?](repeating: nil, count: graph.nodeCount)
        for (i, id) in graph.ids.enumerated() where values[Int(graph.nodeOfVertex[i])] == nil {
            values[Int(graph.nodeOfVertex[i])] = binding.vertexWeights[id]
        }
        nodes = values
        if posed != nil || place.map({ $0 != world }) ?? false {
            let rest = try WeightGraph(mesh: mesh, world: place ?? world)
            restPositions = rest.positions
            mirrorGrid = PointGrid(rest.positions, cell: max(rest.size / 48, 1e-6))
        } else {
            restPositions = graph.positions
            mirrorGrid = nil
        }
    }

    private let restPositions: [SIMD3<Double>]
    private var partners = [Int32: Int32]()

    /// Nodes are shared by vertices at the same place. Overlays draw nodes.
    public var nodeCount: Int { graph.nodeCount }
    public var nodePositions: [SIMD3<Double>] { graph.positions }
    public var nodeTriangles: [SIMD3<Int32>] { graph.triangles }
    public var hasChanges: Bool { !touched.isEmpty }

    public func isLocked(_ joint: Int) -> Bool { UInt16(exactly: joint).map(locked.contains) ?? true }
    public func hasOpposite(_ joint: Int) -> Bool { opposite.indices.contains(joint) && opposite[joint] != nil }

    public func weight(node: Int, joint: Int) -> Float {
        guard let value = nodes[node] else { return 0 }
        var total: Float = 0
        for k in 0..<4 where Int(value.jointIndices[k]) == joint { total += value.weights[k] }
        return min(1, total)
    }

    /// Paints once and returns the nodes that changed, or nothing when the bone is locked.
    @discardableResult
    public func dab(at center: SIMD3<Double>, joint: Int, brush: Brush) -> [Int] {
        guard (0..<jointCount).contains(joint), !isLocked(joint), center.isFinite, brush.radius.isFinite, brush.radius > 0 else { return [] }
        var hits = [(node: Int, share: Float)]()
        grid.within(brush.radius, of: center) { node, distance in
            let u = distance / brush.radius
            let share = Float(min(1, max(0, brush.strength)) * (1 - u * u * (3 - 2 * u)))
            if share > 1e-6 { hits.append((node, share)) }
        }
        var changed = paint(hits, joint: UInt16(joint), brush: brush)
        if brush.mirrored, let other = opposite[joint], !locked.contains(other) {
            let own = Set(hits.map(\.node))
            // A vertex near the center line can lie under both halves of a center bone's brush. Paint it once.
            let mirrored = hits.compactMap { hit in partner(of: hit.node).flatMap { other == UInt16(joint) && own.contains($0) ? nil : (node: $0, share: hit.share) } }
            var seen = Set<Int>()
            changed += paint(mirrored.filter { seen.insert($0.node).inserted }, joint: other, brush: brush)
        }
        return changed
    }

    private func paint(_ hits: [(node: Int, share: Float)], joint: UInt16, brush: Brush) -> [Int] {
        var next = [(Int, VertexSkinInfluence)]()
        next.reserveCapacity(hits.count)
        for hit in hits {
            let old = weight(node: hit.node, joint: Int(joint))
            let wanted: Float
            switch brush.mode {
            case .add: wanted = min(1, old + hit.share)
            case .subtract: wanted = max(0, old - hit.share)
            case .set:
                // The falloff decides how much, the strength which value.
                let strength = Float(min(1, max(1e-6, brush.strength)))
                wanted = old + (strength - old) * hit.share / strength
            case .smooth:
                var sum: Float = 0, count: Float = 0
                for other in graph.adjacent(hit.node) { sum += weight(node: Int(other), joint: Int(joint)); count += 1 }
                guard count > 0 else { continue }
                wanted = old + (sum / count - old) * hit.share
            }
            guard let value = MeshSkinBinding.painted(nodes[hit.node], joint: joint, to: wanted, jointCount: jointCount, locked: locked, rest: rest),
                  value != nodes[hit.node] else { continue }
            next.append((hit.node, value))
        }
        for (node, value) in next {
            nodes[node] = value
            touched.insert(Int32(node))
        }
        return next.map(\.0)
    }

    private func partner(of node: Int) -> Int? {
        if let known = partners[Int32(node)] { return known < 0 ? nil : Int(known) }
        let p = restPositions[node]
        let found = (mirrorGrid ?? grid).nearest(to: [2 * center - p.x, p.y, p.z], limit: graph.size * 0.02)
        partners[Int32(node)] = found.map(Int32.init) ?? -1
        return found
    }

    /// The binding with everything painted so far.
    public func finished() -> MeshSkinBinding {
        var result = binding
        for (i, id) in graph.ids.enumerated() where touched.contains(graph.nodeOfVertex[i]) {
            result.vertexWeights[id] = nodes[Int(graph.nodeOfVertex[i])]
        }
        return result
    }
}
