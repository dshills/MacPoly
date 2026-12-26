import Foundation
import simd

public struct WeightReport: Sendable, Equatable {
    public let unbound: Int
    public let stale: Int
    public let invalid: Int
    public let maxNormalizationError: Double
    public var isValid: Bool {
        unbound == 0 && stale == 0 && invalid == 0 && maxNormalizationError <= 1e-5
    }
}

public extension SkeletonResource {
    var lockedWeightIndices: Set<UInt16> {
        let ids = Set(rigAuthoring?.lockedJoints ?? [])
        return Set(joints.indices.compactMap { ids.contains(joints[$0].id) ? UInt16(exactly: $0) : nil })
    }
}

public extension MeshSkinBinding {
    func weightReport(mesh: MeshHandle, skeleton: SkeletonResource) -> WeightReport {
        var unbound = 0
        var invalid = 0
        var maxError = 0.0
        let count = skeleton.joints.count
        for vertex in mesh.vertices {
            guard let inf = vertexWeights[vertex.id] else { unbound += 1; continue }
            var sum = 0.0
            var valid = skeletonID == skeleton.id
            for i in inf.slots {
                let weight = Double(inf.share(i))
                valid = valid && (0...1).contains(weight) && (weight == 0 || Int(inf.joint(i)) < count)
                sum += weight
            }
            if !valid { invalid += 1 }
            maxError = max(maxError, sum.isFinite ? abs(1 - sum) : .infinity)
        }
        return WeightReport(unbound: unbound, stale: vertexWeights.count - (mesh.vertexCount - unbound),
                            invalid: invalid, maxNormalizationError: maxError)
    }

    /// Remove obsolete vertex references and redistribute only unlocked weights.
    /// Missing weights are diagnosed rather than silently attached to joint zero.
    func normalized(mesh: MeshHandle, skeleton: SkeletonResource) throws -> Self {
        guard skeletonID == skeleton.id else { throw PolyCoreError.invalidOperation("Mismatched skeleton.") }
        var updated = self
        updated.vertexWeights.removeAll(keepingCapacity: true)
        let locks = skeleton.lockedWeightIndices
        for v in mesh.vertices {
            guard let original = vertexWeights[v.id] else {
                throw PolyCoreError.invalidOperation("Unbound vertex \(v.id). Generate or transfer weights first.")
            }
            let scores = try original.scores(jointCount: skeleton.joints.count)
            updated.vertexWeights[v.id] = try Self.pack(scores, original: original, locked: locks)
        }
        return updated
    }

    /// Barycentric nearest-surface transfer between objects bound to the same armature.
    /// A distance miss or invalid influence cancels the entire transfer.
    func transferringWeights(from source: Self, sourceMesh: MeshHandle, sourceWorld: simd_double4x4,
                             to mesh: MeshHandle, world: simd_double4x4, skeleton: SkeletonResource,
                             maxDistance: Double = 0) throws -> Self {
        guard source.skeletonID == skeletonID, skeleton.id == skeletonID,
              maxDistance.isFinite, maxDistance >= 0, world.isFinite, sourceWorld.isFinite,
              source.weightReport(mesh: sourceMesh, skeleton: skeleton).isValid else {
            throw PolyCoreError.invalidOperation("Transfer requires valid normalized source weights on the same armature.")
        }
        let index = try sourceMesh.makeSurfaceIndex(targetToSource: sourceWorld).get()
        let cornerToVertex = Dictionary(uniqueKeysWithValues: sourceMesh.corners.map { ($0.id, $0.vertexID) })
        let locks = skeleton.lockedWeightIndices
        var updated = self
        updated.vertexWeights.removeAll(keepingCapacity: true)
        for v in mesh.vertices {
            let p = world * SIMD4<Double>(v.position.x, v.position.y, v.position.z, 1)
            guard let hit = index.nearest(to: [p.x,p.y,p.z], maxDistance: maxDistance) else {
                throw PolyCoreError.invalidOperation("No source within the transfer radius for vertex \(v.id).")
            }
            var scores = [UInt16: Float](), room = 4
            for k in 0..<3 {
                guard let id = cornerToVertex[hit.cornerIDs[k]], let inf = source.vertexWeights[id] else {
                    throw PolyCoreError.invalidOperation("Missing weight at the source surface.")
                }
                if inf.usesMore { room = VertexSkinInfluence.most }
                for j in inf.slots where inf.share(j) > 0 {
                    scores[inf.joint(j),default: 0] += inf.share(j) * Float(max(0,hit.barycentric[k]))
                }
            }
            updated.vertexWeights[v.id] = try Self.pack(scores, original: vertexWeights[v.id], locked: locks, room: room)
        }
        guard updated.weightReport(mesh: mesh, skeleton: skeleton).isValid else {
            throw PolyCoreError.invalidOperation("Transfer would produce invalid weights.")
        }
        return updated
    }

    /// Reserve locked influences first, then choose strongest candidates deterministically.
    /// A point keeps up to four bones, or up to eight when it had more than four or `room` allows them.
    internal static func pack(_ scores: [UInt16: Float], original: VertexSkinInfluence?, locked: Set<UInt16>,
                              painted: UInt16? = nil, requested: Float = 0, room: Int = 4) throws -> VertexSkinInfluence {
        let limit = original?.usesMore == true ? VertexSkinInfluence.most : room
        let current = try original?.scores(jointCount: 65536) ?? [:]
        var fixed = current.filter { locked.contains($0.key) && $0.value > 0 }.sorted { $0.key < $1.key }
        var available = 1 - fixed.reduce(Float(0)) { $0 + $1.value }
        guard available >= -1e-6 else { throw PolyCoreError.invalidOperation("Locked weights exceed one.") }
        if let painted, available > 1e-6, !locked.contains(painted), requested > 0, fixed.count < limit {
            let amount = fixed.count == limit - 1 ? available : min(requested, available)
            fixed.append((painted, amount))
            available -= amount
        }
        let free = scores.filter { !locked.contains($0.key) && $0.key != painted && $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(max(0, limit - fixed.count))
        if available > 1e-6 {
            let sum = free.reduce(Float(0)) { $0 + $1.value }
            guard sum.isFinite, sum > 0 else { throw PolyCoreError.invalidOperation("No unlocked influence can take the remaining weight.") }
            for pair in free { fixed.append((pair.key, available * pair.value / sum)) }
        }
        if fixed.count > 4 {
            var joints = SIMD8<UInt16>.zero, values = SIMD8<Float>.zero
            for (i,pair) in fixed.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }).enumerated() { joints[i] = pair.key; values[i] = pair.value }
            return VertexSkinInfluence(exactly: joints, weights: values)
        }
        var inf = VertexSkinInfluence()
        inf.weights = .zero
        for (i,pair) in fixed.enumerated() {
            inf.jointIndices[i] = pair.key
            inf.weights[i] = pair.value
        }
        return inf
    }
}

extension VertexSkinInfluence {
    func scores(jointCount: Int) throws -> [UInt16: Float] {
        var result = [UInt16:Float]()
        for i in slots where share(i) != 0 {
            guard share(i).isFinite, share(i) >= 0, Int(joint(i)) < jointCount else {
                throw PolyCoreError.invalidOperation("Invalid skin weight or joint index.")
            }
            result[joint(i),default: 0] += share(i)
        }
        return result
    }
}
