import Foundation
import simd

// MARK: - Rigging, Skinning, IK & Shape Keys (V1.5 / Track A)

public struct SkeletonID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

public struct JointID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

public struct ShapeKeyID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

public struct JointNode: Sendable, Hashable, Codable, Identifiable {
    public let id: JointID
    public var name: String
    public var parentJointID: JointID?
    public var restLocalTransform: Transform
    public var inverseBindMatrix: simd_double4x4
    public var boneLength: Double

    public init(
        id: JointID = JointID(),
        name: String,
        parentJointID: JointID? = nil,
        restLocalTransform: Transform = .identity,
        inverseBindMatrix: simd_double4x4 = matrix_identity_double4x4,
        boneLength: Double = 0.5
    ) {
        self.id = id
        self.name = name
        self.parentJointID = parentJointID
        self.restLocalTransform = restLocalTransform
        self.inverseBindMatrix = inverseBindMatrix
        self.boneLength = max(0.01, boneLength)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, parentJointID, restLocalTransform, inverseBindMatrix, boneLength
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(JointID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        parentJointID = try c.decodeIfPresent(JointID.self, forKey: .parentJointID)
        restLocalTransform = try c.decode(Transform.self, forKey: .restLocalTransform)
        let arr = try c.decode([Double].self, forKey: .inverseBindMatrix)
        if arr.count == 16 {
            inverseBindMatrix = simd_double4x4(columns: (
                SIMD4<Double>(arr[0], arr[1], arr[2], arr[3]),
                SIMD4<Double>(arr[4], arr[5], arr[6], arr[7]),
                SIMD4<Double>(arr[8], arr[9], arr[10], arr[11]),
                SIMD4<Double>(arr[12], arr[13], arr[14], arr[15])
            ))
        } else {
            inverseBindMatrix = matrix_identity_double4x4
        }
        boneLength = try c.decodeIfPresent(Double.self, forKey: .boneLength) ?? 0.5
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(parentJointID, forKey: .parentJointID)
        try c.encode(restLocalTransform, forKey: .restLocalTransform)
        let m = inverseBindMatrix
        let arr: [Double] = [
            m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
            m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
            m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
            m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w
        ]
        try c.encode(arr, forKey: .inverseBindMatrix)
        try c.encode(boneLength, forKey: .boneLength)
    }

    public static func == (lhs: JointNode, rhs: JointNode) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.parentJointID == rhs.parentJointID &&
        lhs.restLocalTransform == rhs.restLocalTransform &&
        lhs.boneLength == rhs.boneLength &&
        lhs.inverseBindMatrix == rhs.inverseBindMatrix
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(parentJointID)
        hasher.combine(restLocalTransform)
        hasher.combine(boneLength)
    }
}

public struct IKConstraint: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public var name: String
    public var endEffectorJointID: JointID
    /// Number of bones in the IK chain (2 = analytic 2-bone IK; >= 3 = FABRIK).
    public var chainLength: Int
    public var targetObjectID: ObjectID?
    public var targetWorldPosition: SIMD3<Double>
    public var poleTargetPosition: SIMD3<Double>?
    public var weight: Double
    public var maxIterations: Int

    public init(
        id: UUID = UUID(),
        name: String = "IK",
        endEffectorJointID: JointID,
        chainLength: Int = 2,
        targetObjectID: ObjectID? = nil,
        targetWorldPosition: SIMD3<Double> = .zero,
        poleTargetPosition: SIMD3<Double>? = nil,
        weight: Double = 1.0,
        maxIterations: Int = 12
    ) {
        self.id = id
        self.name = name
        self.endEffectorJointID = endEffectorJointID
        self.chainLength = max(1, min(32, chainLength))
        self.targetObjectID = targetObjectID
        self.targetWorldPosition = targetWorldPosition
        self.poleTargetPosition = poleTargetPosition
        self.weight = max(0.0, min(1.0, weight))
        self.maxIterations = max(1, min(64, maxIterations))
    }
}

public struct SkeletonResource: Sendable, Hashable, Codable, Identifiable {
    public let id: SkeletonID
    public var name: String
    /// Ordered parent-before-child joint hierarchy.
    public var joints: [JointNode]
    /// Current interactive pose overrides (rest pose when absent).
    public var poseOverrides: [JointID: Transform]
    public var ikConstraints: [IKConstraint]

    public init(
        id: SkeletonID = SkeletonID(),
        name: String = "Armature",
        joints: [JointNode] = [],
        poseOverrides: [JointID: Transform] = [:],
        ikConstraints: [IKConstraint] = []
    ) {
        self.id = id
        self.name = name
        self.joints = joints
        self.poseOverrides = poseOverrides
        self.ikConstraints = ikConstraints
    }

    /// Recomputes every joint's inverseBindMatrix from its rest hierarchy.
    public mutating func recomputeInverseBindMatrices() {
        var worldByID: [JointID: simd_double4x4] = [:]
        for i in joints.indices {
            let j = joints[i]
            let parentWorld = j.parentJointID.flatMap { worldByID[$0] } ?? matrix_identity_double4x4
            let world = parentWorld * j.restLocalTransform.matrix
            worldByID[j.id] = world
            joints[i].inverseBindMatrix = simd_inverse(world)
        }
    }

    public func restWorldMatrices() -> [JointID: simd_double4x4] {
        var worldByID: [JointID: simd_double4x4] = [:]
        for j in joints {
            let parentWorld = j.parentJointID.flatMap { worldByID[$0] } ?? matrix_identity_double4x4
            worldByID[j.id] = parentWorld * j.restLocalTransform.matrix
        }
        return worldByID
    }

    /// Convenience factory for a 2-bone character arm/leg rig with rest inverse bind matrices.
    public static func makeTwoBoneRig(
        id: SkeletonID = SkeletonID(),
        name: String = "ArmRig",
        origin: SIMD3<Double> = .zero,
        upperLength: Double = 1.0,
        lowerLength: Double = 1.0
    ) -> SkeletonResource {
        let rootID = JointID()
        let midID = JointID()
        let tipID = JointID()
        let root = JointNode(
            id: rootID,
            name: "Upper",
            parentJointID: nil,
            restLocalTransform: Transform(translation: origin),
            boneLength: upperLength
        )
        let mid = JointNode(
            id: midID,
            name: "Lower",
            parentJointID: rootID,
            restLocalTransform: Transform(translation: SIMD3<Double>(0, upperLength, 0)),
            boneLength: lowerLength
        )
        let tip = JointNode(
            id: tipID,
            name: "End",
            parentJointID: midID,
            restLocalTransform: Transform(translation: SIMD3<Double>(0, lowerLength, 0)),
            boneLength: 0.25
        )
        var skel = SkeletonResource(id: id, name: name, joints: [root, mid, tip])
        skel.recomputeInverseBindMatrices()
        return skel
    }
}

public struct VertexSkinInfluence: Sendable, Hashable, Codable {
    public var jointIndices: SIMD4<UInt16>
    public var weights: SIMD4<Float>

    public init(jointIndices: SIMD4<UInt16> = .zero, weights: SIMD4<Float> = SIMD4<Float>(1, 0, 0, 0)) {
        self.jointIndices = jointIndices
        let clamped = SIMD4<Float>(
            max(0, weights.x),
            max(0, weights.y),
            max(0, weights.z),
            max(0, weights.w)
        )
        let sum = clamped.x + clamped.y + clamped.z + clamped.w
        if sum > 1e-6 {
            self.weights = clamped / sum
        } else {
            self.weights = SIMD4<Float>(1, 0, 0, 0)
        }
    }
}

public struct MeshSkinBinding: Sendable, Hashable, Codable {
    public var skeletonID: SkeletonID
    /// Normalized 4-influence skin weights keyed by persistent 64-bit vertex ID.
    public var vertexWeights: [UInt64: VertexSkinInfluence]
    /// When true, uses Dual-Quaternion Skinning; otherwise Linear Blend Skinning.
    public var useDualQuaternion: Bool

    public init(
        skeletonID: SkeletonID,
        vertexWeights: [UInt64: VertexSkinInfluence] = [:],
        useDualQuaternion: Bool = false
    ) {
        self.skeletonID = skeletonID
        self.vertexWeights = vertexWeights
        self.useDualQuaternion = useDualQuaternion
    }

    /// Computes automatic smooth distance-envelope weights binding a mesh to a skeleton.
    public static func computeAutomaticWeights(
        mesh: MeshHandle,
        meshWorldMatrix: simd_double4x4,
        skeleton: SkeletonResource,
        useDualQuaternion: Bool = false
    ) -> MeshSkinBinding {
        guard !skeleton.joints.isEmpty else {
            return MeshSkinBinding(skeletonID: skeleton.id, vertexWeights: [:], useDualQuaternion: useDualQuaternion)
        }
        let worldByID = skeleton.restWorldMatrices()
        var boneSegments: [(idx: Int, a: SIMD3<Double>, b: SIMD3<Double>)] = []
        for (idx, joint) in skeleton.joints.enumerated() {
            let mat = worldByID[joint.id] ?? matrix_identity_double4x4
            let a = SIMD3<Double>(mat.columns.3.x, mat.columns.3.y, mat.columns.3.z)
            let childPos = skeleton.joints.first(where: { $0.parentJointID == joint.id }).flatMap { child -> SIMD3<Double>? in
                let cm = worldByID[child.id] ?? matrix_identity_double4x4
                return SIMD3<Double>(cm.columns.3.x, cm.columns.3.y, cm.columns.3.z)
            }
            let b: SIMD3<Double>
            if let cp = childPos {
                b = cp
            } else {
                let up = SIMD3<Double>(mat.columns.1.x, mat.columns.1.y, mat.columns.1.z)
                b = a + simd_normalize(up) * joint.boneLength
            }
            boneSegments.append((idx, a, b))
        }

        var weightsMap: [UInt64: VertexSkinInfluence] = [:]
        weightsMap.reserveCapacity(mesh.vertexCount)
        let verts = mesh.vertices
        for i in 0..<verts.count {
            let v = verts[i]
            let wp4 = meshWorldMatrix * SIMD4<Double>(v.position.x, v.position.y, v.position.z, 1.0)
            let p = SIMD3<Double>(wp4.x, wp4.y, wp4.z)

            var scored: [(idx: Int, score: Double)] = []
            scored.reserveCapacity(boneSegments.count)
            for seg in boneSegments {
                let ab = seg.b - seg.a
                let lenSq = simd_length_squared(ab)
                let t = lenSq > 1e-12 ? max(0.0, min(1.0, simd_dot(p - seg.a, ab) / lenSq)) : 0.0
                let closest = seg.a + ab * t
                let d = simd_length(p - closest)
                // Smooth inverse-distance power envelope
                let score = 1.0 / pow(max(d, 0.02), 3.0)
                scored.append((seg.idx, score))
            }
            scored.sort { $0.score > $1.score }
            var jIdx = SIMD4<UInt16>(0, 0, 0, 0)
            var jW = SIMD4<Float>(0, 0, 0, 0)
            let topN = min(4, scored.count)
            for k in 0..<topN {
                jIdx[k] = UInt16(scored[k].idx)
                jW[k] = Float(scored[k].score)
            }
            weightsMap[v.id] = VertexSkinInfluence(jointIndices: jIdx, weights: jW)
        }
        return MeshSkinBinding(skeletonID: skeleton.id, vertexWeights: weightsMap, useDualQuaternion: useDualQuaternion)
    }

    // MARK: - V1.9 3D Vertex Weight Painting

    /// Returns the normalized influence weight [0, 1] of `jointIndex` on `vertexID`.
    public func weight(forVertexID vertexID: UInt64, jointIndex: Int) -> Float {
        guard let inf = vertexWeights[vertexID], jointIndex >= 0 else { return 0.0 }
        let target = UInt16(jointIndex)
        var total: Float = 0.0
        for k in 0..<4 {
            if inf.jointIndices[k] == target {
                total += inf.weights[k]
            }
        }
        return min(max(total, 0.0), 1.0)
    }

    /// Applies a 3D spherical weight-paint brush dab to `jointIndex`, preserving normalized top-4 influences.
    public func paintingWeights(
        mesh: MeshHandle,
        worldMatrix: simd_double4x4,
        jointIndex: Int,
        jointCount: Int,
        centerWorld: SIMD3<Double>,
        radiusMeters: Double,
        strength: Double,
        mode: WeightPaintBrushMode
    ) -> (binding: MeshSkinBinding, result: WeightPaintResult) {
        let clampedJoint = max(0, min(max(jointCount - 1, 0), jointIndex))
        let targetU16 = UInt16(clampedJoint)
        let rad = max(1e-4, radiusMeters)
        let str = max(0.0, min(1.0, strength))
        let verts = Array(mesh.vertices)

        // Snapshot current weights for `jointIndex` for smooth mode
        var prevWeightByID: [UInt64: Float] = [:]
        var worldPosByID: [UInt64: SIMD3<Double>] = [:]
        worldPosByID.reserveCapacity(verts.count)
        prevWeightByID.reserveCapacity(verts.count)
        for v in verts {
            let p4 = worldMatrix * SIMD4<Double>(v.position.x, v.position.y, v.position.z, 1.0)
            worldPosByID[v.id] = SIMD3<Double>(p4.x, p4.y, p4.z)
            prevWeightByID[v.id] = weight(forVertexID: v.id, jointIndex: clampedJoint)
        }

        var updated = self
        var affected = 0
        var sumW: Double = 0.0
        var maxW: Double = 0.0

        for v in verts {
            guard let wp = worldPosByID[v.id] else { continue }
            let d = simd_length(wp - centerWorld)
            guard d <= rad else { continue }
            let u = d / rad
            let u2 = u * u
            let u3 = u2 * u
            let falloff = Float(1.0 - (3.0 * u2 - 2.0 * u3))
            let alpha = Float(str) * falloff
            guard alpha > 1e-6 else { continue }

            let oldW = prevWeightByID[v.id] ?? 0.0
            let newTargetW: Float
            switch mode {
            case .add:
                newTargetW = min(1.0, oldW + alpha)
            case .subtract:
                newTargetW = max(0.0, oldW - alpha)
            case .set:
                newTargetW = min(1.0, max(0.0, oldW + (Float(str) - oldW) * falloff))
            case .smooth:
                // Local neighborhood average within 0.65 * radius
                var nbSum: Float = 0.0
                var nbCount: Float = 0.0
                let nbRad = rad * 0.65
                for other in verts {
                    guard let owp = worldPosByID[other.id] else { continue }
                    if simd_length(owp - wp) <= nbRad {
                        nbSum += prevWeightByID[other.id] ?? 0.0
                        nbCount += 1.0
                    }
                }
                let avgW = nbCount > 0 ? (nbSum / nbCount) : oldW
                newTargetW = min(1.0, max(0.0, oldW + (avgW - oldW) * alpha))
            }

            // Rebuild normalized top-4 influence vector
            var pairs: [(joint: UInt16, weight: Float)] = []
            if let existing = updated.vertexWeights[v.id] {
                for k in 0..<4 {
                    let j = existing.jointIndices[k]
                    let w = existing.weights[k]
                    if j != targetU16 && w > 1e-6 {
                        pairs.append((j, w))
                    }
                }
            }
            let otherSum = pairs.reduce(Float(0)) { $0 + $1.weight }
            let remaining = max(0.0, 1.0 - newTargetW)
            if otherSum > 1e-6 {
                let scale = remaining / otherSum
                pairs = pairs.map { ($0.joint, $0.weight * scale) }
            } else if remaining > 1e-6 {
                let fallbackJoint: UInt16 = (clampedJoint == 0 && jointCount > 1) ? 1 : 0
                if fallbackJoint != targetU16 {
                    pairs.append((fallbackJoint, remaining))
                }
            }
            if newTargetW > 1e-6 {
                pairs.append((targetU16, newTargetW))
            }
            pairs.sort { $0.weight > $1.weight }
            if pairs.isEmpty {
                pairs.append((0, 1.0))
            }

            var jIdx = SIMD4<UInt16>(0, 0, 0, 0)
            var jW = SIMD4<Float>(0, 0, 0, 0)
            for k in 0..<min(4, pairs.count) {
                jIdx[k] = pairs[k].joint
                jW[k] = pairs[k].weight
            }
            updated.vertexWeights[v.id] = VertexSkinInfluence(jointIndices: jIdx, weights: jW)
            let finalW = Double(updated.weight(forVertexID: v.id, jointIndex: clampedJoint))
            affected += 1
            sumW += finalW
            if finalW > maxW { maxW = finalW }
        }

        let avgW = affected > 0 ? (sumW / Double(affected)) : 0.0
        return (updated, WeightPaintResult(affectedVertexCount: affected, averageWeight: avgW, maxWeight: maxW))
    }
}

public enum WeightPaintBrushMode: String, CaseIterable, Codable, Sendable, Hashable {
    case add
    case subtract
    case smooth
    case set
}

public struct WeightPaintResult: Sendable, Hashable, Codable {
    public let affectedVertexCount: Int
    public let averageWeight: Double
    public let maxWeight: Double

    public init(affectedVertexCount: Int, averageWeight: Double, maxWeight: Double) {
        self.affectedVertexCount = affectedVertexCount
        self.averageWeight = averageWeight
        self.maxWeight = maxWeight
    }
}

public struct ShapeKey: Sendable, Hashable, Codable, Identifiable {
    public let id: ShapeKeyID
    public var name: String
    /// Blend weight in [0, 1].
    public var weight: Double
    /// Position offset deltas keyed by persistent 64-bit vertex ID.
    public var vertexDeltas: [UInt64: SIMD3<Double>]

    public init(
        id: ShapeKeyID = ShapeKeyID(),
        name: String,
        weight: Double = 0.0,
        vertexDeltas: [UInt64: SIMD3<Double>] = [:]
    ) {
        self.id = id
        self.name = name
        self.weight = max(0.0, min(1.0, weight))
        self.vertexDeltas = vertexDeltas
    }
}
