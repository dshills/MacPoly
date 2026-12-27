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
