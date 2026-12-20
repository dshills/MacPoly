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
