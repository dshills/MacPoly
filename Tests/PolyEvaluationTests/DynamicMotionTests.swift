import Foundation
import PolyCore
import PolyEvaluation
import simd
import XCTest

final class DynamicMotionTests: XCTestCase {
    private func example(fps: Int = 30, layered: Bool = false) -> (DocumentSnapshot, SkeletonResource, AnimationClip) {
        var scene = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig(upperLength: 0.1, lowerLength: 0.08)
        scene.skeletons[rig.id] = rig
        let points: [(Double, Double)] = [(0,0), (0.5,0), (1,0.18), (2,0.18), (2.5,0), (3.5,0)]
        let keys = points.map { Keyframe(tick: TimeClock.secondsToTicks($0.0), value: .vec3([$0.1,0,0]), interpolation: .linear) }
        var clip = AnimationClip(name: "Stop", fps: fps, endFrame: Int(3.5 * Double(fps)), tracks: [
            AnimationTrack(target: .jointTranslation(rig.id, rig.joints[0].id), keyframes: keys)])
        scene.clips[clip.id] = clip
        if layered {
            clip = AnimationClip(name: "Layered", fps: fps, endFrame: clip.endFrame,
                                 action: .init(layers: [.init(name: "Base", strips: [.init(clip: clip)])]))
            scene.clips[clip.id] = clip
        }
        return (scene, rig, clip)
    }

    func testBlockedContactReportsClipFrameAndControl() throws {
        let (scene, rig, clip) = example()
        let parent = rig.joints[1].id, tip = rig.joints[2]
        let blocked = DynamicMotion.Control(tip.id, colliders: [.init(parent, parent, radius: 1)])
        XCTAssertThrowsError(try DynamicMotion(scene: scene, rigID: rig.id, clipID: clip.id, controls: [blocked])) { error in
            guard case PolyCoreError.invalidOperation(let message) = error else {
                return XCTFail("Expected a contact diagnostic, got \(error)")
            }
            XCTAssertTrue(message.contains(tip.name))
            XCTAssertTrue(message.contains("collider 1"))
            XCTAssertTrue(message.contains("frame 0.000"))
        }
    }

    func testSourceTimingAndBake() throws {
        var reference = [Double]()
        for fps in [24, 30, 60] {
            for layers in [false, true] {
                let (scene, rig, clip) = example(fps: fps, layered: layers)
                let tip = rig.joints[2].id
                let motion = try DynamicMotion(scene: scene, rigID: rig.id, clipID: clip.id, controls: [.init(tip)])
                let command = try motion.baked(in: scene)
                let result = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
                let copy = try XCTUnwrap(result.renderSettings.activeClipID)
                XCTAssertNotEqual(copy, clip.id)
                XCTAssertEqual(result.clips[clip.id], clip)
                var measured = [Double]()
                for frame in (0...clip.endFrame).reversed() {
                    let tick = clip.tick(atFrame: frame)
                    let pose = AnimationEvaluator.evaluate(snapshot: result, clipID: copy, tick: tick)
                    let x = try XCTUnwrap(motion.transforms(at: tick)[tip]).translation.x
                    XCTAssertEqual(try XCTUnwrap(pose.jointTranslations[tip]).x, x, accuracy: 1e-7)
                    let old = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, tick: tick)
                    XCTAssertEqual(pose.jointTranslations[rig.joints[0].id], old.jointTranslations[rig.joints[0].id])
                }
                for i in 0...420 {
                    let t = TimeClock.secondsToTicks(Double(i) / 120)
                    measured.append(try XCTUnwrap(motion.transforms(at: t)[tip]).translation.x)
                }
                XCTAssertGreaterThan(measured[128], 0.004)
                if reference.isEmpty { reference = measured }
                for (a,b) in zip(measured, reference) { XCTAssertEqual(a, b, accuracy: 0.00001) }
                XCTAssertThrowsError(try DynamicMotion(scene: result, rigID: rig.id, clipID: copy, controls: [.init(tip)]))
            }
        }
    }

    func testEditableRebakePreservesManualEditsAndRevision() throws {
        let (scene, rig, clip) = example()
        let tip = rig.joints[2].id
        func redo(_ s: DocumentSnapshot, _ id: ClipID) throws -> DocumentSnapshot {
            let command = try DynamicMotion.bakeCommand(in: s, rigID: rig.id, clipID: id, joint: tip, settings: .init())
            return try DocumentReducer.apply(command: command, to: s, selection: .init()).get().snapshot
        }
        var first = try redo(scene, clip.id)
        let firstID = try XCTUnwrap(first.renderSettings.activeClipID)
        let second = try redo(first, firstID)
        let secondID = try XCTUnwrap(second.renderSettings.activeClipID)
        XCTAssertEqual(second.clips[firstID], first.clips[firstID])
        XCTAssertEqual(second.clips[firstID]?.tracks.count, second.clips[secondID]?.tracks.count)
        XCTAssertEqual(second.skeletons[rig.id]?.bodyDynamics?.count, 1)
        let i = try XCTUnwrap(first.clips[firstID]?.tracks.firstIndex { $0.target == .jointTranslation(rig.id, tip) })
        first.clips[firstID]?.tracks[i].keyframes[10].value = .vec3([0.01,0,0])
        XCTAssertThrowsError(try redo(first, firstID))
    }

    func testIndependentSnapshotsLayeredIKAndHistory() throws {
        let (initial, skeleton, clip) = example(layered: true)
        var scene = initial, rig = skeleton
        // The spring is an extra child of the IK elbow, outside the chain.
        let free = JointNode(name: "Attachment", parentJointID: rig.joints[1].id,
                             restLocalTransform: Transform(translation: [0.02, 0.04, 0]))
        rig.joints.append(free)
        rig.recomputeInverseBindMatrices()
        rig.ikConstraints = [.init(endEffectorJointID: rig.joints[2].id, targetWorldPosition: [0.08, 0.11, 0],
                                   poleTargetPosition: [0, 0, 0.2])]
        scene.skeletons[rig.id] = rig
        var response = DynamicBone()
        func solve(_ doc: DocumentSnapshot) throws -> [SIMD3<Double>] {
            let m = try DynamicMotion(scene: doc, rigID: rig.id, clipID: clip.id,
                                      controls: [.init(free.id, settings: response)])
            return try (0...210).map { sample in
                try XCTUnwrap(m.transforms(at: TimeClock.secondsToTicks(Double(sample) / 60))[free.id]).translation
            }
        }
        let expected = try solve(scene)
        var edited = scene
        edited.skeletons[rig.id]?.ikConstraints[0].targetWorldPosition = [-0.07, 0.12, 0.04]
        let changed = try solve(edited)
        XCTAssertNotEqual(changed, expected)
        var retimed = scene
        retimed.clips[clip.id]?.action?.layers[0].strips[0].reversed = true
        XCTAssertNotEqual(try solve(retimed), expected)
        var other = DocumentSnapshot.makeEmpty()
        other.skeletons = edited.skeletons
        other.clips = edited.clips
        XCTAssertNotEqual(other.documentID, scene.documentID)
        XCTAssertEqual(try solve(other), changed)
        XCTAssertEqual(try solve(scene), expected)
        response.support = 1
        XCTAssertTrue(try solve(scene).allSatisfy { $0 == free.restLocalTransform.translation })
        response.support = 0
        let command = try DynamicMotion.bakeCommand(in: scene, rigID: rig.id, clipID: clip.id,
                                                    joint: free.id, settings: response)
        let history = TransactionHistory(initialSnapshot: scene)
        try history.beginPreview(label: "Dynamics").get()
        _ = try history.updatePreview(command: command).get()
        XCTAssertNotNil(history.effectiveSnapshot.skeletons[rig.id]?.bodyDynamics)
        history.cancelPreview()
        XCTAssertNil(history.effectiveSnapshot.skeletons[rig.id]?.bodyDynamics)
        let request = history.request
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let baked = history.currentSnapshot
        let id = try XCTUnwrap(baked.renderSettings.activeClipID)
        let ticks = (0...210).map { ($0 * 53) % 211 }
        for sample in ticks + ticks.reversed() {
            let tick = TimeClock.secondsToTicks(Double(sample) / 60)
            let pose = AnimationEvaluator.evaluate(snapshot: baked, clipID: id, tick: tick)
            XCTAssertLessThan(simd_distance(try XCTUnwrap(pose.jointTranslations[free.id]), expected[sample]), 0.00001)
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.clips, scene.clips)
        XCTAssertNil(history.currentSnapshot.skeletons[rig.id]?.bodyDynamics)
        // Undo intentionally restores the prior revision. Asynchronous
        // publishers must use the request serial, not just that revision.
        XCTAssertEqual(history.currentSnapshot.revision, scene.revision)
        XCTAssertFalse(history.accepts(request))
        XCTAssertFalse(TransactionHistory(initialSnapshot: scene).accepts(request))
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.clips, baked.clips)
        XCTAssertEqual(history.currentSnapshot.skeletons[rig.id]?.bodyDynamics, baked.skeletons[rig.id]?.bodyDynamics)
    }

    func testProtectionAndCancellation() throws {
        var (scene, rig, clip) = example()
        let tip = rig.joints[2].id
        func solve() throws -> DynamicMotion {
            try DynamicMotion(scene: scene, rigID: rig.id, clipID: clip.id, controls: [.init(tip)])
        }
        let result = try solve()
        XCTAssertThrowsError(try DynamicMotion(scene: scene, rigID: rig.id, clipID: clip.id, controls: [.init(tip)], cancelled: { true }))
        scene.revision += 1
        XCTAssertThrowsError(try result.baked(in: scene))
        rig.rigAuthoring = RigAuthoring(lockedJoints: [tip])
        scene.skeletons[rig.id] = rig
        XCTAssertThrowsError(try solve())
        rig.rigAuthoring = nil
        rig.poseOverrides[tip] = .identity
        scene.skeletons[rig.id] = rig
        XCTAssertThrowsError(try solve())
    }
}
