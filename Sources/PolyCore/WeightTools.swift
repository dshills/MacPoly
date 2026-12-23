import Foundation
import simd

public enum WeightMirrorSide: String, Sendable, Codable, CaseIterable {
    /// Copies the weights on the +X side to the -X side.
    case positiveToNegative
    case negativeToPositive
}

/// One change to the weights of a mesh, or of its selected vertices.
public enum WeightTool: Sendable, Hashable {
    /// Moves each weight toward the average of its neighbors.
    case smooth(strength: Double, repeats: Int)
    /// Moves each weight away from the average of its neighbors.
    case sharpen(strength: Double, repeats: Int)
    /// Keeps the strongest bones.
    case limit(bones: Int)
    /// Removes bones below this weight.
    case clean(below: Double)
    case mirror(WeightMirrorSide)
    /// The bone's weight runs from full at `start` to none at `end`, in world space.
    case gradient(bone: JointID, start: SIMD3<Double>, end: SIMD3<Double>, radial: Bool)

    public var title: String {
        switch self {
        case .smooth: return "Smooth Weights"
        case .sharpen: return "Sharpen Weights"
        case .limit: return "Limit Bones per Vertex"
        case .clean: return "Clean Weights"
        case .mirror: return "Mirror Weights"
        case .gradient: return "Weight Gradient"
        }
    }
}

public struct WeightToolResult: Sendable {
    public let binding: MeshSkinBinding
    public let changedVertices: Int
    /// Vertices the tool had to leave alone, for example without a mirrored counterpart.
    public let skippedVertexIDs: [UInt64]
    /// Bones without a counterpart on the other side.
    public let unpairedBones: [String]
}

public extension SkeletonResource {
    /// The bone name for the other side, or nil when the name has no side.
    static func oppositeSideName(_ value: String) -> String? {
        for (a, b) in [(".L", ".R"), ("_L", "_R"), ("-L", "-R"), (".l", ".r"), ("_l", "_r"), ("-l", "-r"), (" L", " R"),
                       ("Left", "Right"), ("left", "right"), ("LEFT", "RIGHT")] {
            for (from, to) in [(a, b), (b, a)] {
                if value.hasSuffix(from), value.count > from.count { return String(value.dropLast(from.count)) + to }
                // Blender numbers copies after the side, as in “Hand.L.001”.
                let parts = value.split(separator: ".", omittingEmptySubsequences: false)
                if parts.count > 1, let number = parts.last, number.count == 3, number.allSatisfy(\.isNumber) {
                    let base = value.dropLast(4)
                    if base.hasSuffix(from), base.count > from.count { return String(base.dropLast(from.count)) + to + "." + number }
                }
            }
        }
        for (a, b) in [("L_", "R_"), ("L.", "R."), ("l_", "r_"), ("l.", "r.")] {
            if value.hasPrefix(a) { return b + value.dropFirst(a.count) }
            if value.hasPrefix(b) { return a + value.dropFirst(b.count) }
        }
        for (a, b) in [("Left", "Right"), ("left", "right"), ("LEFT", "RIGHT")] {
            if let range = value.range(of: a) { return value.replacingCharacters(in: range, with: b) }
            if let range = value.range(of: b) { return value.replacingCharacters(in: range, with: a) }
        }
        return nil
    }

    /// The bone on the other side of each bone. Names decide first, then the
    /// place at rest. Bones on the center line are their own counterpart, also
    /// when their name happens to end like a side.
    func mirroredBones() -> [JointID: JointID] {
        let byName = Dictionary(grouping: joints, by: \.name)
        let bones = HeatWeights.segments(of: self)
        let reach = max(1e-6, BoundingBox3d(points: bones.flatMap { [$0.head, $0.tail] }).diagonal) * 0.01
        func flip(_ p: SIMD3<Double>) -> SIMD3<Double> { [-p.x, p.y, p.z] }
        func gap(_ a: HeatWeights.Bone, _ b: HeatWeights.Bone) -> Double {
            max(simd_distance(flip(a.head), b.head), simd_distance(flip(a.tail), b.tail))
        }
        let worlds = restWorldMatrices()
        /// Children can end a center bone off center. Its own axis still tells where it belongs.
        func isCentered(_ i: Int) -> Bool {
            guard simd_distance(flip(bones[i].head), bones[i].head) <= reach else { return false }
            if gap(bones[i], bones[i]) <= reach { return true }
            guard let m = worlds[joints[i].id], let axis = SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z).normalized() else { return false }
            return Self.oppositeSideName(joints[i].name) == nil && abs(axis.x) < 0.01
        }
        var result = [JointID: JointID]()
        for (i, bone) in joints.enumerated() {
            if isCentered(i) { result[bone.id] = bone.id; continue }
            if let name = Self.oppositeSideName(bone.name), let match = byName[name], match.count == 1 {
                result[bone.id] = match[0].id
                continue
            }
            if let near = bones.filter({ $0.index != i }).min(by: { gap(bones[i], $0) < gap(bones[i], $1) }), gap(bones[i], near) <= reach {
                result[bone.id] = joints[near.index].id
            }
        }
        // A pair has to agree from both ends.
        return result.filter { result[$0.value] == $0.key }
    }

    /// Which way “left to right” points in this armature, from the bones named for the left side.
    var leftSide: WeightMirrorSide {
        let worlds = restWorldMatrices()
        var total = 0.0
        for bone in joints {
            guard let other = Self.oppositeSideName(bone.name) else { continue }
            // Swapping right for left changes the letter from r to l, so the left name sorts first.
            total += (bone.name < other ? 1 : -1) * (worlds[bone.id]?.columns.3.x ?? 0)
        }
        return total < 0 ? .negativeToPositive : .positiveToNegative
    }
}

public extension MeshSkinBinding {
    /// Applies a tool to all vertices, or only to `vertexIDs`. Locked bones keep their weights.
    func applying(_ tool: WeightTool, mesh: MeshHandle, world: simd_double4x4, skeleton: SkeletonResource,
                  vertexIDs: Set<UInt64>? = nil, work: WeightWork? = nil) throws -> WeightToolResult {
        guard skeletonID == skeleton.id else { throw PolyCoreError.invalidOperation("The mesh is bound to another armature.") }
        func check() throws { if work?.isCancelled == true || Task.isCancelled { throw CancellationError() } }
        try check()
        let count = skeleton.joints.count, locks = skeleton.lockedWeightIndices
        var next = self, changed = Set<UInt64>(), skipped = [UInt64](), unpaired = [String]()
        func includes(_ id: UInt64) -> Bool { vertexIDs?.contains(id) ?? true }
        func store(_ value: VertexSkinInfluence, _ id: UInt64) {
            if next.vertexWeights[id] != value { next.vertexWeights[id] = value; changed.insert(id) }
        }
        func result() throws -> WeightToolResult {
            try check()
            return WeightToolResult(binding: next, changedVertices: changed.count, skippedVertexIDs: skipped, unpairedBones: unpaired)
        }

        switch tool {
        case .smooth(let strength, let repeats), .sharpen(let strength, let repeats):
            guard (0...1).contains(strength), (1...200).contains(repeats) else {
                throw PolyCoreError.invalidOperation("Use a strength from 0 to 1 and 1 to 200 repeats.")
            }
            var sharpens = false
            if case .sharpen = tool { sharpens = true }
            let graph = try WeightGraph(mesh: mesh, world: world)
            var nodes = [VertexSkinInfluence?](repeating: nil, count: graph.nodeCount)
            var chosen = [Bool](repeating: false, count: graph.nodeCount)
            for (i, id) in graph.ids.enumerated() {
                let node = Int(graph.nodeOfVertex[i])
                if nodes[node] == nil { nodes[node] = vertexWeights[id] }
                if includes(id) { chosen[node] = true }
            }
            for _ in 0..<repeats {
                let prior = nodes
                for i in nodes.indices where chosen[i] {
                    if i & 4095 == 0 { try check() }
                    guard let old = prior[i] else { continue }
                    nodes[i] = old.blended(with: graph.adjacent(i).lazy.compactMap { prior[Int($0)] },
                                           share: Float(sharpens ? -strength : strength), locked: locks)
                }
            }
            for (i, id) in graph.ids.enumerated() where includes(id) {
                if let value = nodes[Int(graph.nodeOfVertex[i])] { store(value, id) } else { skipped.append(id) }
            }
        case .limit(let bones):
            guard (1...4).contains(bones) else { throw PolyCoreError.invalidOperation("Keep 1 to 4 bones per vertex.") }
            for vertex in mesh.vertices where includes(vertex.id) {
                guard let old = vertexWeights[vertex.id], let scores = try? old.scores(jointCount: count) else { skipped.append(vertex.id); continue }
                if scores.count <= bones { continue }
                let order = scores.sorted {
                    let a = locks.contains($0.key), b = locks.contains($1.key)
                    if a != b { return a }
                    return $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key
                }
                let kept = max(bones, scores.keys.filter(locks.contains).count)
                let left = Dictionary(uniqueKeysWithValues: order.prefix(kept).map { ($0.key, $0.value) })
                // All remaining room may belong to a bone that has to go.
                if let value = try? Self.pack(left, original: old, locked: locks) { store(value, vertex.id) } else { skipped.append(vertex.id) }
            }
        case .clean(let threshold):
            guard threshold.isFinite, (0..<1).contains(threshold) else {
                throw PolyCoreError.invalidOperation("Choose a smallest weight from 0 to below 1.")
            }
            for vertex in mesh.vertices where includes(vertex.id) {
                guard let old = vertexWeights[vertex.id], var scores = try? old.scores(jointCount: count) else { skipped.append(vertex.id); continue }
                let strongest = scores.filter { !locks.contains($0.key) }.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
                scores = scores.filter { locks.contains($0.key) || $0.key == strongest || Double($0.value) >= threshold }
                if let value = try? Self.pack(scores, original: old, locked: locks) { store(value, vertex.id) } else { skipped.append(vertex.id) }
            }
        case .gradient(let bone, let start, let end, let radial):
            guard let index = skeleton.joints.firstIndex(where: { $0.id == bone }), let joint = UInt16(exactly: index) else {
                throw PolyCoreError.invalidOperation("Choose a bone for the gradient.")
            }
            guard !locks.contains(joint) else { throw PolyCoreError.invalidOperation("Unlock “\(skeleton.joints[index].name)” before changing its weights.") }
            let axis = end - start, length = axis.length
            guard start.isFinite, end.isFinite, length > 1e-9 else { throw PolyCoreError.invalidOperation("Drag a longer line for the gradient.") }
            for vertex in mesh.vertices where includes(vertex.id) {
                let p = world.transformPoint(SIMD3(pgVec3d: vertex.position))
                let t = radial ? simd_distance(p, start) / length : simd_dot(p - start, axis) / (length * length)
                guard let value = painted(vertex.id, joint: joint, to: Float(1 - min(1, max(0, t))), jointCount: count, locked: locks) else {
                    skipped.append(vertex.id)
                    continue
                }
                store(value, vertex.id)
            }
        case .mirror(let side):
            let pairs = skeleton.mirroredBones()
            let lookup = Dictionary(uniqueKeysWithValues: skeleton.joints.enumerated().map { ($1.id, UInt16($0)) })
            let opposite = skeleton.joints.map { pairs[$0.id].flatMap { lookup[$0] } }
            unpaired = zip(skeleton.joints, opposite).compactMap { $1 == nil ? $0.name : nil }
            let index = try mesh.makeSurfaceIndex(targetToSource: world).get()
            let vertexOfCorner = Dictionary(uniqueKeysWithValues: mesh.corners.map { ($0.id, $0.vertexID) })
            let size = BoundingBox3d(points: mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }).diagonal
            let center = size * 1e-5, reach = size * 0.05, sign: Double = side == .positiveToNegative ? 1 : -1
            for (n, vertex) in mesh.vertices.enumerated() where includes(vertex.id) {
                if n & 1023 == 0 { try check() }
                let p = world.transformPoint(SIMD3(pgVec3d: vertex.position))
                // The source half stays as painted. The seam takes the average of both halves.
                if p.x * sign > center { continue }
                guard let hit = index.nearest(to: [-p.x, p.y, p.z], maxDistance: reach) else { skipped.append(vertex.id); continue }
                var scores = [UInt16: Float](), lost = false
                for k in 0..<3 where hit.barycentric[k] > 1e-9 {
                    guard let id = vertexOfCorner[hit.cornerIDs[k]], let old = try? vertexWeights[id]?.scores(jointCount: count) else { lost = true; break }
                    for (joint, value) in old {
                        guard let other = opposite[Int(joint)] else { lost = true; continue }
                        scores[other, default: 0] += value * Float(hit.barycentric[k])
                        if abs(p.x) <= center { scores[joint, default: 0] += value * Float(hit.barycentric[k]) }
                    }
                }
                if !lost, let value = try? Self.pack(scores, original: vertexWeights[vertex.id], locked: locks) { store(value, vertex.id) }
                else { skipped.append(vertex.id) }
            }
        }
        return try result()
    }

    /// One vertex with `joint` set to `value`. The other unlocked bones share the rest as before.
    internal func painted(_ id: UInt64, joint: UInt16, to value: Float, jointCount: Int, locked: Set<UInt16>) -> VertexSkinInfluence? {
        Self.painted(vertexWeights[id], joint: joint, to: value, jointCount: jointCount, locked: locked)
    }

    internal static func painted(_ old: VertexSkinInfluence?, joint: UInt16, to value: Float, jointCount: Int,
                                 locked: Set<UInt16>) -> VertexSkinInfluence? {
        var scores = (try? old?.scores(jointCount: jointCount)) ?? [:]
        if value < 1, !scores.contains(where: { $0.key != joint && !locked.contains($0.key) }) {
            // Nothing can take the rest. A bone that owns a vertex alone keeps it.
            guard old == nil, let other = (0..<jointCount).first(where: { $0 != Int(joint) && !locked.contains(UInt16($0)) }) else { return old }
            scores[UInt16(other)] = 1
        }
        return try? pack(scores, original: old, locked: locked, painted: joint, requested: value)
    }
}

extension VertexSkinInfluence {
    /// Moves toward the average of the neighbors, or away from it for a negative share.
    func blended(with others: some Sequence<VertexSkinInfluence>, share: Float, locked: Set<UInt16>) -> VertexSkinInfluence {
        guard var scores = try? scores(jointCount: 65_536) else { return self }
        var average = [UInt16: Float](), count: Float = 0
        for other in others {
            count += 1
            for k in 0..<4 where other.weights[k] > 0 { average[other.jointIndices[k], default: 0] += other.weights[k] }
        }
        guard count > 0 else { return self }
        for key in Set(scores.keys).union(average.keys) {
            let old = scores[key] ?? 0
            scores[key] = max(0, old + ((average[key] ?? 0) / count - old) * share)
        }
        return (try? MeshSkinBinding.pack(scores, original: self, locked: locked)) ?? self
    }
}
