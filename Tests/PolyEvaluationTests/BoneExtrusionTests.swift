import XCTest
import simd
import PolyCore
import PolyEvaluation

final class BoneExtrusionTests: XCTestCase {
    private struct Bone: Decodable {
        let name: String
        let parent: String?
        let connected: Bool
        let head, tail: SIMD3<Double>
        let rotation: SIMD4<Double>
        var q: Quatd { Quatd(xyzw: rotation).normalized()! }
        var length: Double { simd_distance(head, tail) }
    }
    private struct Sample: Decodable {
        let source: String
        let endpoint: BoneEndpoint
        let delta: SIMD3<Double>
        let twist: Double
        let inputs: [Bone]
        let result: Bone
    }
    private struct Report: Decodable { let samples: [Sample] }

    func testBlenderEndpointAndRoll() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Fixtures/Parity/ArmatureExtrude/reference.json")
        let fixture = try JSONDecoder().decode(Report.self, from: Data(contentsOf: file))
        XCTAssertEqual(fixture.samples.count, 9)
        var drift = 0.0, angle = 0.0
        for (index, sample) in fixture.samples.enumerated() {
            let a = sample.inputs[0], b = sample.inputs[1]
            let parent = JointNode(name: a.name, restLocalTransform: Transform(translation: a.head, rotation: a.q),
                                   boneLength: a.length)
            let local = b.connected ? SIMD3<Double>(0, a.length, 0) : a.q.inverse.rotate(b.head - a.head)
            let child = JointNode(name: b.name, parentJointID: parent.id,
                restLocalTransform: Transform(translation: local, rotation: a.q.inverse * b.q), boneLength: b.length)
            var rig = SkeletonResource(joints: [parent,child])
            try rig.repairBindMatrices()
            if b.connected { rig.rigAuthoring?.connectedJoints = [child.id] }
            let source = try XCTUnwrap(rig.joints.first { $0.name == sample.source })
            let new = try rig.extrudeBone(from: source.id, endpoint: sample.endpoint,
                                          delta: sample.delta, rollDegrees: sample.twist)
            let expected = sample.result
            XCTAssertEqual(new.name, expected.name)
            XCTAssertEqual(rig.isConnected(new.id), expected.connected)
            XCTAssertEqual(rig.joints.first { $0.id == new.parentJointID }?.name, expected.parent)
            let matrix = try XCTUnwrap(rig.restWorldMatrices()[new.id])
            let frame = try Transform.decompose(matrix: matrix)
            let head = frame.translation
            let tail = matrix.transformPoint([0,new.boneLength,0])
            let distance = max(simd_distance(head, expected.head), simd_distance(tail, expected.tail))
            let degrees = frame.rotation.angularDistanceDegrees(to: expected.q)
            XCTAssertLessThan(distance, 0.00001, "sample \(index)")
            XCTAssertLessThan(degrees, 0.001, "sample \(index)")
            drift = max(drift, distance)
            angle = max(angle, degrees)
        }
        print("Q19 extrusions=\(fixture.samples.count) maximum endpoint drift \(drift * 1000) mm, orientation \(angle) degrees")
    }

    func testExistingSkinAndAnimationAreUnchangedOnAppend() throws {
        var scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        var data = try XCTUnwrap(scene.objects[owner]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var rig = SkeletonResource.makeTwoBoneRig()
        let source = rig.joints[1].id
        rig.rigAuthoring = RigAuthoring(collections: [.init(name: "Arm", joints: [source])])
        rig.poseOverrides[rig.joints[0].id] = Transform(rotation: Quatd(axis: [0,0,1], angleDegrees: 17))
        _ = try rig.capturePose(name: "Start")
        scene.skeletons[rig.id] = rig
        data.skinBinding = .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        scene.objects[owner]?.kind = .mesh(data)
        var clip = AnimationClip(name: "Turn", endFrame: 12)
        clip.tracks = [.init(target: .jointRotation(rig.id,source), keyframes: [
            .init(tick: 0, value: .quat(.identity)),
            .init(tick: clip.endTick, value: .quat(.init(axis: [1,0,0], angleDegrees: 72)))
        ])]
        scene.clips[clip.id] = clip
        let history = TransactionHistory(initialSnapshot: scene)
        let edit = try scene.extrudeBone(skeletonID: rig.id, from: source, endpoint: .tail, delta: [0.4,0.2,0.5])
        XCTAssertTrue(history.commit(command: edit.command).isCommitted)
        let after = history.currentSnapshot
        XCTAssertEqual(after.clips, scene.clips)
        XCTAssertEqual(after.objects[owner]?.kind.meshData?.skinBinding, data.skinBinding)
        let added = try XCTUnwrap(after.skeletons[rig.id])
        XCTAssertEqual(Array(added.joints.dropLast()), rig.joints)
        XCTAssertEqual(added.rigAuthoring?.collections[0].joints, [source, edit.joint.id])
        XCTAssertEqual(added.rigAuthoring?.poses, rig.rigAuthoring?.poses)
        XCTAssertEqual(added.poseOverrides, rig.poseOverrides)
        XCTAssertEqual(added.rigAuthoring?.bindRevision, 1)
        let bind = try XCTUnwrap(added.restWorldMatrices()[edit.joint.id]) * edit.joint.inverseBindMatrix
        for i in 0..<4 { XCTAssertLessThan(simd_distance(bind[i], matrix_identity_double4x4[i]), 1e-12) }
        for frame in 0...12 {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: after, clipID: clip.id, frame: frame).pose
            let beforeRig = SkinningEvaluator.evaluateSkeleton(rig, pose: pose)
            let afterRig = SkinningEvaluator.evaluateSkeleton(added, pose: pose)
            for joint in rig.joints {
                XCTAssertEqual(beforeRig.jointWorldMatrices[joint.id], afterRig.jointWorldMatrices[joint.id])
            }
            for dqs in [false,true] {
                var binding = try XCTUnwrap(data.skinBinding)
                binding.useDualQuaternion = dqs
                func deform(_ skeleton: SkeletonResource, _ sample: EvaluatedSkeleton) -> String {
                    SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
                        shapeKeys: [], skinBinding: binding, evaluatedSkeleton: sample, pose: pose,
                        skeleton: skeleton).contentHashHex
                }
                XCTAssertEqual(deform(rig, beforeRig), deform(added, afterRig))
            }
        }
        XCTAssertFalse(history.commit(command: edit.command).isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), after.semanticHash())
    }

    func testConnectionSurvivesEditingAndMirroring() throws {
        var rig = SkeletonResource()
        let root = try rig.addBone(name: "Root.L", parent: nil, rest: .identity, length: 1)
        _ = try rig.addBone(name: "Offset.L", parent: root, rest: .init(translation: [5,0,0]), length: 0.5)
        let child = try rig.extrudeBone(from: root, endpoint: .tail, delta: [0.2,0.3,0], name: "Branch.L")
        try rig.editBone(root, name: "Root.L", parent: nil, rest: .identity, length: 1.8)
        let copy = try rig.mirrorBranch(root)
        XCTAssertTrue(rig.isConnected(try XCTUnwrap(copy[child.id])))
        let moved = try XCTUnwrap(rig.joints.first { $0.id == child.id })
        XCTAssertEqual(moved.restLocalTransform.translation, [0,1.8,0])
        var pose = EvaluatedPose()
        pose.jointTranslations[child.id] = [100,0,0]
        let evaluated = SkinningEvaluator.evaluateSkeleton(rig, pose: pose)
        let head = try XCTUnwrap(evaluated.jointWorldMatrices[child.id]).transformPoint(.zero)
        XCTAssertEqual(head, [0,1.8,0])
        XCTAssertEqual(evaluated.bones.first?.tailWorld, head)
        let original = rig
        XCTAssertThrowsError(try rig.reparentBone(child.id, to: nil))
        XCTAssertThrowsError(try rig.extrudeBone(from: root, endpoint: .tail, delta: .zero))
        XCTAssertThrowsError(try rig.extrudeBone(from: root, endpoint: .tail, delta: [0,1,0], name: "Root.L"))
        XCTAssertThrowsError(try rig.extrudeBone(from: JointID(), endpoint: .head, delta: [1,0,0]))
        XCTAssertThrowsError(try rig.extrudeBone(from: root, endpoint: .tail, delta: [.infinity,0,0]))
        XCTAssertEqual(rig, original)
        try rig.disconnectBone(child.id)
        try rig.reparentBone(child.id, to: nil)
        XCTAssertEqual(rig.restWorldMatrices()[child.id]?.transformPoint(.zero), head)
    }
}
