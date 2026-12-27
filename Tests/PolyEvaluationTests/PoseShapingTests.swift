import PolyCore
import PolyAutomation
@testable import PolyEvaluation
import simd
import XCTest

final class PoseShapingTests: XCTestCase {
    /// An arm of three bones with keys at frames 0, 12, 24 and 36, a crate and a face.
    private struct Stage {
        var doc = DocumentSnapshot.makeEmpty()
        var clip = AnimationClip(name: "Wave", endFrame: 48)
        let rig: SkeletonResource
        let bones: [JointID]
        let crate: ObjectID, face: ObjectID, smile = ShapeKeyID()

        static func turn(_ degrees: Double) -> KeyframeValue { .quat(Quatd(axis: [0, 0, 1], angleDegrees: degrees)) }

        init(angles: [Double] = [0, 40, 20, 60]) throws {
            let root = JointNode(name: "Upper"), middle = JointNode(name: "Lower", parentJointID: root.id, restLocalTransform: Transform(translation: [0, 1, 0]))
            let hand = JointNode(name: "Hand", parentJointID: middle.id, restLocalTransform: Transform(translation: [0, 1, 0]))
            rig = SkeletonResource(name: "Arm", joints: [root, middle, hand])
            bones = [root.id, middle.id, hand.id]
            let mesh = MeshID(), topology = MeshHandle.cube(id: mesh, size: .one)
            doc.meshes[mesh] = topology
            let key = ShapeKey(id: smile, name: "Smile", weight: 0.25)
            let box = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, transform: Transform(translation: [1, 2, 3], scale: [2, 2, 2]), kind: .mesh(.init(meshID: mesh)))
            let head = SceneObject(name: "Head", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh, shapeKeys: [key])))
            (crate, face) = (box.id, head.id)
            doc.objects = [box.id: box, head.id: head]
            doc.objectOrder = [box.id, head.id]
            doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
            doc.skeletons[rig.id] = rig
            let own = clip
            clip.tracks = bones.map { bone in
                AnimationTrack(target: .jointRotation(rig.id, bone), keyframes: zip([0, 12, 24, 36], angles).map { Keyframe(tick: own.tick(atFrame: $0), value: Self.turn($1), interpolation: .linear) })
            }
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
        }

        func tick(_ frame: Int) -> Int64 { clip.tick(atFrame: frame) }
        func pose(_ frame: Int, in scene: DocumentSnapshot? = nil) -> EvaluatedPose { AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene ?? doc, clipID: clip.id, tick: tick(frame)).pose }
        func angle(_ frame: Int, bone: Int = 0, in scene: DocumentSnapshot) -> Double {
            // An unkeyed turn is stored on the rig, outside the animation channels.
            guard let skeleton = scene.skeletons[rig.id],
                  let local = PoseDrag.locals(of: skeleton, pose: pose(frame, in: scene))[bones[bone]] else {
                XCTFail("Missing bone in the evaluated pose")
                return .nan
            }
            let q = local.rotation.ensuredSignContinuity(relativeTo: .identity)
            return 2 * atan2(q.z, q.w) * 180 / .pi
        }
        func shaped(_ amount: Double, frame: Int, bones chosen: Set<JointID>? = nil) throws -> DocumentSnapshot {
            let targets = Set(doc.poseTargets(of: rig, bones: chosen ?? Set(bones)))
            let command = try doc.poseShapingCommand(clipID: clip.id, tick: tick(frame), targets: targets, amount: amount, current: doc.keyValues(of: targets, in: pose(frame)))
            return try run(command, on: doc)
        }
        func run(_ command: DocumentCommand, on scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        func carry(_ reach: DocumentSnapshot.PoseReach, frame: Int) throws -> DocumentSnapshot.PoseCarry {
            let targets = Set(doc.poseTargets(of: rig, bones: Set(bones)))
            return try doc.poseCarry(clipID: clip.id, tick: tick(frame), targets: targets, reach: reach, current: doc.keyValues(of: targets, in: pose(frame)))
        }
    }

    /// Around frame 12 the keys are 0 and 20, so the blend is 10 and the pose, 40, is 30 away from it.
    func testRelaxAndPushMeetInThePoseAsItIs() throws {
        let stage = try Stage()
        for (amount, angle) in [(-1.0, 10.0), (-0.5, 25), (-0.001, 39.97), (0.001, 40.03), (0.5, 55), (1, 70)] {
            let after = try stage.shaped(amount, frame: 12)
            XCTAssertEqual(stage.angle(12, in: after), angle, accuracy: 1e-6, "\(amount)")
            for other in [0, 24, 36] { XCTAssertEqual(stage.angle(other, in: after), stage.angle(other, in: stage.doc), accuracy: 1e-9) }
            XCTAssertEqual(after.clips[stage.clip.id]?.tracks.map(\.keyframes.count), [4, 4, 4])
        }
        XCTAssertThrowsError(try stage.shaped(0, frame: 12)) { XCTAssertTrue($0 is PoseUnchanged) }
        XCTAssertThrowsError(try stage.shaped(1.5, frame: 12))
    }

    func testOnlyTheChosenBonesChangeAndEasingStays() throws {
        var stage = try Stage()
        let key = try XCTUnwrap(stage.doc.clips[stage.clip.id]?.tracks[1].keyframes[1])
        stage.doc.clips[stage.clip.id]?.tracks[1].keyframes[1].interpolation = .step
        let after = try stage.shaped(1, frame: 12, bones: [stage.bones[1]])
        XCTAssertEqual(stage.angle(12, bone: 0, in: after), 40, accuracy: 1e-9)
        XCTAssertEqual(stage.angle(12, bone: 1, in: after), 70, accuracy: 1e-6)
        let now = try XCTUnwrap(after.clips[stage.clip.id]?.tracks[1].keyframes[1])
        XCTAssertEqual(now.id, key.id)
        XCTAssertEqual(now.interpolation, .step)
    }

    func testOneNeighbourIsUsedAndNoneIsRefusedWithTheReason() throws {
        let stage = try Stage()
        XCTAssertEqual(stage.angle(36, in: try stage.shaped(-1, frame: 36)), 20, accuracy: 1e-6, "Only the key before.")
        XCTAssertEqual(stage.angle(0, in: try stage.shaped(1, frame: 0)), -40, accuracy: 1e-6, "Only the key after.")
        var lone = stage
        for i in 0..<3 { lone.doc.clips[lone.clip.id]?.tracks[i].keyframes.removeSubrange(1...) }
        let targets = Set(lone.doc.poseTargets(of: lone.rig, bones: Set(lone.bones)))
        XCTAssertTrue(try XCTUnwrap(lone.doc.poseShapingRefusal(clipID: lone.clip.id, tick: 0, targets: targets)).contains("another pose"))
        XCTAssertThrowsError(try lone.shaped(0.5, frame: 0))
        lone.doc.clips[lone.clip.id]?.tracks = []
        XCTAssertTrue(try XCTUnwrap(lone.doc.poseShapingRefusal(clipID: lone.clip.id, tick: 0, targets: targets)).contains("no keys yet"))
    }

    /// Between keys, the slider works on the pose that plays there and adds a key.
    func testBetweenKeysItAddsOne() throws {
        let stage = try Stage(angles: [0, 40, 40, 0]), after = try stage.shaped(-1, frame: 18)
        XCTAssertEqual(after.clips[stage.clip.id]?.tracks[0].keyframes.count, 5)
        XCTAssertEqual(stage.angle(18, in: after), 40, accuracy: 1e-6)
    }

    func testTurnsTakeTheShortWayAndNeverFlip() throws {
        // 170 and -170 degrees lie 20 apart. The blend is 180, not 0.
        let across = try Stage(angles: [170, 175, -170, 0]), relaxed = try across.shaped(-1, frame: 12)
        XCTAssertEqual(abs(across.angle(12, in: relaxed)), 180, accuracy: 1e-5)
        // 150 degrees away from its neighbours cannot double. It stops before half a turn, on the same side.
        let far = try Stage(angles: [0, 150, 0, 0])
        var last = 150.0
        for step in 1...10 {
            let angle = far.angle(12, in: try far.shaped(Double(step) / 10, frame: 12))
            XCTAssertGreaterThanOrEqual(angle, last - 1e-6)
            XCTAssertLessThan(angle, 180)
            last = angle
        }
    }

    func testSizesNeverPassThroughNothing() throws {
        var stage = try Stage()
        let bone = stage.bones[0], clip = stage.clip, rig = stage.rig.id
        stage.doc.clips[clip.id]?.tracks.append(AnimationTrack(target: .jointScale(rig, bone), keyframes: [
            Keyframe(tick: 0, value: .vec3([4, 1, 1])), Keyframe(tick: clip.tick(atFrame: 12), value: .vec3([1, 1, 2])), Keyframe(tick: clip.tick(atFrame: 24), value: .vec3([4, 1, 1]))]))
        let size = try XCTUnwrap(stage.pose(12, in: try stage.shaped(1, frame: 12)).jointScales[bone])
        XCTAssertLessThan(simd_distance(size, [0.25, 1, 4]), 1e-9, "A quarter again, and twice again: \(size)")
    }

    func testCarryForwardSaysHowManyKeysAndKeepsTheTiming() throws {
        let stage = try Stage(), start = stage.doc.clips[stage.clip.id]?.tracks.map { $0.keyframes.map(\.tick) }
        for (reach, keys, poses, angles) in [(DocumentSnapshot.PoseReach.nextKey, 3, 1, [40.0, 60]), (.allLater, 6, 2, [40, 40]), (.through(tick: stage.tick(30)), 3, 1, [40, 60])] {
            let carry = try stage.carry(reach, frame: 12)
            XCTAssertEqual([carry.keys, carry.poses], [keys, poses])
            let after = try stage.run(carry.command, on: stage.doc)
            XCTAssertEqual([24, 36].map { stage.angle($0, in: after).rounded() }, angles)
            XCTAssertEqual(stage.angle(0, in: after), 0, accuracy: 1e-9)
            XCTAssertEqual(after.clips[stage.clip.id]?.tracks.map { $0.keyframes.map(\.tick) }, start)
        }
        XCTAssertThrowsError(try stage.carry(.nextKey, frame: 36)) { XCTAssertTrue($0.localizedDescription.contains("no later key")) }
        XCTAssertThrowsError(try stage.carry(.through(tick: stage.tick(20)), frame: 12)) { XCTAssertTrue($0.localizedDescription.contains("up to that frame")) }
    }

    func testCarryingALongAnimationStaysQuick() throws {
        var stage = try Stage(), joints = stage.rig.joints
        for i in 0..<57 { joints.append(JointNode(name: "Bone \(i)", parentJointID: joints.last?.id, restLocalTransform: Transform(translation: [0, 0.1, 0]))) }
        let rig = SkeletonResource(id: stage.rig.id, name: "Long", joints: joints), clip = stage.clip
        stage.doc.skeletons[rig.id] = rig
        stage.doc.clips[clip.id]?.tracks = joints.map { joint in
            AnimationTrack(target: .jointRotation(rig.id, joint.id), keyframes: (0..<41).map { Keyframe(tick: clip.tick(atFrame: $0), value: Stage.turn(Double($0 % 7) + 1)) })
        }
        let targets = Set(stage.doc.poseTargets(of: rig, bones: Set(joints.map(\.id)))), clock = ContinuousClock()
        let current = stage.doc.keyValues(of: targets, in: stage.pose(0))
        var carry: DocumentSnapshot.PoseCarry?
        let count = try clock.measure { carry = try stage.doc.poseCarry(clipID: clip.id, tick: 0, targets: targets, reach: .allLater, current: current) }
        let apply = try clock.measure { _ = try stage.run(try XCTUnwrap(carry).command, on: stage.doc) }
        print("MOTIONKEYS carry \(carry?.keys ?? 0) keys: count \(count), apply \(apply)")
        let shape = try clock.measure {
            _ = try stage.run(try stage.doc.poseShapingCommand(clipID: clip.id, tick: clip.tick(atFrame: 20), targets: targets, amount: 0.4, current: current), on: stage.doc)
        }
        print("MOTIONKEYS one step of the slider over \(joints.count) bones: \(shape)")
        XCTAssertLessThan(apply, .seconds(20))
    }

    // MARK: Key sets

    func testReadyMadeSetsRecordWhatTheySay() throws {
        let stage = try Stage(), crate = KeySelection(objects: [stage.crate]), arm = KeySelection(rig: stage.rig.id, bones: [stage.bones[1]])
        func targets(_ choice: KeyChoice, _ selection: KeySelection) throws -> Set<TrackTarget> { Set(try stage.doc.keyTargets(for: choice, selection: selection, clipID: stage.clip.id)) }
        XCTAssertEqual(try targets(.standard, crate), [.objectTranslation(stage.crate), .objectRotation(stage.crate), .objectScale(stage.crate)])
        XCTAssertEqual(try targets(.position, crate), [.objectTranslation(stage.crate)])
        XCTAssertEqual(try targets(.rotation, arm), [.jointRotation(stage.rig.id, stage.bones[1])])
        XCTAssertEqual(try targets(.wholePose, arm).filter { if case .jointRotation = $0 { true } else { false } }.count, 3)
        XCTAssertEqual(try targets(.face, .init(objects: [stage.crate, stage.face])), [.shapeKeyWeight(stage.face, stage.smile)])
        XCTAssertEqual(try targets(.onlyKeyed, arm), [.jointRotation(stage.rig.id, stage.bones[1])])
        for (choice, selection, word) in [(KeyChoice.face, crate, "shape keys"), (.onlyKeyed, crate, "yet"), (.wholePose, crate, "character"), (.position, KeySelection(), "Select"),
                                          (.rotation, KeySelection(rig: stage.rig.id), "Click a bone"), (.own(UUID()), crate, "no longer")] {
            XCTAssertThrowsError(try targets(choice, selection)) { XCTAssertTrue($0.localizedDescription.contains(word), $0.localizedDescription) }
        }
    }

    func testKeyingASetIsOneStepAndLeavesTheRestAlone() throws {
        let stage = try Stage(), result = try stage.doc.keyCommand(for: .position, selection: .init(objects: [stage.crate]), clipID: stage.clip.id, tick: stage.tick(6), pose: stage.pose(6))
        XCTAssertEqual(result.command.undoLabel, "Key Position")
        let after = try stage.run(result.command, on: stage.doc)
        XCTAssertEqual(after.clips[stage.clip.id]?.tracks.count, 4)
        XCTAssertEqual(after.clips[stage.clip.id]?.tracks.last?.keyframes.map(\.value), [.vec3([1, 2, 3])])
        let pose = try stage.doc.keyCommand(for: .wholePose, selection: .init(rig: stage.rig.id), clipID: stage.clip.id, tick: stage.tick(6), pose: stage.pose(6))
        XCTAssertFalse(pose.targets.contains { if case .jointScale = $0 { true } else { false } }, "Bones at their own size need no keys for it.")
        XCTAssertEqual(stage.angle(6, in: try stage.run(pose.command, on: stage.doc)), 20, accuracy: 1e-6)
    }

    func testOwnSetsAreKeptAndLoseWhatIsDeleted() throws {
        let stage = try Stage(), plain = stage.doc.semanticHash()
        var scene = stage.doc
        let mixed = KeySet(name: " Crate and Smile ", targets: [.objectTranslation(stage.crate), .shapeKeyWeight(stage.face, stage.smile)]), arm = KeySet(name: "Hand", targets: [.jointRotation(stage.rig.id, stage.bones[2])])
        for set in [mixed, arm] { scene = try stage.run(try scene.keySetCommand(saving: set), on: scene) }
        XCTAssertEqual(scene.keySets.map(\.name), ["Crate and Smile", "Hand"])
        XCTAssertNotEqual(scene.semanticHash(), plain)
        let coded = try JSONDecoder().decode([KeySet].self, from: JSONEncoder().encode(scene.keySets))
        XCTAssertEqual(coded, scene.keySets)

        let keyed = try scene.keyCommand(for: .own(mixed.id), selection: .init(), clipID: stage.clip.id, tick: 0, pose: stage.pose(0, in: scene))
        XCTAssertEqual(keyed.targets.count, 2)
        XCTAssertEqual(try stage.run(keyed.command, on: scene).clips[stage.clip.id]?.tracks.last?.keyframes.map(\.value), [.scalar(0.25)])

        for name in ["hand", "Whole Pose", "only_keyed", "  "] {
            XCTAssertThrowsError(try scene.keySetCommand(saving: KeySet(name: name, targets: [.objectScale(stage.crate)])), name)
        }
        XCTAssertThrowsError(try scene.keySetCommand(saving: KeySet(name: "Gone", targets: [.objectScale(ObjectID())])))

        let fewer = try stage.run(.deleteObjects(objectIDs: [stage.crate], keepChildren: false), on: scene)
        XCTAssertEqual(fewer.keySets.first?.targets, [.shapeKeyWeight(stage.face, stage.smile)])
        XCTAssertEqual(try stage.run(.deleteObjects(objectIDs: [stage.face], keepChildren: false), on: fewer).keySets.map(\.name), ["Hand"])
        let none = try scene.keySets.reduce(scene) { try stage.run(try $0.keySetCommand(removing: $1.id), on: $0) }
        XCTAssertEqual(none.semanticHash(), plain, "Without own sets the project is what it was.")
    }

    func testSavingASetIsOneUndoStep() throws {
        let stage = try Stage(), history = TransactionHistory(initialSnapshot: stage.doc)
        _ = history.commit(command: try stage.doc.keySetCommand(saving: KeySet(name: "Crate", targets: [.objectScale(stage.crate)])))
        XCTAssertEqual(history.committedSnapshot.keySets.count, 1)
        _ = history.undo()
        XCTAssertEqual(history.committedSnapshot.keySets, [])
    }

    // MARK: - Record follows the picked set

    private func recorded(_ stage: Stage, _ choice: KeyChoice, turning bone: Int, frame: Int = 12) throws -> DocumentSnapshot {
        let now = PoseDrag.locals(of: stage.rig, pose: stage.pose(frame)), id = stage.bones[bone], moved = KeySelection(rig: stage.rig.id, bones: [id])
        var next = try XCTUnwrap(now[id])
        next.rotation = Quatd(axis: [0, 0, 1], angleDegrees: 80)
        let keys = PoseKeyTarget(clipID: stage.clip.id, tick: stage.tick(frame), only: stage.doc.recordedKeys(for: choice, selection: moved, clipID: stage.clip.id))
        let posed = try stage.doc.poseCommand(.init(bones: [id: next]), skeletonID: stage.rig.id, current: now, keys: keys, activeClip: stage.clip.id, label: "Pose Bones")
        return try stage.run(stage.doc.completing(posed, for: choice, selection: moved, clipID: stage.clip.id, tick: stage.tick(frame), pose: stage.pose(frame)), on: stage.doc)
    }

    func testAutoKeyKeysWhatThePickedSetHolds() throws {
        var stage = try Stage()
        func counts(_ scene: DocumentSnapshot) -> [Int] { scene.clips[stage.clip.id]?.tracks.map(\.keyframes.count) ?? [] }
        XCTAssertEqual(counts(try recorded(stage, .standard, turning: 0, frame: 6)), [5, 4, 4])
        XCTAssertEqual(counts(try recorded(stage, .rotation, turning: 0, frame: 6)), [5, 4, 4])
        XCTAssertEqual(counts(try recorded(stage, .onlyKeyed, turning: 0, frame: 6)), [5, 4, 4])
        // Whole Pose brings the other bones along, as they are.
        let whole = try recorded(stage, .wholePose, turning: 0, frame: 6)
        XCTAssertEqual(Array(counts(whole).prefix(3)), [5, 5, 5])
        XCTAssertEqual(stage.angle(6, in: whole), 80, accuracy: 1e-6)
        XCTAssertEqual(stage.angle(6, bone: 1, in: whole), stage.angle(6, bone: 1, in: stage.doc), accuracy: 1e-6)
        // The turn has keys that this set does not record. It would jump back, so it is refused with the reason.
        XCTAssertThrowsError(try recorded(stage, .scale, turning: 0)) { XCTAssertTrue($0.localizedDescription.contains("‘Scale’"), $0.localizedDescription) }
        // Without keys it is simply stored.
        stage.doc.clips[stage.clip.id]?.tracks.removeFirst()
        let plain = try recorded(stage, .scale, turning: 0)
        XCTAssertEqual(counts(plain), [4, 4])
        XCTAssertNotNil(plain.skeletons[stage.rig.id]?.poseOverrides[stage.bones[0]])
        XCTAssertEqual(stage.angle(12, in: plain), 80, accuracy: 1e-6)
        XCTAssertEqual(counts(try recorded(stage, .onlyKeyed, turning: 0)), [4, 4], "Nothing new gets keys.")
    }

    func testRecordingAMoveKeysWhatThePickedSetHolds() throws {
        var stage = try Stage()
        let crate = stage.crate, clip = stage.clip, moved = KeySelection(objects: [crate])
        var place = try XCTUnwrap(stage.doc.objects[crate]).transform
        place.translation = [5, 5, 5]
        place.rotation = Quatd(axis: [0, 1, 0], angleDegrees: 45)
        func record(_ choice: KeyChoice) throws -> DocumentSnapshot {
            let only = try XCTUnwrap(stage.doc.recordedKeys(for: choice, selection: moved, clipID: clip.id))
            let move = try stage.doc.recordedMove([crate: place], from: stage.doc, label: "Move", frame: 6, only: only, newClip: clip)
            return try stage.run(stage.doc.completing(move, for: choice, selection: moved, clipID: clip.id, tick: stage.tick(6), pose: stage.pose(6)), on: stage.doc)
        }
        func keyed(_ scene: DocumentSnapshot) -> Set<TrackTarget> { Set((scene.clips[clip.id]?.tracks ?? []).map(\.target).filter { $0.objectID == crate }) }
        let position = try record(.position)
        XCTAssertEqual(keyed(position), [.objectTranslation(crate)])
        XCTAssertEqual(position.objects[crate]?.transform, place)
        XCTAssertEqual(keyed(try record(.onlyKeyed)), [])
        XCTAssertEqual(try record(.onlyKeyed).objects[crate]?.transform, place)
        stage.doc = try stage.run(.insertKeyframe(clipID: clip.id, target: .objectTranslation(crate), keyframe: Keyframe(tick: 0, value: .vec3([1, 2, 3])), replaceExisting: true), on: stage.doc)
        XCTAssertEqual(keyed(try record(.onlyKeyed)), [.objectTranslation(crate)])
        XCTAssertThrowsError(try record(.rotation)) { XCTAssertTrue($0.localizedDescription.contains("Crate"), $0.localizedDescription) }
        XCTAssertNil(stage.doc.recordedKeys(for: .standard, selection: moved, clipID: clip.id))
    }

    /// Sliders and properties have their keys beside the tracks. Only What Has Keys finds them too, except where a driver decides.
    func testOnlyWhatHasKeysReachesKeyedProperties() throws {
        var stage = try Stage()
        let path = AnimatedPath(stage.face.rawValue, .shapeWeight, element: stage.smile.rawValue), clip = stage.clip
        stage.doc.propertyAnimation = PropertyAnimation(curves: [PropertyCurve(clipID: clip.id, target: path, keys: [
            Keyframe(tick: 0, value: .scalar(0), interpolation: .linear), Keyframe(tick: stage.tick(12), value: .scalar(1), interpolation: .linear)])])
        func key(_ things: [ObjectID]) throws -> KeyChoiceResult {
            try stage.doc.keyCommand(for: .onlyKeyed, selection: .init(objects: things), clipID: clip.id, tick: stage.tick(6), pose: stage.pose(6))
        }
        let made = try key([stage.face])
        XCTAssertEqual([made.count, made.properties.count], [1, 1])
        let keys = try XCTUnwrap(stage.run(made.command, on: stage.doc).propertyAnimation?.curves.first?.keys)
        XCTAssertEqual(keys.map(\.tick), [0, stage.tick(6), stage.tick(12)])
        guard case .scalar(let half) = keys[1].value else { return XCTFail("A number") }
        XCTAssertEqual(half, 0.5, accuracy: 1e-6)
        XCTAssertThrowsError(try key([stage.crate]))
        stage.doc.propertyAnimation?.drivers = [PropertyDriver(target: path, expression: "0.5")]
        XCTAssertThrowsError(try key([stage.face]))
    }

    func testAnOwnSetNeedsNoSelection() throws {
        let registry = CommandRegistry.makeStandard()
        var context = CommandContext(workspace: .animate)
        XCTAssertNotEqual(registry.evaluateAvailability(commandID: "animate.insertKey", context: context), .enabled)
        context.keysWithoutSelection = true
        XCTAssertEqual(registry.evaluateAvailability(commandID: "animate.insertKey", context: context), .enabled)
    }
}
