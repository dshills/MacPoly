import Foundation
import PolyCore
import simd

extension SkinningEvaluator {
    static func constrainBones(_ skeleton: SkeletonResource, order: [Int], constraints: [BoneConstraint],
                               locals: inout [JointID: Transform]) throws(WorldEvaluationError) {
        let connected = Set(skeleton.rigAuthoring?.connectedJoints ?? [])
        let grouped = Dictionary(grouping: constraints, by: \.jointID)
        guard grouped.keys.allSatisfy({ locals[$0] != nil }) else {
            throw WorldEvaluationError("EVAL_INVALID_RIG", skeleton.id, "Bone constraint has a missing joint.")
        }
        var worlds = [JointID: simd_double4x4]()
        for i in order {
            let bone = skeleton.joints[i]
            let parent = bone.parentJointID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
            var local = locals[bone.id] ?? bone.restLocalTransform
            for constraint in grouped[bone.id] ?? [] {
                let w = constraint.influence
                guard (0...1).contains(w), constraint.target.isValid else {
                    throw WorldEvaluationError("EVAL_INVALID_RIG", bone.id, "Invalid target or influence for '\(bone.name)'.")
                }
                if w == 0 { continue }
                let target: Transform?
                switch constraint.space {
                case .local: target = try? Transform.decompose(matrix: bone.restLocalTransform.matrix * constraint.target.matrix)
                case .parent: target = constraint.target
                case .world: target = try? Transform.decompose(matrix: parent.inverse * constraint.target.matrix)
                }
                guard let target else {
                    throw WorldEvaluationError("EVAL_INVALID_RIG", bone.id, "Bone target cannot be represented without shear.")
                }
                let channel = constraint.channel
                if !connected.contains(bone.id), channel == .transform || channel == .location {
                    local.translation += w * (target.translation - local.translation)
                }
                if channel == .transform || channel == .rotation {
                    local.rotation = Quatd.slerp(local.rotation, target.rotation, t: w)
                }
                if channel == .transform || channel == .scale {
                    local.scale += w * (target.scale - local.scale)
                }
                guard local.isValid else {
                    throw WorldEvaluationError("EVAL_INVALID_RIG", bone.id, "Constraint made '\(bone.name)' singular.")
                }
            }
            locals[bone.id] = local
            worlds[bone.id] = parent * local.matrix
        }
    }

    private static func solvedLocal(_ joint: JointNode, _ worlds: [JointID: simd_double4x4]) -> Transform? {
        guard let world = worlds[joint.id] else { return nil }
        let parent = joint.parentJointID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
        return try? Transform.decompose(matrix: parent.inverse * world)
    }

    /// Post-IK angular corrective. Keyed weights remain a lower bound on the driven value.
    public static func correctedWeights(shapeKeys: [ShapeKey], skeleton: SkeletonResource?,
                                        evaluated: EvaluatedSkeleton?, pose: EvaluatedPose) -> [Double] {
        var weights = shapeKeys.map { pose.shapeKeyWeights[$0.id] ?? $0.weight }
        guard !shapeKeys.isEmpty, let skeleton, let evaluated, skeleton.id == evaluated.id,
              let drivers = skeleton.rigAuthoring?.correctives else { return weights }
        for driver in drivers {
            guard let i = shapeKeys.firstIndex(where: { $0.id == driver.shapeKeyID }),
                  let joint = skeleton.joints.first(where: { $0.id == driver.jointID }),
                  let solved = solvedLocal(joint, evaluated.jointWorldMatrices)?.rotation.normalized(),
                  let target = driver.rotation.normalized(), (0.001...180).contains(driver.falloffDegrees),
                  (0...1).contains(driver.amplitude) else { continue }
            let angle = 2 * acos(min(1,abs(Quatd.dot(solved, target)))) * 180 / Double.pi
            let w = max(0, 1 - angle / driver.falloffDegrees)
            weights[i] = max(weights[i], w * w * (3 - 2 * w) * driver.amplitude)
        }
        return weights
    }

    /// Sample only the animation and rig, without evaluating the full deformed mesh.
    public static func bakingRig(snapshot: DocumentSnapshot, pose: EvaluatedPose,
                                 objectWorldMatrices: [ObjectID: simd_double4x4]) throws -> EvaluatedPose {
        var result = pose
        let curves = snapshot.rigCurves
        for skeleton in snapshot.skeletons.values {
            let solved = try checkedSkeleton(skeleton, pose: pose, objectWorldMatrices: objectWorldMatrices, curves: curves)
            for bone in skeleton.joints {
                guard let local = solvedLocal(bone, solved.jointWorldMatrices), local.isValid else {
                    throw PolyCoreError.invalidOperation("Bake cannot encode the scale on joint '\(bone.name)'.")
                }
                if simd_distance(local.scale, bone.restLocalTransform.scale) > 1e-6 { result.jointScales[bone.id] = local.scale }
                else { result.jointScales[bone.id] = nil }
                result.jointRotations[bone.id] = local.rotation
                result.jointTranslations[bone.id] = local.translation
            }
            for obj in snapshot.objects.values {
                guard case .mesh(let mesh) = obj.kind, mesh.skinBinding?.skeletonID == skeleton.id else { continue }
                let weights = correctedWeights(shapeKeys: mesh.shapeKeys, skeleton: skeleton, evaluated: solved, pose: pose)
                for (key, weight) in zip(mesh.shapeKeys, weights) { result.shapeKeyWeights[key.id] = weight }
            }
        }
        return result
    }

    /// Bones whose size can differ from rest somewhere in this clip.
    static func scalableJoints(in snapshot: DocumentSnapshot, clip: AnimationClip) throws -> Set<JointID> {
        var result = Set<JointID>()
        for target in clip.actionTargets(in: snapshot) {
            if case .jointScale(_, let id) = target { result.insert(id) }
        }
        for rig in snapshot.skeletons.values {
            for bone in rig.joints {
                if let pose = rig.poseOverrides[bone.id], simd_distance(pose.scale, bone.restLocalTransform.scale) > 1e-6 { result.insert(bone.id) }
            }
            for item in rig.rigAuthoring?.constraints ?? [] where item.influence > 0 && (item.channel == .scale || item.channel == .transform) {
                result.insert(item.jointID)
            }
            for item in rig.relations where item.isActive {
                if case .stretchTo = item.kind { result.insert(item.jointID) }
            }
        }
        return result
    }

    /// Match a static FK pose and an IK target before switching influence.
    /// A moving target must be aligned first. Never silently discard a target binding.
    public static func matchIK(_ skeleton: SkeletonResource, constraintID: UUID, weight: Double,
                               objectWorldMatrices: [ObjectID: simd_double4x4] = [:],
                               curves: [ObjectID: CurveSource] = [:]) throws -> SkeletonResource {
        guard (0...1).contains(weight), let i = skeleton.ikConstraints.firstIndex(where: { $0.id == constraintID }) else {
            throw PolyCoreError.invalidOperation("Choose a valid IK constraint and influence.")
        }
        let constraint = skeleton.ikConstraints[i]
        guard (1...32).contains(constraint.chainLength) else { throw PolyCoreError.invalidOperation("Invalid IK chain length.") }
        let previous = try checkedSkeleton(skeleton, pose: .init(), objectWorldMatrices: objectWorldMatrices, curves: curves)
        let worlds = previous.jointWorldMatrices
        var next = skeleton
        var cursor: JointID? = constraint.endEffectorJointID
        var points = [SIMD3<Double>]()
        for _ in 0...constraint.chainLength {
            guard let joint = skeleton.joints.first(where: { $0.id == cursor }),
                  let local = solvedLocal(joint, worlds), let world = worlds[joint.id] else {
                throw PolyCoreError.invalidOperation("The IK chain does not have enough ancestors.")
            }
            next.poseOverrides[joint.id] = local
            points.append(try Transform.decompose(matrix: world).translation)
            cursor = joint.parentJointID
        }
        if weight > 0 {
            next.ikConstraints[i].targetWorldPosition = points[0]
            if points.count == 3 { next.ikConstraints[i].poleTargetPosition = points[1] }
        }
        next.ikConstraints[i].weight = weight
        let after = try checkedSkeleton(next, pose: .init(), objectWorldMatrices: objectWorldMatrices, curves: curves)
        for (id, world) in worlds {
            guard let newWorld = after.jointWorldMatrices[id] else { throw PolyCoreError.invalidOperation("Lost joint.") }
            let a = try Transform.decompose(matrix: world)
            let b = try Transform.decompose(matrix: newWorld)
            guard simd_distance(a.translation, b.translation) <= 0.0001,
                  abs(Quatd.dot(a.rotation,b.rotation)) >= cos(0.05 * Double.pi / 180) else {
                throw PolyCoreError.invalidOperation("IK/FK handoff exceeds 0.1 mm or 0.1°. Align the target and check overlapping constraints.")
            }
        }
        return next
    }
}
