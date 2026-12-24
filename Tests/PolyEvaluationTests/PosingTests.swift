import XCTest
import PolyCore
@testable import PolyEvaluation
import simd

final class PosingTests: XCTestCase {
    private func human() throws -> SkeletonResource {
        try HumanRigMarkers(points: [.hips: [0, 0.95, 0], .spine: [0, 1.15, -0.01], .neck: [0, 1.5, -0.02], .shoulder: [0.18, 1.42, -0.02],
                                     .elbow: [0.42, 1.38, -0.04], .wrist: [0.66, 1.36, 0], .knee: [0.1, 0.5, 0.03], .ankle: [0.11, 0.09, -0.02]],
                            bounds: BoundingBox3d(min: [-0.85, 0, -0.15], max: [0.85, 1.8, 0.2])).skeleton(name: "Rig")
    }

    private func id(_ name: String, _ rig: SkeletonResource) throws -> JointID { try XCTUnwrap(rig.joints.first { $0.name == name }).id }
    private func head(_ name: String, _ rig: SkeletonResource, objects: [ObjectID: simd_double4x4] = [:]) throws -> SIMD3<Double> {
        let solved = SkinningEvaluator.evaluateSkeleton(rig, objectWorldMatrices: objects)
        XCTAssertNil(solved.failure)
        return try XCTUnwrap(solved.bones.first { $0.name == name }).headWorld
    }
    private func apply(_ change: PoseChange, to rig: SkeletonResource) throws -> SkeletonResource {
        var doc = DocumentSnapshot.makeEmpty()
        doc.skeletons[rig.id] = rig
        return try XCTUnwrap(DocumentReducer.apply(command: doc.poseCommand(change, skeletonID: rig.id, label: "Pose"), to: doc, selection: .init()).get().snapshot.skeletons[rig.id])
    }

    func testHumanRigGoalsLeaveTheRestPoseAlone() throws {
        let rig = try human(), rest = rig.restWorldMatrices()
        let solved = SkinningEvaluator.evaluateSkeleton(rig)
        XCTAssertNil(solved.failure)
        for bone in rig.joints {
            let a = try XCTUnwrap(rest[bone.id]), b = try XCTUnwrap(solved.jointWorldMatrices[bone.id])
            for k in 0..<4 { XCTAssertLessThan(simd_distance(a[k], b[k]), 1e-5, bone.name) }
        }
        // A straight limb also stays at rest.
        let straight = try HumanRigMarkers(points: [.hips: [0, 0.95, 0], .spine: [0, 1.15, 0], .neck: [0, 1.5, 0], .shoulder: [0.2, 1.4, 0],
            .elbow: [0.4, 1.4, 0], .wrist: [0.6, 1.4, 0], .knee: [0.1, 0.5, 0], .ankle: [0.11, 0.09, 0]],
            bounds: BoundingBox3d(min: [-0.85, 0, -0.15], max: [0.85, 1.8, 0.2])).skeleton(name: "Straight")
        let still = SkinningEvaluator.evaluateSkeleton(straight), before = straight.restWorldMatrices()
        for bone in straight.joints { XCTAssertLessThan(simd_distance(try XCTUnwrap(before[bone.id])[0], try XCTUnwrap(still.jointWorldMatrices[bone.id])[0]), 1e-4, bone.name) }
    }

    func testRotateTurnsSeveralBonesInWorldSpace() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.poseOverrides[rig.joints[0].id] = Transform(rotation: Quatd(axis: [0, 1, 0], angleDegrees: 35))
        let turn = Quatd(axis: [0, 0, 1], angleDegrees: 30)
        let drag = try PoseDrag(skeleton: rig, bones: [rig.joints[0].id, rig.joints[1].id])
        XCTAssertLessThan(simd_distance(drag.pivot, [0, 0.5, 0]), 1e-9)
        let next = try apply(drag.change(.rotate(turn)), to: rig)
        XCTAssertLessThan(simd_distance(try head("Lower", next), turn.rotate([0, 1, 0])), 1e-9)
        let direction = try head("End", next) - head("Lower", next)
        XCTAssertLessThan(simd_distance(direction, (turn * turn).rotate([0, 1, 0])), 1e-9)
        XCTAssertEqual(next.joints, rig.joints)
        XCTAssertEqual(next.rigAuthoring, rig.rigAuthoring)
    }

    func testDraggingTheEndSolvesTheChainAndFollowsBeyondReach() throws {
        let rig = try human(), hand = try id("Hand.L", rig), start = try head("Hand.L", rig)
        let drag = try PoseDrag(skeleton: rig, bones: [hand])
        let change = try drag.change(.move([-0.15, 0.1, 0.12]))
        XCTAssertEqual(change.bones, [:])
        XCTAssertEqual(change.goals.count, 1)
        XCTAssertLessThan(simd_distance(try head("Hand.L", apply(change, to: rig)), start + [-0.15, 0.1, 0.12]), 1e-6)
        let far = try apply(drag.change(.move([5, 0, 0])), to: rig)
        let shoulder = try head("Upper Arm.L", far)
        XCTAssertEqual(simd_distance(try head("Hand.L", far), shoulder), simd_distance(shoulder, try head("Forearm.L", far)) + simd_distance(try head("Forearm.L", far), try head("Hand.L", far)), accuracy: 1e-6)
        // Both hands at once, each with its own goal.
        XCTAssertEqual(try PoseDrag(skeleton: rig, bones: [hand, id("Hand.R", rig)]).change(.move([0, 0.1, 0])).goals.count, 2)
    }

    func testFollowChainWritesAPoseThatCanBeKeyed() throws {
        var rig = try human()
        rig.ikConstraints = []
        let hand = try id("Hand.L", rig), start = try head("Hand.L", rig)
        XCTAssertNotNil(try PoseDrag(skeleton: rig, bones: [hand]).refusal(for: .move(.zero)))
        XCTAssertThrowsError(try PoseDrag(skeleton: rig, bones: [hand]).change(.move([0, 0.1, 0]))) { XCTAssertTrue($0.localizedDescription.contains("connected")) }
        let change = try PoseDrag(skeleton: rig, bones: [hand], chain: 2).change(.move([-0.1, 0.15, 0.05]))
        XCTAssertEqual(Set(change.bones.keys), [try id("Upper Arm.L", rig), try id("Forearm.L", rig)])
        XCTAssertLessThan(simd_distance(try head("Hand.L", apply(change, to: rig)), start + [-0.1, 0.15, 0.05]), 1e-4)
        XCTAssertThrowsError(try PoseDrag(skeleton: rig, bones: [hand], chain: 99))
        let forearm = try id("Forearm.L", rig)
        rig.rigAuthoring?.constraints = [.init(jointID: forearm, channel: .rotation, space: .local, target: .identity)]
        XCTAssertTrue(try XCTUnwrap(PoseDrag(skeleton: rig, bones: [hand], chain: 2).refusal(for: .move(.zero))).contains("Forearm.L"))
    }

    func testRefusalsNameTheReason() throws {
        var rig = try human()
        let forearm = try id("Forearm.L", rig)
        XCTAssertTrue(try XCTUnwrap(PoseDrag(skeleton: rig, bones: [forearm]).refusal(for: .rotate(.identity))).contains("Hand IK.L"))
        XCTAssertNil(try PoseDrag(skeleton: rig, bones: [try id("Hand.L", rig)]).refusal(for: .rotate(.identity)))
        for i in rig.ikConstraints.indices { rig.ikConstraints[i].weight = 0 }
        XCTAssertNil(try PoseDrag(skeleton: rig, bones: [forearm]).refusal(for: .rotate(.identity)))
        rig.rigAuthoring?.constraints = [.init(jointID: forearm, channel: .rotation, space: .local, target: .identity)]
        XCTAssertNotNil(try PoseDrag(skeleton: rig, bones: [forearm]).refusal(for: .rotate(.identity)))
        XCTAssertNil(try PoseDrag(skeleton: rig, bones: [forearm]).refusal(for: .scale(.one)))
        rig.rigAuthoring?.constraints = []
        XCTAssertThrowsError(try PoseDrag(skeleton: rig, bones: []))
        XCTAssertThrowsError(try PoseDrag(skeleton: rig, bones: [forearm]).change(.scale([.nan, 1, 1])))
        let sized = try apply(PoseDrag(skeleton: rig, bones: [forearm]).change(.scale([1, 2, 0])), to: rig)
        XCTAssertEqual(sized.poseOverrides[forearm]?.scale, [1, 2, 1e-3])
    }

    func testKeyedScaleIsEvaluatedAndBaked() throws {
        let rig = SkeletonResource.makeTwoBoneRig(), bone = rig.joints[0].id
        var doc = DocumentSnapshot.makeEmpty()
        doc.skeletons[rig.id] = rig
        var clip = AnimationClip(name: "Grow", fps: 24, startFrame: 0, endFrame: 10)
        clip.tracks = [.init(target: .jointScale(rig.id, bone), keyframes: [.init(tick: 0, value: .vec3([1, 1, 1])), .init(tick: clip.tick(atFrame: 10), value: .vec3([1, 3, 1]))])]
        doc.clips[clip.id] = clip
        let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: clip.id, frame: 5)
        XCTAssertFalse(result.hasErrors)
        XCTAssertEqual(try XCTUnwrap(SkinningEvaluator.evaluateSkeleton(rig, pose: result.pose).bones[1].headWorld.y), 2, accuracy: 1e-9)
        let baked = try AnimationEvaluator.bakedAction(snapshot: doc, clipID: clip.id)
        let track = try XCTUnwrap(baked.tracks.first { $0.target == .jointScale(rig.id, bone) })
        XCTAssertEqual(track.keyframes.count, 11)
        XCTAssertFalse(baked.tracks.contains { $0.target == .jointScale(rig.id, rig.joints[1].id) })
        clip.tracks[0].keyframes[1].value = .vec3([1, -1, 1])
        XCTAssertTrue(AnimationEvaluator.validateClip(clip).contains { $0.severity == .error })
    }

    // MARK: - Trails

    func testTrailsMarkKeysAndStayBounded() throws {
        let rig = SkeletonResource.makeTwoBoneRig(), bone = rig.joints[0].id
        var doc = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        doc.skeletons[rig.id] = rig
        var clip = AnimationClip(name: "Swing", fps: 24, startFrame: 0, endFrame: 20_000)
        let end = clip.tick(atFrame: 20_000)
        clip.tracks = [
            .init(target: .jointRotation(rig.id, bone), keyframes: [.init(tick: 0, value: .quat(.identity)), .init(tick: end, value: .quat(.init(axis: [0, 0, 1], angleDegrees: 90)))]),
            .init(target: .objectTranslation(object), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: end / 2, value: .vec3([0, 5, 0])), .init(tick: end, value: .vec3([2, 0, 0]))])
        ]
        doc.clips[clip.id] = clip
        let before = doc.semanticHash()
        let trails = try MotionTrails.sample(doc, .init(subjects: [.object(object), .bone(rig.id, bone)], clipID: clip.id, range: 0...20_000, ghosts: [0, 10_000]))
        XCTAssertEqual(doc.semanticHash(), before)
        XCTAssertGreaterThan(trails.stride, 1)
        XCTAssertLessThanOrEqual(trails.paths[0].points.count, MotionTrails.maximumSamples + 1)
        XCTAssertEqual(trails.paths[0].frames.last, 20_000)
        XCTAssertEqual(trails.paths[0].keys.count, 3)
        XCTAssertEqual(trails.paths[0].keys[1].frame, 10_000, accuracy: 1e-6)
        XCTAssertLessThan(simd_distance(trails.paths[0].keys[1].point, [0, 5, 0]), 1e-9, "Keys are exact between coarse samples.")
        XCTAssertLessThan(simd_distance(try XCTUnwrap(trails.paths[1].points.last), [-1, 0, 0]), 1e-9)
        XCTAssertEqual(trails.ghosts.map(\.frame), [0, 10_000])
        XCTAssertGreaterThan(trails.ghosts[0].lines.count, 6)
        XCTAssertNotEqual(trails.ghosts[0].lines, trails.ghosts[1].lines)
        XCTAssertThrowsError(try MotionTrails.sample(doc, .init(subjects: [], clipID: clip.id, range: 0...1)))
        XCTAssertThrowsError(try MotionTrails.sample(doc, .init(subjects: [.object(ObjectID())], clipID: clip.id, range: 0...1)))
        XCTAssertThrowsError(try MotionTrails.sample(doc, .init(subjects: [.object(object)], clipID: clip.id, range: 0...1, ghosts: Array(0..<50))))
    }

    func testTrailsStopWhenCancelled() async throws {
        let rig = SkeletonResource.makeTwoBoneRig()
        var doc = DocumentSnapshot.makeEmpty()
        doc.skeletons[rig.id] = rig
        let clip = AnimationClip(name: "Still", fps: 24, startFrame: 0, endFrame: 400), scene = doc
        doc.clips[clip.id] = clip
        let full = doc
        _ = scene
        let task = Task { () throws -> MotionTrails in
            while !Task.isCancelled { await Task.yield() }
            return try MotionTrails.sample(full, .init(subjects: [.bone(rig.id, rig.joints[0].id)], clipID: clip.id, range: 0...400))
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("not cancelled") } catch { XCTAssertTrue(error is CancellationError) }
    }
}
