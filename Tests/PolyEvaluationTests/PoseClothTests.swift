@testable import PolyCore
import PolyAutomation
@testable import PolyEvaluation
import simd
import XCTest

/// Pushing, relaxing, carrying and keying a pose on a figure in a skirt or with braids. The cloth hangs anew and goes on swinging by itself.
final class PoseClothTests: XCTestCase {
    private struct Stage {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = ObjectID(), rig: SkeletonID, hips: JointID, cloth: Set<JointID>
        var clip = AnimationClip(name: "Bow", endFrame: 36)

        /// The hips lean far over, come halfway back and lean over again.
        init(braids: Bool = false) throws {
            func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            scene = try run(scene.characterCommand(CharacterBody(.hero, detail: braids ? .medium : .lowPoly), name: "Hero", objectID: hero, moves: .init(moves: [])).command, scene)
            rig = try XCTUnwrap(scene.skeletons.keys.first)
            let made = try braids ? scene.drawnHairCommand(.twinBraids, on: hero).command : scene.ruffleCommand(Ruffle(.waist).swinging(0.7, 0.35), on: hero).command
            scene = try run(HairMotion.adding(to: made, of: rig, in: scene), scene)
            let bones = try XCTUnwrap(scene.skeletons[rig]), body = try HumanBones(bones)
            hips = body.hips
            cloth = braids ? try XCTUnwrap(scene.hangingHair(on: rig)).bones : Set(bones.joints.filter { $0.name.hasPrefix("Cloth ") }.map(\.id))
            let rest = try XCTUnwrap(bones.joints.first { $0.id == hips }).restLocalTransform.rotation, own = clip, target = TrackTarget.jointRotation(rig, hips)
            clip.tracks = [AnimationTrack(target: target, keyframes: zip([0, 12, 24, 36], [0.0, 60, 20, 50]).map { frame, angle in
                Keyframe(tick: own.tick(atFrame: frame), value: .quat(rest * Quatd(axis: [1, 0, 0], angleDegrees: angle)), interpolation: .linear)
            })]
            scene = try run(HairMotion.settling(.createClip(clip: clip), in: scene), scene)
        }

        var targets: Set<TrackTarget> { Set(scene.poseTargets(of: scene.skeletons[rig]!, bones: Set(scene.skeletons[rig]!.joints.map(\.id)))) }
        func pose(_ frame: Int) -> EvaluatedPose { AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose }
        func swing(_ scene: DocumentSnapshot) -> [AnimationTrack] {
            (scene.clips[clip.id]?.tracks ?? []).filter { if case .jointRotation(rig, let bone) = $0.target { cloth.contains(bone) } else { false } }
        }
        func touches(_ command: DocumentCommand) -> Bool {
            switch command {
            case .batch(let parts, _): parts.contains(where: touches)
            case .insertKeyframe(_, let target, _, _): switch target { case .jointRotation(_, let bone), .jointTranslation(_, let bone), .jointScale(_, let bone): cloth.contains(bone); default: false }
            default: false
            }
        }

        /// What every edit has to do: leave the cloth to itself, and hang it as the new pose wants it, in the same step.
        func check(_ command: DocumentCommand, moves: Bool = true, _ what: String) throws {
            XCTAssertFalse(touches(command), "\(what) sets keys of the cloth.")
            let after = try DocumentReducer.apply(command: HairMotion.settling(command, in: scene), to: scene, selection: .init()).get().snapshot
            let old = swing(scene), new = swing(after)
            XCTAssertEqual(new.count, old.count, what)
            XCTAssertTrue(new.allSatisfy(\.isSwing), "\(what) stops the swing.")
            if moves { XCTAssertNotEqual(new.map(\.keyframes), old.map(\.keyframes), "\(what) leaves the cloth as it was.") }
            XCTAssertNil(try HairMotion.command(for: rig, in: after), "\(what) leaves something to settle.")
        }
    }

    func testTheSkirtHangsAnewAfterEveryPoseTool() throws { try poseTools(Stage()) }
    func testBraidsHangAnewAfterEveryPoseTool() throws { try poseTools(Stage(braids: true)) }

    private func poseTools(_ stage: Stage) throws {
        let scene = stage.scene, id = stage.clip.id, now = stage.clip.tick(atFrame: 12), targets = stage.targets
        XCTAssertFalse(stage.cloth.isEmpty)
        XCTAssertFalse(stage.swing(scene).isEmpty)
        XCTAssertTrue(stage.swing(scene).allSatisfy(\.isSwing))
        let current = scene.keyValues(of: targets, in: stage.pose(12))
        for (amount, name) in [(-1.0, "Relax"), (0.5, "Push")] {
            try stage.check(scene.poseShapingCommand(clipID: id, tick: now, targets: targets, amount: amount, current: current), name)
        }
        // The next key is the next pose of the body, not the next frame of the cloth.
        let carry = try scene.poseCarry(clipID: id, tick: now, targets: targets, reach: .nextKey, current: current)
        XCTAssertEqual([carry.keys, carry.poses], [1, 1])
        try stage.check(carry.command, "Carry Forward")
        try stage.check(scene.poseCarry(clipID: id, tick: now, targets: targets, reach: .allLater, current: current).command, "Carry to all")
        try stage.check(scene.inBetweenCommand(clipID: id, tick: stage.clip.tick(atFrame: 18), targets: targets, amount: 0.9), "In-Between")
    }

    /// With Auto Key, a pasted or reset pose of all bones reaches the body only. Posing the cloth itself is a choice, and is kept.
    func testAWholePoseWithAutoKeyLeavesTheSwingAlone() throws {
        let stage = try Stage(), scene = stage.scene, id = stage.clip.id, tick = stage.clip.tick(atFrame: 6), rig = try XCTUnwrap(scene.skeletons[stage.rig])
        let now = PoseDrag.locals(of: rig, pose: stage.pose(6)), all = PoseChange(bones: Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.restLocalTransform) }))
        try stage.check(scene.poseCommand(all, skeletonID: stage.rig, current: now, keys: .init(clipID: id, tick: tick), activeClip: id, label: "Reset All Bones"), "Reset with Auto Key")
        let bone = try XCTUnwrap(stage.cloth.sorted().first)
        var turned = try XCTUnwrap(now[bone])
        turned.rotation = turned.rotation * Quatd(axis: [1, 0, 0], angleDegrees: 30)
        XCTAssertTrue(stage.touches(try scene.poseCommand(.init(bones: [bone: turned]), skeletonID: stage.rig, current: now, keys: .init(clipID: id, tick: tick), activeClip: id, label: "Pose Bones")))
    }

    /// The figure plays its own animation beside the one on stage. Its rule becomes keys there, or in its own animation too, and what hangs on it goes on swinging.
    func testTurnIntoKeysKeepsTheSwing() throws {
        for (braids, others) in [(false, true), (false, false), (true, false)] {
            let stage = try Stage(braids: braids), what = "\(braids ? "Braids" : "Skirt"), \(others ? "all animations" : "only this one")"
            var scene = stage.scene
            func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            let street = AnimationClip(name: "Street", endFrame: 36), ball = SceneObject(name: "Ball", collectionID: scene.rootCollectionID, transform: Transform(translation: [2, 1.5, 2]), kind: .empty)
            try run(.batch(commands: [.createClip(clip: street), .addObject(object: ball)], label: "Street"))
            var rig = try XCTUnwrap(scene.skeletons[stage.rig])
            rig.carrier?.clipID = stage.clip.id
            XCTAssertEqual(rig.carrier?.clipID, stage.clip.id)
            try rig.setRelation(BoneRelation(jointID: HumanBones(rig).head, kind: .dampedTrack(target: .object(ball.id), axis: .posY)))
            scene.skeletons[rig.id] = rig
            scene.renderSettings.activeClipID = street.id
            let made = try MotionKeys.make([.bones(rig.id)], in: scene, options: .init(clipID: street.id, otherClips: others))
            try run(HairMotion.settling(made.command, in: scene))
            // With all animations, the own one gets the keys, and the stage needs none.
            let home = others ? stage.clip : street
            XCTAssertEqual(made.clips.map(\.clipID), [home.id], what)
            func hanging() -> [AnimationTrack] {
                (scene.clips[home.id]?.tracks ?? []).filter { if case .jointRotation(rig.id, let bone) = $0.target { stage.cloth.contains(bone) } else { false } }
            }
            let before = hanging()
            XCTAssertFalse(before.isEmpty, what)
            XCTAssertTrue(before.allSatisfy(\.isSwing), "\(what): Turn into Keys stops the swing.")
            XCTAssertEqual(scene.swingingBones(of: rig.id, clipID: home.id), stage.cloth, what)
            // A later pose still takes along what hangs.
            let next = DocumentCommand.insertKeyframe(clipID: home.id, target: .jointRotation(rig.id, stage.hips),
                                                      keyframe: Keyframe(tick: home.tick(atFrame: 18), value: .quat(Quatd(axis: [1, 0, 0], angleDegrees: 80)), interpolation: .linear), replaceExisting: true)
            try run(HairMotion.settling(next, in: scene))
            XCTAssertNotEqual(hanging().map(\.keyframes), before.map(\.keyframes), what)
            XCTAssertTrue(hanging().allSatisfy(\.isSwing), what)
        }
    }

    func testKeySetsLeaveTheSwingAlone() throws {
        let stage = try Stage(), scene = stage.scene, id = stage.clip.id, tick = stage.clip.tick(atFrame: 6), whole = KeySelection(rig: stage.rig)
        for choice in [KeyChoice.wholePose, .onlyKeyed] {
            try stage.check(scene.keyCommand(for: choice, selection: whole, clipID: id, tick: tick, pose: stage.pose(6)).command, moves: false, "\(choice)")
        }
        XCTAssertEqual(try scene.keyTargets(for: .onlyKeyed, selection: whole, clipID: id), [.jointRotation(stage.rig, stage.hips)])
        XCTAssertEqual(scene.swingingBones(of: stage.rig, clipID: id), stage.cloth)
        // Also before the animation has any keys.
        XCTAssertTrue(try scene.keyTargets(for: .wholePose, selection: whole, clipID: nil).allSatisfy { if case .jointRotation(_, let bone) = $0 { !stage.cloth.contains(bone) } else { true } })
    }

    func testClothAloneIsRefusedWithTheReasonAndClothKeyedByHandStaysWithThePerson() throws {
        let stage = try Stage(), id = stage.clip.id, now = stage.clip.tick(atFrame: 12), bone = try XCTUnwrap(stage.cloth.sorted().first), target = TrackTarget.jointRotation(stage.rig, bone)
        XCTAssertTrue(try XCTUnwrap(stage.scene.poseShapingRefusal(clipID: id, tick: now, targets: [target])).contains("swing by themselves"))
        XCTAssertThrowsError(try stage.scene.poseCarry(clipID: id, tick: now, targets: [target], reach: .nextKey, current: [:]))
        var byHand = stage.scene
        let track = try XCTUnwrap(byHand.clips[id]?.tracks.firstIndex { $0.target == target })
        let last = try XCTUnwrap(byHand.clips[id]?.tracks[track].keyframes.indices.last)
        byHand.clips[id]?.tracks[track].keyframes[last].value = .quat(Quatd(axis: [1, 0, 0], angleDegrees: 25))
        XCTAssertEqual(byHand.swingingBones(of: stage.rig, clipID: id), [])
        XCTAssertNil(byHand.poseShapingRefusal(clipID: id, tick: now, targets: [target]))
    }
}
