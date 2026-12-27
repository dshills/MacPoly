import Foundation
import simd
import PolyCore
import PolyGeometry

// MARK: - Character Skinning, Analytic 2-Bone IK, FABRIK & Shape Keys (V1.5 / Track A)

/// Pure functional evaluator for skeletal forward/inverse kinematics, shape-key morphing,
/// Linear Blend Skinning (LBS), and Dual-Quaternion Skinning (DQS).
public enum SkinningEvaluator {

    // MARK: - Skeleton Forward & Inverse Kinematics

    /// Evaluates a skeleton's world joint matrices and visual bone segments for a given pose and scene object transforms.
    /// With `inOwnSpace`, everything stays in the space of the rest pose, wherever an object has carried the armature.
    public static func evaluateSkeleton(
        _ skeleton: SkeletonResource,
        pose: EvaluatedPose = EvaluatedPose(),
        objectWorldMatrices: [ObjectID: simd_double4x4] = [:],
        curves: [ObjectID: CurveSource] = [:],
        inOwnSpace: Bool = false
    ) -> EvaluatedSkeleton {
        do {
            return try checkedSkeleton(skeleton, pose: pose, objectWorldMatrices: objectWorldMatrices, curves: curves, inOwnSpace: inOwnSpace)
        } catch {
            return EvaluatedSkeleton(id: skeleton.id, name: skeleton.name, bones: [],
                jointWorldMatrices: [:], jointInverseBindMatrices: [:], failure: error.diagnostic)
        }
    }

    static func checkedSkeleton(
        _ skeleton: SkeletonResource, pose: EvaluatedPose,
        objectWorldMatrices: [ObjectID: simd_double4x4], curves: [ObjectID: CurveSource] = [:], inOwnSpace: Bool = false
    ) throws(WorldEvaluationError) -> EvaluatedSkeleton {
        // Solved where the armature was made, with the things it follows brought there, and placed in the world last.
        if let place = skeleton.place(in: objectWorldMatrices) {
            let back = place.inverse
            guard place.isFinite, back.isFinite else {
                throw WorldEvaluationError("EVAL_INVALID_RIG", skeleton.id, "The object that carries '\(skeleton.name)' has no usable size.")
            }
            var own = skeleton, near = [ObjectID: simd_double4x4]()
            own.carrier = nil
            for id in skeleton.ikConstraints.flatMap(\.objectIDs) + skeleton.relations.compactMap(\.kind.objectID) + skeleton.relations.compactMap(\.kind.curveID) {
                near[id] = objectWorldMatrices[id].map { back * $0 }
            }
            let solved = try checkedSkeleton(own, pose: pose, objectWorldMatrices: near, curves: curves)
            if inOwnSpace { return solved }
            return EvaluatedSkeleton(id: solved.id, name: solved.name, bones: solved.bones.map {
                EvaluatedBoneSegment(jointID: $0.jointID, name: $0.name, headWorld: place.transformPoint($0.headWorld),
                                     tailWorld: place.transformPoint($0.tailWorld), isEndEffector: $0.isEndEffector)
            }, jointWorldMatrices: solved.jointWorldMatrices.mapValues { place * $0 },
               jointInverseBindMatrices: solved.jointInverseBindMatrices.mapValues { $0 * back }, place: place, carrier: skeleton.carrier, missing: solved.missing)
        }
        let orderedIndices = try topologicalJointOrder(joints: skeleton.joints)
        let jointByID = Dictionary(uniqueKeysWithValues: skeleton.joints.map { ($0.id, $0) })

        // 1. Seed local transforms: rest -> interactive poseOverrides -> animated clip pose.
        let connected = Set(skeleton.rigAuthoring?.connectedJoints ?? [])
        var localTransforms: [JointID: Transform] = [:]
        localTransforms.reserveCapacity(skeleton.joints.count)
        for joint in skeleton.joints {
            var local = skeleton.poseOverrides[joint.id] ?? joint.restLocalTransform
            if connected.contains(joint.id) {
                local.translation = joint.restLocalTransform.translation
            } else if let animT = pose.jointTranslations[joint.id], animT.isFinite {
                local.translation = animT
            }
            if let animR = pose.jointRotations[joint.id], let normR = animR.normalized() {
                local.rotation = normR
            }
            if let size = pose.jointScales[joint.id], size.isFinite { local.scale = size }
            guard local.isValid, joint.inverseBindMatrix.isFinite else {
                throw WorldEvaluationError("EVAL_INVALID_JOINT", joint.id,
                    "Invalid pose or bind matrix for joint '\(joint.name)'.")
            }
            localTransforms[joint.id] = local
        }

        if let constraints = skeleton.rigAuthoring?.constraints, !constraints.isEmpty {
            try constrainBones(skeleton, order: orderedIndices, constraints: constraints, locals: &localTransforms)
        }

        // 2. Forward kinematics, IK and relations. Bones without relations keep the authored IK order.
        let (rig, missing) = skeleton.skippingMissingTargets(objects: objectWorldMatrices)
        let worldByID: [JointID: simd_double4x4]
        if rig.relations.contains(where: \.isActive) {
            worldByID = try solveRelations(rig, jointByID: jointByID,
                                           inputs: .init(objects: objectWorldMatrices, curves: curves, pose: pose), locals: &localTransforms)
        } else {
            func forward() -> [JointID: simd_double4x4] {
                computeWorldMatrices(orderedIndices: orderedIndices, joints: skeleton.joints, localTransforms: localTransforms)
            }
            var solved = forward()
            for constraint in rig.ikConstraints where constraint.weight != 0 {
                let foot = wantedFoot(constraint, rig, jointByID: jointByID, pose: pose, objects: objectWorldMatrices, locals: localTransforms, worlds: solved)
                try solveIK(constraint, skeleton: rig, jointByID: jointByID, objectWorldMatrices: objectWorldMatrices,
                            localTransforms: &localTransforms, worldByID: solved)
                solved = forward()
                guard let foot, let shin = jointByID[constraint.endEffectorJointID]?.parentJointID.flatMap({ solved[$0] }) else { continue }
                localTransforms[constraint.endEffectorJointID]?.turn(to: foot, below: shin, share: constraint.weight)
                solved = forward()
            }
            worldByID = solved
        }

        // 4. Build EvaluatedBoneSegments in authored joint index order & capture inverse bind matrices.
        let endEffectorIDs = Set(skeleton.ikConstraints.map(\.endEffectorJointID))
        let firstChildByParent = skeleton.boneTailJoints()

        var bones: [EvaluatedBoneSegment] = []
        bones.reserveCapacity(skeleton.joints.count)
        var inverseBindMatrices: [JointID: simd_double4x4] = [:]
        inverseBindMatrices.reserveCapacity(skeleton.joints.count)

        for joint in skeleton.joints {
            guard let mat = worldByID[joint.id], mat.isFinite else {
                throw WorldEvaluationError("EVAL_INVALID_JOINT", joint.id, "Invalid solution for '\(joint.name)'.")
            }
            let head = matrixTranslation(mat)
            let tail: SIMD3<Double>
            if let childID = firstChildByParent[joint.id], let childMat = worldByID[childID] {
                tail = matrixTranslation(childMat)
            } else {
                let up = SIMD3<Double>(mat.columns.1.x, mat.columns.1.y, mat.columns.1.z)
                let dir = up.normalized() ?? SIMD3<Double>(0, 1, 0)
                tail = head + dir * joint.boneLength
            }
            bones.append(EvaluatedBoneSegment(
                jointID: joint.id,
                name: joint.name,
                headWorld: head,
                tailWorld: tail,
                isEndEffector: endEffectorIDs.contains(joint.id)
            ))
            inverseBindMatrices[joint.id] = joint.inverseBindMatrix
        }

        return EvaluatedSkeleton(
            id: skeleton.id,
            name: skeleton.name,
            bones: bones,
            jointWorldMatrices: worldByID,
            jointInverseBindMatrices: inverseBindMatrices,
            carrier: skeleton.carrier,
            missing: missing
        )
    }

    /// Turns the bones of one IK chain toward its goal. `worldByID` must hold the chain and the parent of its first bone.
    static func solveIK(
        _ constraint: IKConstraint, skeleton: SkeletonResource, jointByID: [JointID: JointNode],
        objectWorldMatrices: [ObjectID: simd_double4x4],
        localTransforms: inout [JointID: Transform], worldByID: [JointID: simd_double4x4]
    ) throws(WorldEvaluationError) {
        let weight = constraint.weight
        guard (0...1).contains(weight), (1...64).contains(constraint.maxIterations),
              (1...32).contains(constraint.chainLength), constraint.poleTargetPosition?.isFinite != false else {
            throw WorldEvaluationError("EVAL_INVALID_IK", skeleton.id,
                "Invalid weight, iteration limit, chain length or pole for '\(constraint.name)'.")
        }
        guard jointByID[constraint.endEffectorJointID] != nil else {
            throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", skeleton.id,
                "Missing end effector \(constraint.endEffectorJointID) for '\(constraint.name)'.")
        }

        let targetPos: SIMD3<Double>
        if let targetID = constraint.targetObjectID {
            guard let objWorld = objectWorldMatrices[targetID] else {
                throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", skeleton.id,
                    "Missing IK target \(targetID) for '\(constraint.name)'.")
            }
            targetPos = matrixTranslation(objWorld)
        } else {
            targetPos = constraint.targetWorldPosition
        }
        guard targetPos.isFinite else {
            throw WorldEvaluationError("EVAL_INVALID_IK", skeleton.id, "Invalid target for '\(constraint.name)'.")
        }

        let pole = constraint.polePosition(objects: objectWorldMatrices)
        let chain = buildIKChain(
            endEffectorID: constraint.endEffectorJointID,
            chainLength: constraint.chainLength,
            jointByID: jointByID
        )

        if chain.count == 1 {
            solveSingleRootAimIK(
                joint: chain[0],
                targetPos: targetPos,
                weight: weight,
                localTransforms: &localTransforms,
                worldByID: worldByID
            )
        } else if constraint.chainLength == 2 && chain.count == 3 {
            try solveTwoBoneAnalyticIK(
                root: chain[0],
                mid: chain[1],
                tip: chain[2],
                targetPos: targetPos,
                poleTargetPos: pole,
                weight: weight,
                localTransforms: &localTransforms,
                worldByID: worldByID
            )
        } else {
            try solveFABRIK(
                chain: chain,
                targetPos: targetPos,
                poleTargetPos: pole,
                weight: weight,
                maxIterations: constraint.maxIterations,
                localTransforms: &localTransforms,
                worldByID: worldByID
            )
        }
    }

    // MARK: - Shape Key & Skeletal Mesh Deformation (LBS & Dual-Quaternion)

    /// Deforms `baseMesh` in mesh-local space by applying weighted shape-key vertex deltas first,
    /// then skeletal skinning (LBS or Dual-Quaternion Skinning) when `skinBinding` and `evaluatedSkeleton` are present.
    public static func deformMesh(
        baseMesh: MeshHandle,
        meshWorldMatrix: simd_double4x4,
        shapeKeys: [ShapeKey],
        skinBinding: MeshSkinBinding?,
        evaluatedSkeleton: EvaluatedSkeleton?,
        pose: EvaluatedPose,
        skeleton: SkeletonResource? = nil
    ) -> MeshHandle {
        deformForEvaluation(baseMesh: baseMesh, meshWorldMatrix: meshWorldMatrix, shapeKeys: shapeKeys,
                            skinBinding: skinBinding, evaluatedSkeleton: evaluatedSkeleton, pose: pose,
                            skeleton: skeleton).mesh
    }

    // `source` is the mesh whose element IDs, layers and topology the result has,
    // because only positions were replaced. Without one, everything may differ.
    // `keepsFolds` is for a cage that reaches Subdivide intact, including through disjoint replicas.
    static func deformForEvaluation(
        baseMesh: MeshHandle,
        meshWorldMatrix: simd_double4x4,
        shapeKeys: [ShapeKey],
        skinBinding: MeshSkinBinding?,
        evaluatedSkeleton: EvaluatedSkeleton?,
        pose: EvaluatedPose,
        skeleton: SkeletonResource? = nil,
        keepsFolds: Bool = false
    ) -> (mesh: MeshHandle, source: MeshHandle?) {
        let weights = correctedWeights(shapeKeys: shapeKeys, skeleton: skeleton, evaluated: evaluatedSkeleton, pose: pose)
        let activeShapeKeys: [(key: ShapeKey, weight: Double)] = zip(shapeKeys, weights).compactMap { key, w in
            guard w.isFinite && abs(w) > 1e-9 && !key.vertexDeltas.isEmpty else { return nil }
            return (key, w)
        }

        let hasSkinning: Bool = {
            guard let binding = skinBinding,
                  let evalSkel = evaluatedSkeleton,
                  !binding.vertexWeights.isEmpty,
                  !evalSkel.bones.isEmpty else {
                return false
            }
            return true
        }()

        guard !activeShapeKeys.isEmpty || hasSkinning else {
            return (baseMesh, nil)
        }

        let baseVerts = baseMesh.vertices
        let vCount = baseVerts.count
        guard vCount > 0 else { return (baseMesh, nil) }

        var positions = [SIMD3<Double>](repeating: .zero, count: vCount)
        for i in 0..<vCount {
            let v = baseVerts[i]
            positions[i] = SIMD3<Double>(pgVec3d: v.position)
        }

        // 1. Apply weighted shape-key morph target deltas in local space.
        for item in activeShapeKeys {
            for (vid, delta) in item.key.vertexDeltas {
                let idx = pg_mesh_vertex_index(baseMesh.rawRef, vid)
                guard delta.isFinite, idx != .max else { continue }
                positions[Int(idx)] += delta * item.weight
            }
        }

        // 2. Apply skeletal skinning (LBS or DQS) in mesh-local space.
        if let binding = skinBinding,
           let evalSkel = evaluatedSkeleton,
           !binding.vertexWeights.isEmpty {
            let jointCount = skeleton?.joints.count ?? evalSkel.bones.count
            if jointCount > 0 {
                let det = simd_determinant(meshWorldMatrix.upperLeft3x3)
                let meshWorldInv: simd_double4x4 = (det.isFinite && abs(det) > 1e-18)
                    ? simd_inverse(meshWorldMatrix)
                    : matrix_identity_double4x4

                var skinMatrices: [simd_double4x4] = []
                skinMatrices.reserveCapacity(jointCount)
                for j in 0..<jointCount {
                    let jointID: JointID
                    let invBind: simd_double4x4
                    if let skel = skeleton, j < skel.joints.count {
                        jointID = skel.joints[j].id
                        invBind = evalSkel.place == nil ? skel.joints[j].inverseBindMatrix : evalSkel.jointInverseBindMatrices[jointID] ?? skel.joints[j].inverseBindMatrix
                    } else {
                        jointID = evalSkel.bones[j].jointID
                        invBind = evalSkel.jointInverseBindMatrices[jointID] ?? matrix_identity_double4x4
                    }
                    let jointWorld = evalSkel.jointWorldMatrices[jointID] ?? matrix_identity_double4x4
                    let skinM = meshWorldInv * jointWorld * invBind * meshWorldMatrix
                    skinMatrices.append(skinM.isFinite ? skinM : matrix_identity_double4x4)
                }

                if binding.useDualQuaternion {
                    let dualQuats = skinMatrices.map { DualQuatd(matrix: $0) }
                    bend(&positions, baseVerts, binding) { applyDQS(point: $0, influence: $1, dualQuats: dualQuats) }
                } else {
                    bend(&positions, baseVerts, binding) { [skinMatrices] in applyLBS(point: $0, influence: $1, skinMatrices: skinMatrices) }
                }
            }
        }

        // Imported skins may have authored normals. A position-only clone
        // leaves their lighting in the bind pose. Use the same per-corner
        // rotation as mesh-motion playback and invalidate the display key.
        if hasSkinning, baseMesh.corners.contains(where: { $0.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue) != 0 }),
           case .success(let moved) = baseMesh.moving(to: positions) {
            return (moved, nil)
        }

        // Preserve stable IDs and every corner layer across deformation. Only the
        // legacy read-only or degenerate case requires reconstructing a preview.
        if let mesh = keepsFolds ? baseMesh.deformedKeepingFolds(to: positions) : baseMesh.deformed(to: positions) { return (mesh, baseMesh) }
        if let split = baseMesh.splitForBending(), let mesh = split.deformed(to: positions) { return (mesh, split) }

        return (rebuildMesh(from: baseMesh, deformedPositions: positions), nil)
    }

    /// Preserve stable IDs and every corner layer across deformation. Only the
    /// legacy read-only or degenerate case requires reconstructing a preview.
    static func moving(_ baseMesh: MeshHandle, to positions: [SIMD3<Double>],
                       by replace: ([SIMD3<Double>]) -> Result<MeshHandle, PolyCoreError>) -> (mesh: MeshHandle, positionClone: Bool) {
        if case .success(let mesh) = replace(positions) { return (mesh, true) }
        if baseMesh.faces.contains(where: { $0.cornerCount > 3 }),
           case .success(let split) = baseMesh.commitTriangulate(),
           withExtendedLifetime((split.mesh, baseMesh), { split.mesh.vertices.elementsEqual(baseMesh.vertices, by: { $0.id == $1.id }) }),
           case .success(let mesh) = split.mesh.rebuildingWithPositions(positions) { return (mesh, false) }

        return (rebuildMesh(from: baseMesh, deformedPositions: positions), false)
    }

    // MARK: - Skinning Kernels (LBS & Dual-Quaternion)

    private struct DenseWeightsKey: Hashable {
        let count: Int
        let vertexOrderHash: UInt64
        let dictStorage: UInt
    }
    private struct DenseWeightsEntry {
        /// Retaining `weights` guarantees Swift CoW cannot mutate or reuse `dictStorage` in place while cached.
        let weights: [UInt64: VertexSkinInfluence]
        let vertexIDs: [UInt64]
        let table: [VertexSkinInfluence?]
    }
    private static let denseWeightsLock = NSLock()
    private nonisolated(unsafe) static var denseWeightsCache: [DenseWeightsKey: DenseWeightsEntry] = [:]

    private static func denseInfluences(for vertices: UnsafeBufferPointer<PGVertexRecord>, binding: MeshSkinBinding) -> [VertexSkinInfluence?] {
        let count = vertices.count
        var orderHash: UInt64 = 0xcbf29ce484222325
        for i in 0..<count {
            orderHash ^= vertices[i].id
            orderHash &*= 0x100000001b3
        }
        let key = DenseWeightsKey(
            count: count,
            vertexOrderHash: orderHash,
            dictStorage: unsafeBitCast(binding.vertexWeights, to: UInt.self)
        )
        let candidate = denseWeightsLock.withLock { denseWeightsCache[key] }
        if let hit = candidate, hit.vertexIDs.count == count {
            let exactMatch = hit.vertexIDs.withUnsafeBufferPointer { cachedIDs -> Bool in
                for i in 0..<count {
                    if cachedIDs[i] != vertices[i].id { return false }
                }
                return true
            }
            if exactMatch {
                return hit.table
            }
        }
        var ids = [UInt64](repeating: 0, count: count)
        var table = [VertexSkinInfluence?](repeating: nil, count: count)
        for i in 0..<count {
            let vid = vertices[i].id
            ids[i] = vid
            table[i] = binding.vertexWeights[vid]
        }
        denseWeightsLock.withLock {
            if denseWeightsCache.count >= 4 { denseWeightsCache.removeAll() }
            denseWeightsCache[key] = DenseWeightsEntry(weights: binding.vertexWeights, vertexIDs: ids, table: table)
        }
        return table
    }

    /// Moves every weighted vertex. Each one depends on itself only, so slices give the same bits as one loop.
    static func bend(_ positions: inout [SIMD3<Double>], _ vertices: UnsafeBufferPointer<PGVertexRecord>, _ binding: MeshSkinBinding,
                     slices wanted: Int = 16, _ move: @Sendable (SIMD3<Double>, VertexSkinInfluence) -> SIMD3<Double>) {
        let count = positions.count, slices = count < 4096 ? 1 : wanted
        let table = denseInfluences(for: vertices, binding: binding)
        positions.withUnsafeMutableBufferPointer { buffer in
            table.withUnsafeBufferPointer { infBuf in
                nonisolated(unsafe) let points = buffer, influences = infBuf
                @Sendable func slice(_ k: Int) {
                    for i in (count * k / slices)..<(count * (k + 1) / slices) {
                        if let influence = influences[i] { points[i] = move(points[i], influence) }
                    }
                }
                if slices == 1 { slice(0) } else { DispatchQueue.concurrentPerform(iterations: slices, execute: slice) }
            }
        }
    }

    /// How all bones of one moment move points of a mesh, for looking at single points.
    struct BoneMotion: @unchecked Sendable {
        private let matrices: [simd_double4x4], dual: [DualQuatd]?
        init(_ matrices: [simd_double4x4], dual: Bool) {
            self.matrices = matrices
            self.dual = dual ? matrices.map { DualQuatd(matrix: $0) } : nil
        }
        func move(_ point: SIMD3<Double>, _ influence: VertexSkinInfluence) -> SIMD3<Double> {
            if let dual { return applyDQS(point: point, influence: influence, dualQuats: dual) }
            return applyLBS(point: point, influence: influence, skinMatrices: matrices)
        }
    }

    static func applyLBS(
        point: SIMD3<Double>,
        influence: VertexSkinInfluence,
        skinMatrices: [simd_double4x4]
    ) -> SIMD3<Double> {
        let p4 = SIMD4<Double>(point.x, point.y, point.z, 1.0)
        var accum = SIMD3<Double>.zero
        var totalW = 0.0
        let count = skinMatrices.count

        for k in 0..<4 {
            let w = Double(influence.weights[k])
            guard w > 1e-7 else { continue }
            let jIdx = Int(influence.jointIndices[k])
            guard jIdx >= 0 && jIdx < count else { continue }
            let tp = skinMatrices[jIdx] * p4
            accum += SIMD3<Double>(tp.x, tp.y, tp.z) * w
            totalW += w
        }
        // Few points follow more than four bones. The others skip this.
        if influence.usesMore {
            for k in 0..<4 {
                let w = Double(influence.moreWeights[k]), jIdx = Int(influence.moreJoints[k])
                guard w > 1e-7, jIdx < count else { continue }
                let tp = skinMatrices[jIdx] * p4
                accum += SIMD3<Double>(tp.x, tp.y, tp.z) * w
                totalW += w
            }
        }

        if totalW > 1e-7 {
            let res = accum / totalW
            return res.isFinite ? res : point
        }
        return point
    }

    private static func applyDQS(
        point: SIMD3<Double>,
        influence: VertexSkinInfluence,
        dualQuats: [DualQuatd]
    ) -> SIMD3<Double> {
        let count = dualQuats.count
        var pivotReal: Quatd?
        var bestPivotWeight = -1.0

        // Choose dominant bone quaternion as hemisphere pivot for shortest-arc sign alignment.
        for k in 0..<4 {
            let w = Double(influence.weights[k])
            guard w > 1e-7 else { continue }
            let jIdx = Int(influence.jointIndices[k])
            guard jIdx >= 0 && jIdx < count else { continue }
            if w > bestPivotWeight {
                bestPivotWeight = w
                pivotReal = dualQuats[jIdx].real
            }
        }

        guard let pivot = pivotReal else { return point }

        var realSum = SIMD4<Double>.zero
        var dualSum = SIMD4<Double>.zero
        var totalW = 0.0

        for k in 0..<4 {
            let w = Double(influence.weights[k])
            guard w > 1e-7 else { continue }
            let jIdx = Int(influence.jointIndices[k])
            guard jIdx >= 0 && jIdx < count else { continue }

            let dq = dualQuats[jIdx]
            let sign: Double = Quatd.dot(dq.real, pivot) < 0.0 ? -1.0 : 1.0
            let sw = w * sign
            realSum += dq.real.xyzw * sw
            dualSum += dq.dual.xyzw * sw
            totalW += w
        }
        // The strongest bone is among the first four, so it stays the one that the others turn toward.
        if influence.usesMore {
            for k in 0..<4 {
                let w = Double(influence.moreWeights[k]), jIdx = Int(influence.moreJoints[k])
                guard w > 1e-7, jIdx < count else { continue }
                let dq = dualQuats[jIdx], sw = Quatd.dot(dq.real, pivot) < 0.0 ? -w : w
                realSum += dq.real.xyzw * sw
                dualSum += dq.dual.xyzw * sw
                totalW += w
            }
        }

        guard totalW > 1e-7 else { return point }
        let realNorm = simd_length(realSum)
        guard realNorm.isFinite && realNorm > 1e-12 else { return point }

        let invNorm = 1.0 / realNorm
        let qrVec = realSum * invNorm
        var qdVec = dualSum * invNorm
        // Exact Kavan dual-quaternion orthogonality projection: qr · qd == 0.
        let dotRD = simd_dot(qrVec, qdVec)
        qdVec -= qrVec * dotRD

        let qr = Quatd(xyzw: qrVec)
        let qd = Quatd(xyzw: qdVec)
        let tQuat = qd * qr.conjugate
        let translation = SIMD3<Double>(2.0 * tQuat.x, 2.0 * tQuat.y, 2.0 * tQuat.z)
        let res = qr.rotate(point) + translation
        return res.isFinite ? res : point
    }

    private struct DualQuatd {
        let real: Quatd
        let dual: Quatd

        init(rotation: Quatd, translation: SIMD3<Double>) {
            let qr = rotation.normalized() ?? .identity
            self.real = qr
            // q_d = 0.5 * (t_x, t_y, t_z, 0) * q_r
            let tPure = Quatd(x: translation.x, y: translation.y, z: translation.z, w: 0.0)
            let prod = tPure * qr
            self.dual = Quatd(x: 0.5 * prod.x, y: 0.5 * prod.y, z: 0.5 * prod.z, w: 0.5 * prod.w)
        }

        init(matrix m: simd_double4x4) {
            let t = SIMD3<Double>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            let rot = SkinningEvaluator.extractRotation(m)
            self.init(rotation: rot, translation: t)
        }
    }

    // MARK: - 2-Bone Analytic Law-of-Cosines IK

    private static func solveTwoBoneAnalyticIK(
        root: JointNode,
        mid: JointNode,
        tip: JointNode,
        targetPos: SIMD3<Double>,
        poleTargetPos: SIMD3<Double>?,
        weight: Double,
        localTransforms: inout [JointID: Transform],
        worldByID: [JointID: simd_double4x4]
    ) throws(WorldEvaluationError) {
        guard let worldRoot = worldByID[root.id],
              let worldMid = worldByID[mid.id],
              let worldTip = worldByID[tip.id] else {
            throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", tip.id, "Incomplete IK chain for '\(tip.name)'.")
        }

        let a = matrixTranslation(worldRoot)
        let b = matrixTranslation(worldMid)
        let c = matrixTranslation(worldTip)

        let upperVec = b - a
        let lowerVec = c - b
        let l1 = simd_length(upperVec)
        let l2 = simd_length(lowerVec)
        guard l1.isFinite, l2.isFinite, l1 > 1e-8, l2 > 1e-8 else {
            throw WorldEvaluationError("EVAL_INVALID_IK", tip.id, "Invalid segment length for '\(tip.name)'.")
        }

        let toTarget = targetPos - a
        let dRaw = simd_length(toTarget)
        let dir: SIMD3<Double>
        if dRaw > 1e-8 {
            dir = toTarget / dRaw
        } else {
            dir = (c - a).normalized() ?? (upperVec / l1)
        }

        // Compute desired elbow & end-effector positions via Law of Cosines.
        let bDesired: SIMD3<Double>
        let cDesired: SIMD3<Double>

        let maxReach = l1 + l2
        let minReach = abs(l1 - l2)

        // Choose bending plane unit vector perpendicular to `dir`.
        let perp = computeBendPerpendicular(
            rootPos: a,
            midPos: b,
            dir: dir,
            poleTargetPos: poleTargetPos
        )

        if dRaw >= maxReach - 1e-12 {
            // Target beyond reach: extend cleanly straight toward targetPos.
            bDesired = a + dir * l1
            cDesired = a + dir * maxReach
        } else if dRaw <= minReach + 1e-12 {
            // Fold toward the target even if the forearm is longer than the upper arm.
            bDesired = a + dir * (l1 >= l2 ? l1 : -l1)
            cDesired = a + dir * minReach
        } else {
            let cosA = max(-1.0, min(1.0, (l1 * l1 + dRaw * dRaw - l2 * l2) / (2.0 * l1 * dRaw)))
            let sinA = sqrt(max(0.0, 1.0 - cosA * cosA))
            bDesired = a + dir * (l1 * cosA) + perp * (l1 * sinA)
            cDesired = targetPos
        }

        // Compute exact local rotations for root and mid at full weight = 1.0, then slerp by `weight`.
        let parentWorld = root.parentJointID.flatMap { worldByID[$0] } ?? matrix_identity_double4x4
        let qWorldParent = extractRotation(parentWorld)

        let origLocalRoot = localTransforms[root.id] ?? root.restLocalTransform
        let origLocalMid = localTransforms[mid.id] ?? mid.restLocalTransform
        let origLocalTip = localTransforms[tip.id] ?? tip.restLocalTransform

        // Root joint rotation: align (b - a) -> (bDesired - a)
        let uCur = upperVec / l1
        let uDes = (bDesired - a).normalized() ?? uCur
        let deltaWorldRoot = quaternionFromTo(uCur, uDes, fallbackAxis: perp)
        let qWorldRootCur = extractRotation(worldRoot)
        let qWorldRootIK = (deltaWorldRoot * qWorldRootCur).normalized() ?? qWorldRootCur
        let qLocalRootIK = (qWorldParent.inverse * qWorldRootIK).normalized() ?? origLocalRoot.rotation

        var ikLocalRoot = origLocalRoot
        ikLocalRoot.rotation = qLocalRootIK

        // Forward-propagate root IK rotation to find where mid & tip land before mid rotates.
        let worldRootIK = parentWorld * ikLocalRoot.matrix
        let worldMidAfterRoot = worldRootIK * origLocalMid.matrix
        let worldTipAfterRoot = worldMidAfterRoot * origLocalTip.matrix

        let bAfterRoot = matrixTranslation(worldMidAfterRoot)
        let cAfterRoot = matrixTranslation(worldTipAfterRoot)

        // Mid joint rotation: align (cAfterRoot - bAfterRoot) -> (cDesired - bAfterRoot)
        let vCur = (cAfterRoot - bAfterRoot).normalized() ?? uDes
        let vDes = (cDesired - bAfterRoot).normalized() ?? vCur
        let deltaWorldMid = quaternionFromTo(vCur, vDes, fallbackAxis: perp)
        let qWorldMidAfterRoot = extractRotation(worldMidAfterRoot)
        let qWorldMidIK = (deltaWorldMid * qWorldMidAfterRoot).normalized() ?? qWorldMidAfterRoot
        let qWorldRootIKActual = extractRotation(worldRootIK)
        let qLocalMidIK = (qWorldRootIKActual.inverse * qWorldMidIK).normalized() ?? origLocalMid.rotation

        // Blend both joints smoothly by constraint weight.
        var finalRoot = origLocalRoot
        finalRoot.rotation = Quatd.slerp(origLocalRoot.rotation, qLocalRootIK, t: weight)
        localTransforms[root.id] = finalRoot

        var finalMid = origLocalMid
        finalMid.rotation = Quatd.slerp(origLocalMid.rotation, qLocalMidIK, t: weight)
        localTransforms[mid.id] = finalMid
    }

    // MARK: - Multi-Bone FABRIK Solver

    /// For a pole-controlled chain, FABRIK supplies the desired joint distances
    /// to the goal. Project them onto the exact reachable intervals, then pick
    /// the point on each intersection circle nearest the pole. This also avoids
    /// slow convergence near extension without accepting a partial endpoint.
    private static func projectPoleChain(_ p: inout [SIMD3<Double>], lengths: [Double],
                                         goal: SIMD3<Double>, pole: SIMD3<Double>) {
        var remaining = lengths.reduce(0,+)
        for i in lengths.indices {
            let a = lengths[i]
            remaining = max(0, remaining-a)
            let offset = goal - p[i]
            let d = simd_length(offset)
            let longest = lengths.dropFirst(i+1).max() ?? 0
            let lower = max(abs(d-a), 2*longest-remaining)
            let upper = min(d+a, remaining)
            // Leave a physically unreachable chain for the residual check.
            guard lower <= upper + 1e-10 else { return }
            let b = max(lower, min(upper, simd_distance(p[i+1],goal)))
            if d < 1e-12 {
                let axis = (pole-p[i]).normalized() ?? SIMD3<Double>(0,1,0)
                p[i+1] = p[i] + a*axis
                continue
            }
            let axis = offset/d
            let along = min(a, max(-a,(a*a + d*d - b*b)/(2*d)))
            let height = sqrt(max(0, a*a - along*along))
            let v = pole - p[i]
            let side = (v-axis*simd_dot(v,axis)).normalized() ?? arbitraryPerpendicular(to:axis)
            p[i+1] = p[i] + axis*along + side*height
        }
    }

    private static func solveFABRIK(
        chain: [JointNode],
        targetPos: SIMD3<Double>,
        poleTargetPos: SIMD3<Double>?,
        weight: Double,
        maxIterations: Int,
        localTransforms: inout [JointID: Transform],
        worldByID: [JointID: simd_double4x4]
    ) throws(WorldEvaluationError) {
        // Called only for chains containing at least one segment.
        let n = chain.count
        let tip = chain[n - 1]

        var p = [SIMD3<Double>](repeating: .zero, count: n)
        for i in 0..<n {
            guard let mat = worldByID[chain[i].id] else {
                throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", tip.id, "Missing joint '\(chain[i].name)'.")
            }
            p[i] = matrixTranslation(mat)
        }

        var lengths = [Double](repeating: 0.0, count: n - 1)
        var totalLength = 0.0
        for i in 0..<(n - 1) {
            let len = simd_length(p[i + 1] - p[i])
            guard len.isFinite, len > 1e-8 else {
                throw WorldEvaluationError("EVAL_INVALID_IK", tip.id, "Invalid bone length for '\(chain[i].name)'.")
            }
            lengths[i] = len
            totalLength += len
        }

        let rootOrigin = p[0]
        let toTarget = targetPos - rootOrigin
        let distToTarget = simd_length(toTarget)

        if n == 2 || distToTarget >= totalLength - 1e-9 {
            // A single segment or fully extended chain can only aim along the target ray.
            let dir = toTarget.normalized() ?? (p[n - 1] - rootOrigin).normalized() ?? SIMD3<Double>(0, 1, 0)
            p[0] = rootOrigin
            for i in 0..<(n - 1) {
                p[i + 1] = p[i] + dir * lengths[i]
            }
        } else {
            // Break collinear singularity when starting straight along the target ray.
            if n >= 3 {
                let rayDir = toTarget.normalized() ?? (p[n - 1] - rootOrigin).normalized() ?? SIMD3<Double>(0, 1, 0)
                var maxOffAxis = 0.0
                for i in 1..<n {
                    let v = p[i] - rootOrigin
                    let off = v - rayDir * simd_dot(v, rayDir)
                    maxOffAxis = max(maxOffAxis, simd_length(off))
                }
                if maxOffAxis < 1e-4 {
                    let bendDir: SIMD3<Double>
                    if let pole = poleTargetPos {
                        let pv = (pole - rootOrigin) - rayDir * simd_dot(pole - rootOrigin, rayDir)
                        bendDir = pv.normalized() ?? arbitraryPerpendicular(to: rayDir)
                    } else {
                        bendDir = arbitraryPerpendicular(to: rayDir)
                    }
                    for i in 1..<(n - 1) {
                        let frac = Double(i) / Double(n - 1)
                        let bulge = sin(frac * .pi) * 0.1 * totalLength
                        p[i] += bendDir * bulge
                    }
                }
            }

            let tolerance = 1e-5
            let iters = max(1, maxIterations)
            for _ in 0..<iters {
                if simd_length(p[n - 1] - targetPos) < tolerance {
                    break
                }

                // Forward reaching (end-effector -> root)
                p[n - 1] = targetPos
                for i in stride(from: n - 2, through: 0, by: -1) {
                    let seg = p[i] - p[i + 1]
                    let segLen = simd_length(seg)
                    let dir = segLen > 1e-12 ? (seg / segLen) : SIMD3<Double>(0, -1, 0)
                    p[i] = p[i + 1] + dir * lengths[i]
                }

                // Backward reaching (root -> end-effector)
                p[0] = rootOrigin
                for i in 0..<(n - 1) {
                    let seg = p[i + 1] - p[i]
                    let segLen = simd_length(seg)
                    let dir = segLen > 1e-12 ? (seg / segLen) : SIMD3<Double>(0, 1, 0)
                    p[i + 1] = p[i] + dir * lengths[i]
                }
            }
            if let poleTargetPos {
                projectPoleChain(&p, lengths: lengths, goal: targetPos, pole: poleTargetPos)
            }
            let residual = simd_length(p[n - 1] - targetPos)
            guard residual < tolerance else {
                throw WorldEvaluationError("EVAL_IK_NONCONVERGENCE", tip.id,
                    "FABRIK for '\(tip.name)' exhausted \(iters) iterations (error \(residual) m, tolerance \(tolerance) m).")
            }
        }

        // Reconstruct exact parent-to-child joint orientations from solved world positions.
        var ikLocals = localTransforms
        var curParentWorld = chain[0].parentJointID.flatMap { worldByID[$0] } ?? matrix_identity_double4x4

        for i in 0..<(n - 1) {
            let joint = chain[i]
            let nextJoint = chain[i + 1]
            var locJ = ikLocals[joint.id] ?? joint.restLocalTransform
            let locNext = ikLocals[nextJoint.id] ?? nextJoint.restLocalTransform

            let worldJBefore = curParentWorld * locJ.matrix
            let worldNextBefore = worldJBefore * locNext.matrix

            let posJ = matrixTranslation(worldJBefore)
            let posNextBefore = matrixTranslation(worldNextBefore)

            let curDir = (posNextBefore - posJ).normalized()
            let desDir = (p[i + 1] - p[i]).normalized()
            if let curD = curDir, let desD = desDir {
                let deltaWorld = quaternionFromTo(curD, desD, fallbackAxis: nil)
                let qWorldJBefore = extractRotation(worldJBefore)
                let qWorldJIK = (deltaWorld * qWorldJBefore).normalized() ?? qWorldJBefore
                let qWorldParent = extractRotation(curParentWorld)
                let qLocalJIK = (qWorldParent.inverse * qWorldJIK).normalized() ?? locJ.rotation
                locJ.rotation = qLocalJIK
                ikLocals[joint.id] = locJ
            }

            curParentWorld = curParentWorld * locJ.matrix
        }

        // Blend solved rotations by constraint weight.
        for i in 0..<(n - 1) {
            let jid = chain[i].id
            if let orig = localTransforms[jid], let solved = ikLocals[jid] {
                var blended = orig
                blended.rotation = Quatd.slerp(orig.rotation, solved.rotation, t: weight)
                localTransforms[jid] = blended
            }
        }
    }

    private static func solveSingleRootAimIK(
        joint: JointNode,
        targetPos: SIMD3<Double>,
        weight: Double,
        localTransforms: inout [JointID: Transform],
        worldByID: [JointID: simd_double4x4]
    ) {
        guard let worldMat = worldByID[joint.id] else { return }
        let head = matrixTranslation(worldMat)
        guard let desDir = (targetPos - head).normalized() else { return }
        let curUp = SIMD3<Double>(worldMat.columns.1.x, worldMat.columns.1.y, worldMat.columns.1.z).normalized()
            ?? SIMD3<Double>(0, 1, 0)

        let deltaWorld = quaternionFromTo(curUp, desDir, fallbackAxis: nil)
        let qWorldCur = extractRotation(worldMat)
        let qWorldIK = (deltaWorld * qWorldCur).normalized() ?? qWorldCur
        let parentWorld = joint.parentJointID.flatMap { worldByID[$0] } ?? matrix_identity_double4x4
        let qWorldParent = extractRotation(parentWorld)
        let orig = localTransforms[joint.id] ?? joint.restLocalTransform
        let qLocalIK = (qWorldParent.inverse * qWorldIK).normalized() ?? orig.rotation

        var updated = orig
        updated.rotation = Quatd.slerp(orig.rotation, qLocalIK, t: weight)
        localTransforms[joint.id] = updated
    }

    // MARK: - Mesh Reconstruction Helper

    private static func rebuildMesh(
        from baseMesh: MeshHandle,
        deformedPositions: [SIMD3<Double>]
    ) -> MeshHandle {
        let baseFaces = baseMesh.faces
        let baseCorners = baseMesh.corners
        let faceCount = baseFaces.count
        let cornerCount = baseCorners.count

        var faceCornerCounts = [UInt32]()
        faceCornerCounts.reserveCapacity(faceCount)
        var faceVertexIndices = [UInt32]()
        faceVertexIndices.reserveCapacity(cornerCount)
        var faceMaterialSlots = [UInt32]()
        faceMaterialSlots.reserveCapacity(faceCount)
        var cornerUVs = [SIMD2<Float>]()
        cornerUVs.reserveCapacity(cornerCount)
        var hasAnyMappedUV = false
        var smoothFaceIndices = [Int]()

        for fi in 0..<faceCount {
            let face = baseFaces[fi]
            faceCornerCounts.append(face.cornerCount)
            faceMaterialSlots.append(face.materialSlot)
            if (face.flags & PG_FACE_SMOOTH.rawValue) != 0 {
                smoothFaceIndices.append(fi)
            }
            let start = Int(face.cornerStart)
            let end = min(cornerCount, start + Int(face.cornerCount))
            for ci in start..<end {
                let corner = baseCorners[ci]
                let vi = baseMesh.index(ofVertex: corner.vertexID) ?? 0
                faceVertexIndices.append(UInt32(vi))
                cornerUVs.append(SIMD2<Float>(corner.uv.x, corner.uv.y))
                if (corner.flags & PG_CORNER_UNMAPPED_UV.rawValue) == 0 {
                    hasAnyMappedUV = true
                }
            }
        }

        // Extreme skeletal twist can make a warped quad appear self-crossing when projected onto its Newell
        // plane. The shared builder then fan-triangulates, keeping UVs, material slots and exact vertices.
        let rebuilt = GeometryNodeEvaluator.buildValidatedMesh(
            id: baseMesh.meshID,
            positions: deformedPositions,
            faceCornerCounts: faceCornerCounts,
            faceVertexIndices: faceVertexIndices,
            cornerUVs: hasAnyMappedUV ? cornerUVs : nil,
            faceMaterialSlots: faceMaterialSlots,
            smoothFaceIndices: smoothFaceIndices,
            allowReadOnlyFallback: true
        )
        return (try? rebuilt.get()) ?? baseMesh
    }

    // MARK: - Hierarchy & Math Utilities

    private static func topologicalJointOrder(joints: [JointNode]) throws(WorldEvaluationError) -> [Int] {
        var indexByID: [JointID: Int] = [:]
        indexByID.reserveCapacity(joints.count)
        for (i, j) in joints.enumerated() {
            guard indexByID.updateValue(i, forKey: j.id) == nil else {
                throw WorldEvaluationError("EVAL_DUPLICATE_JOINT", j.id, "Duplicate joint ID \(j.id) for '\(j.name)'.")
            }
        }

        var result: [Int] = []
        result.reserveCapacity(joints.count)
        var emitted = Set<Int>()
        emitted.reserveCapacity(joints.count)

        for startIdx in joints.indices {
            if emitted.contains(startIdx) { continue }
            var chain: [Int] = []
            var chainSet = Set<Int>()
            var current: Int? = startIdx
            while let idx = current, !emitted.contains(idx) {
                guard chainSet.insert(idx).inserted else {
                    let cycle = (Array(chain.drop { $0 != idx }) + [idx]).map {
                        "\(joints[$0].name) [\(joints[$0].id)]"
                    }.joined(separator: " → ")
                    throw WorldEvaluationError("EVAL_CONSTRAINT_CYCLE", joints[idx].id, "Joint cycle: \(cycle)")
                }
                chain.append(idx)
                guard let parent = joints[idx].parentJointID else { break }
                guard let index = indexByID[parent] else {
                    throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", joints[idx].id,
                        "Missing parent \(parent) for joint '\(joints[idx].name)'.")
                }
                current = index
            }
            for idx in chain.reversed() {
                if emitted.insert(idx).inserted {
                    result.append(idx)
                }
            }
        }
        return result
    }

    static func computeWorldMatrices(
        orderedIndices: [Int],
        joints: [JointNode],
        localTransforms: [JointID: Transform]
    ) -> [JointID: simd_double4x4] {
        var worldByID: [JointID: simd_double4x4] = [:]
        worldByID.reserveCapacity(joints.count)
        for idx in orderedIndices {
            let j = joints[idx]
            let local = localTransforms[j.id] ?? j.restLocalTransform
            let parentWorld = j.parentJointID.flatMap { worldByID[$0] } ?? matrix_identity_double4x4
            worldByID[j.id] = parentWorld * local.matrix
        }
        return worldByID
    }

    /// Walks up `chainLength` bone segments from `endEffectorID`, returning `[root, ..., endEffector]`.
    static func buildIKChain(
        endEffectorID: JointID,
        chainLength: Int,
        jointByID: [JointID: JointNode]
    ) -> [JointNode] {
        var reversedChain: [JointNode] = []
        var visited = Set<JointID>()
        var currentID: JointID? = endEffectorID
        let maxNodes = max(1, chainLength) + 1

        while let cid = currentID,
              reversedChain.count < maxNodes,
              visited.insert(cid).inserted,
              let node = jointByID[cid] {
            reversedChain.append(node)
            currentID = node.parentJointID
        }

        return reversedChain.reversed()
    }

    private static func computeBendPerpendicular(
        rootPos: SIMD3<Double>,
        midPos: SIMD3<Double>,
        dir: SIMD3<Double>,
        poleTargetPos: SIMD3<Double>?
    ) -> SIMD3<Double> {
        if let pole = poleTargetPos, pole.isFinite {
            let poleVec = (pole - rootPos) - dir * simd_dot(pole - rootPos, dir)
            if let unitPole = poleVec.normalized() {
                return unitPole
            }
        }

        let currentBend = (midPos - rootPos) - dir * simd_dot(midPos - rootPos, dir)
        if let unitBend = currentBend.normalized() {
            return unitBend
        }

        return arbitraryPerpendicular(to: dir)
    }

    private static func arbitraryPerpendicular(to unitDir: SIMD3<Double>) -> SIMD3<Double> {
        let ref = abs(simd_dot(unitDir, SIMD3<Double>(0, 0, 1))) < 0.95
            ? SIMD3<Double>(0, 0, 1)
            : SIMD3<Double>(1, 0, 0)
        let proj = ref - unitDir * simd_dot(ref, unitDir)
        return proj.normalized() ?? SIMD3<Double>(1, 0, 0)
    }

    static func matrixTranslation(_ m: simd_double4x4) -> SIMD3<Double> {
        SIMD3<Double>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    public static func extractRotation(_ m: simd_double4x4) -> Quatd {
        let c0 = SIMD3<Double>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let c1 = SIMD3<Double>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let c2 = SIMD3<Double>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        var r0 = c0.normalized() ?? SIMD3<Double>(1, 0, 0)
        let r1 = c1.normalized() ?? SIMD3<Double>(0, 1, 0)
        let r2 = c2.normalized() ?? SIMD3<Double>(0, 0, 1)
        if simd_dot(r0, simd_cross(r1, r2)) < 0.0 {
            r0 = -r0
        }
        return Quatd.fromRotationMatrix(simd_double3x3(columns: (r0, r1, r2)))
    }

    static func quaternionFromTo(
        _ from: SIMD3<Double>,
        _ to: SIMD3<Double>,
        fallbackAxis: SIMD3<Double>?
    ) -> Quatd {
        guard let u = from.normalized(), let v = to.normalized() else { return .identity }
        let d = simd_dot(u, v)
        if d > 0.999999999 {
            return .identity
        }
        if d < -0.999999999 {
            let axis: SIMD3<Double>
            if let fb = fallbackAxis, let p = (fb - u * simd_dot(fb, u)).normalized() {
                axis = p
            } else {
                axis = arbitraryPerpendicular(to: u)
            }
            return Quatd(axis: axis, angleRadians: .pi)
        }
        let c = simd_cross(u, v)
        let s = sqrt((1.0 + d) * 2.0)
        let invS = 1.0 / s
        return Quatd(x: c.x * invS, y: c.y * invS, z: c.z * invS, w: s * 0.5).normalized() ?? .identity
    }
}
