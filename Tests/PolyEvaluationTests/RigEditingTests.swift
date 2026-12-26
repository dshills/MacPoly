import XCTest
import PolyCore
import PolyEvaluation
import simd

final class RigEditingTests: XCTestCase {
    func testRigMirrorReparentAndRepairPreserveSkinIndices() throws {
        var rig = SkeletonResource()
        let root = try rig.addBone(name: "Root", parent: nil, rest: .identity, length: 1)
        let arm = try rig.addBone(name: "Arm.L", parent: root, rest: Transform(translation: [1,2,0]), length: 0.8)
        let hand = try rig.addBone(name: "Hand.L", parent: arm, rest: Transform(translation: [0,0.8,0]), length: 0.25)
        rig.rigAuthoring?.collections = [BoneCollection(name: "Hands", joints: [hand])]
        let reflected = try rig.mirrorBranch(arm)
        let handR = try XCTUnwrap(reflected[hand])
        XCTAssertEqual(rig.rigAuthoring?.collections.first?.joints, [hand,handR])
        XCTAssertEqual(rig.restWorldMatrices()[handR]?.columns.3, [-1,2.8,0,1])
        let newParent = try rig.addBone(name: "Chest", parent: root, rest: Transform(translation: [0,1,0]), length: 1)
        let original = rig.restWorldMatrices()
        let indices = rig.joints.map(\.id)
        try rig.reparentBone(arm, to: newParent)
        XCTAssertEqual(rig.joints.map(\.id), indices)
        XCTAssertEqual(rig.restWorldMatrices(), original)
        for bone in rig.joints {
            let bind = try XCTUnwrap(original[bone.id]) * bone.inverseBindMatrix
            XCTAssertLessThan(simd_length(bind.columns.3 - [0,0,0,1]), 1e-10)
        }
        let before = rig
        XCTAssertThrowsError(try rig.reparentBone(newParent, to: hand))
        XCTAssertThrowsError(try rig.mirrorBranch(arm))
        XCTAssertEqual(rig,before)
    }

    func testNormalizedPoseLibraryAndRetarget() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let elbow = rig.joints[1].id
        rig.poseOverrides[elbow] = Transform(translation: [0.25,1,0])
        let pose = try rig.capturePose(name: "Stretch")
        rig.poseOverrides.removeAll()
        try rig.applyPose(pose)
        var taller = SkeletonResource.makeTwoBoneRig(upperLength: 2, lowerLength: 2)
        try taller.retargetPose(from: rig)
        XCTAssertEqual(taller.poseOverrides[taller.joints[1].id]?.translation,[0.5,2,0])
    }

    func testBoneConstraintSpacesAndPartialInfluence() throws {
        var rig = SkeletonResource.makeTwoBoneRig(origin: [1,0,0])
        let elbow = rig.joints[1].id
        let target = Transform(translation: [3,2,0])
        for (space,expected) in [(BoneSpace.local,SIMD3<Double>(2.5,2,0)), (.parent,[2.5,1.5,0]), (.world,[2,1.5,0])] {
            rig.rigAuthoring = RigAuthoring(constraints: [
                BoneConstraint(jointID: elbow, channel: .location, space: space, target: target, influence: 0.5)])
            let solved = SkinningEvaluator.evaluateSkeleton(rig)
            XCTAssertNil(solved.failure)
            XCTAssertEqual(solved.bones[1].headWorld, expected)
        }
    }

    func testPoleChangeCorrectiveAndHandoff() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let ik = IKConstraint(endEffectorJointID: rig.joints[2].id, targetWorldPosition: [1,1,0], poleTargetPosition: [0,0,1])
        rig.ikConstraints = [ik]
        let before = SkinningEvaluator.evaluateSkeleton(rig)
        rig.ikConstraints[0].poleTargetPosition = [0,0,-1]
        let reversed = SkinningEvaluator.evaluateSkeleton(rig)
        XCTAssertGreaterThan(before.bones[1].headWorld.z, 0.1)
        XCTAssertLessThan(reversed.bones[1].headWorld.z, -0.1)
        let fk = try SkinningEvaluator.matchIK(rig, constraintID: ik.id, weight: 0)
        let root = rig.joints[0].id
        let target = try XCTUnwrap(fk.poseOverrides[root]?.rotation)
        let key = ShapeKey(name: "Fold")
        rig.rigAuthoring = RigAuthoring(correctives: [.init(shapeKeyID: key.id, jointID: root, rotation: target)])
        let weights = SkinningEvaluator.correctedWeights(shapeKeys: [key], skeleton: rig, evaluated: reversed, pose: .init())
        XCTAssertEqual(weights[0],1,accuracy: 1e-7)
        for weight in [0.0,0.25,1.0] {
            let matched = try SkinningEvaluator.matchIK(fk, constraintID: ik.id, weight: weight)
            let solved = SkinningEvaluator.evaluateSkeleton(matched)
            for (id,world) in reversed.jointWorldMatrices {
                let after = try XCTUnwrap(solved.jointWorldMatrices[id])
                XCTAssertLessThan(simd_distance(world.columns.3,after.columns.3),1e-4)
                let a = try Transform.decompose(matrix: world)
                let b = try Transform.decompose(matrix: after)
                let angle = 360 / Double.pi * acos(min(1,abs(Quatd.dot(a.rotation,b.rotation))))
                XCTAssertLessThan(angle, 0.1)
            }
        }
        var external = fk
        let oid = ObjectID()
        external.ikConstraints[0].targetObjectID = oid
        XCTAssertThrowsError(try SkinningEvaluator.matchIK(external, constraintID: ik.id, weight: 1,
            objectWorldMatrices: [oid: matrix_identity_double4x4]))
    }
}

extension RigEditingTests {
    func testMatchedAxesCounteractInheritedBoneRoll() throws {
        var source = SkeletonResource.makeTwoBoneRig()
        var target = SkeletonResource.makeTwoBoneRig(upperLength: 1.25, lowerLength: 0.75)
        for (i, roll) in [45.0, -100, 70].enumerated() {
            target.joints[i].restLocalTransform.rotation = Quatd(axis: [0, 1, 0], angleDegrees: roll)
        }
        target.recomputeInverseBindMatrices()
        for (joint, angle) in zip(source.joints, [45.0, -90]) {
            var pose = joint.restLocalTransform
            pose.rotation = Quatd(axis: [0, 0, 1], angleDegrees: angle)
            source.poseOverrides[joint.id] = pose
        }
        let expected = SIMD3<Double>(-0.5, 2, 0) / sqrt(2.0)
        var old = target
        try old.retargetPose(from: source)
        let original = SkinningEvaluator.evaluateSkeleton(old)
        XCTAssertNil(original.failure)
        XCTAssertGreaterThan(simd_distance(original.bones[1].tailWorld, expected), 1)
        let edit = try target.matchingPoseAxes(from: source)
        let solved = SkinningEvaluator.evaluateSkeleton(edit.rig)
        XCTAssertNil(solved.failure)
        XCTAssertLessThan(simd_distance(solved.bones[1].tailWorld, expected), 1e-10)
        XCTAssertEqual(edit.matched.count, 3)
        XCTAssertTrue(target.poseOverrides.isEmpty)
        XCTAssertEqual(edit.rig.joints, target.joints)
    }

    func testMatchedBranchBlendsFromCurrentPoseAndKeepsOtherChannels() throws {
        var source = SkeletonResource.makeTwoBoneRig()
        let bend = source.joints[1].id
        var target = SkeletonResource.makeTwoBoneRig()
        let elbow = target.joints[1].id
        let shoulder = target.joints[0].id
        let tip = target.joints[2].id
        let z = SIMD3<Double>(0, 0, 1)
        source.poseOverrides[bend] = Transform(translation: [0, 2, 0], rotation: Quatd(axis: z, angleDegrees: 80))
        target.poseOverrides[shoulder] = Transform(translation: [0, 3, 0])
        let start = Transform(translation: [0.1, 1, 0], rotation: Quatd(axis: z, angleDegrees: 20), scale: [1, 1.1, 1])
        target.poseOverrides[elbow] = start
        let edit = try target.matchingPoseAxes(from: source, amount: 0.5, branch: elbow)
        XCTAssertEqual(edit.matched, [elbow, tip])
        XCTAssertEqual(edit.rig.poseOverrides[shoulder], target.poseOverrides[shoulder])
        let pose = try XCTUnwrap(edit.rig.poseOverrides[elbow])
        XCTAssertEqual(pose.translation, start.translation)
        XCTAssertEqual(pose.scale, start.scale)
        let expected = Quatd(axis: z, angleDegrees: 50)
        XCTAssertEqual(abs(Quatd.dot(pose.rotation, expected)), 1, accuracy: 1e-10)
        XCTAssertEqual(try target.matchingPoseAxes(from: source, amount: 0).rig, target)
    }

    func testMatchedAxesHonorExplicitMappingAndRefuseAmbiguousInputs() throws {
        var source = SkeletonResource.makeTwoBoneRig()
        let target = SkeletonResource.makeTwoBoneRig()
        let from = source.joints[1].id
        let to = target.joints[1].id
        source.joints[0].name = source.joints[1].name
        XCTAssertThrowsError(try target.matchingPoseAxes(from: source))
        for i in source.joints.indices { source.joints[i].name = "Different \(i)" }
        XCTAssertThrowsError(try target.matchingPoseAxes(from: source))
        let edit = try target.matchingPoseAxes(from: source, mapping: [from: to])
        XCTAssertEqual(edit.matched, [to])
        XCTAssertThrowsError(try target.matchingPoseAxes(from: source, amount: .nan, mapping: [from: to]))
        XCTAssertThrowsError(try target.matchingPoseAxes(from: source, branch: from, mapping: [from: to]))
        XCTAssertThrowsError(try target.matchingPoseAxes(from: source, mapping: [from: to, source.joints[2].id: to]))
    }

    func testPoseUsesBothRestBasesWithOutOfOrderParents() throws {
        var source = SkeletonResource.makeTwoBoneRig()
        var target = SkeletonResource.makeTwoBoneRig()
        let sourceRoll = Quatd(axis: [0, 1, 0], angleDegrees: 35)
        let targetRoll = Quatd(axis: [0, 1, 0], angleDegrees: -70)
        let sourceTilt = Quatd(axis: [0, 0, 1], angleDegrees: 22)
        let targetTilt = Quatd(axis: [0, 0, 1], angleDegrees: 40)
        let delta = Quatd(axis: [1, 0, 0], angleDegrees: 80)
        source.joints[0].restLocalTransform.rotation = sourceRoll
        source.joints[1].restLocalTransform.rotation = sourceTilt
        target.joints[0].restLocalTransform.rotation = targetRoll
        target.joints[1].restLocalTransform.rotation = targetTilt
        source.recomputeInverseBindMatrices()
        target.recomputeInverseBindMatrices()
        var pose = source.joints[1].restLocalTransform
        pose.rotation = sourceTilt * delta
        source.poseOverrides[source.joints[1].id] = pose
        let elbow = target.joints[1].id
        source.joints.reverse()
        target.joints.reverse()
        let rig = try target.matchingPoseAxes(from: source, branch: elbow).rig
        let local = try XCTUnwrap(rig.poseOverrides[elbow])
        let applied = targetRoll * local.rotation * (targetRoll * targetTilt).inverse
        let expected = sourceRoll * pose.rotation * (sourceRoll * sourceTilt).inverse
        XCTAssertEqual(abs(Quatd.dot(applied, expected)), 1, accuracy: 1e-10)
    }
}
