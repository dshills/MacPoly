import XCTest
import simd
import PolyCore
import PolyAutomation
@testable import PolyEvaluation

final class HairMotionTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    private func hero(_ moves: [HumanMove]) throws -> (scene: DocumentSnapshot, id: ObjectID, rig: SkeletonID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), rig = SkeletonID()
        return (try run(empty.characterCommand(CharacterBody(.realistic, detail: .medium), name: "Hero", objectID: id, skeletonID: rig, moves: .init(moves: moves)).command, empty), id, rig)
    }

    private func clip(_ name: String, _ scene: DocumentSnapshot) throws -> AnimationClip { try XCTUnwrap(scene.clips.values.first { $0.name == name }) }

    func testSecondaryMotionRecognizesTravelingLoopsFromSolvedFrames() {
        let root = JointNode(name: "Root"), tip = JointNode(name: "Tip", parentJointID: root.id)
        let rig = SkeletonResource(joints: [root, tip])
        var clip = AnimationClip(name: "Step", endFrame: 24)
        let frames = (0...24).map { i -> [JointID: simd_double4x4] in
            let t = Double(i) / 24
            var base = matrix_identity_double4x4
            base.columns.3.x = t
            var top = base
            top.columns.3.y = 1 + 0.1 * sin(2 * .pi * t)
            return [root.id: base, tip.id: top]
        }
        XCTAssertTrue(SkeletonMotion.isCompleteCycle(clip, rig: rig, frames: frames))
        var landing = frames
        landing[23] = frames[24]
        XCTAssertFalse(SkeletonMotion.isCompleteCycle(clip, rig: rig, frames: landing), "A landing at rest does not repeat")
        clip.endFrame = 23
        clip.terminalKeyFrame = 24
        XCTAssertTrue(SkeletonMotion.isCompleteCycle(clip, rig: rig, frames: landing))
        clip.endFrame = 0
        clip.terminalKeyFrame = 1
        XCTAssertFalse(SkeletonMotion.isCompleteCycle(clip, rig: rig, frames: Array(frames.prefix(2))))
    }

    func testBraidsSwingInARunAndTheLoopCloses() throws {
        let (start, id, rig) = try hero([.run, .idle]), made = try start.drawnHairCommand(.twinBraids, on: id), began = Date()
        let command = try HairMotion.adding(to: made.command, of: rig, in: start), took = Date().timeIntervalSince(began), scene = try run(command, start)
        print("HAIR swing for two clips took \(took) s")
        let hanging = try XCTUnwrap(scene.hangingHair(on: rig)), bones = Dictionary(uniqueKeysWithValues: hanging.chains.flatMap(\.bones).map { ($0.id, $0) }), old = try clip("Hero Run", start), run = try clip("Hero Run", scene)
        XCTAssertEqual(run.tracks.filter { !$0.isSwing }, old.tracks, "The body moves as before")
        let swing = run.tracks.filter(\.isSwing)
        XCTAssertEqual(swing.count, bones.count)
        let end = try XCTUnwrap(run.terminalKeyFrame)
        var most = 0.0
        for track in swing {
            guard case .jointRotation(rig, let bone) = track.target, let joint = bones[bone], case .quat(let first)? = track.keyframes.first?.value, case .quat(let last)? = track.keyframes.last?.value else { return XCTFail("A turn of a hair bone") }
            XCTAssertEqual(track.keyframes.first?.tick, run.startTick)
            XCTAssertEqual(track.keyframes.last?.tick, run.tick(atFrame: end))
            XCTAssertLessThan(first.angularDistanceRadians(to: last), 0.01, joint.name)
            for key in track.keyframes { if case .quat(let turn) = key.value { most = max(most, turn.angularDistanceRadians(to: joint.restLocalTransform.rotation) * 180 / .pi) } }
        }
        XCTAssertGreaterThan(most, 5, "The braids move")
        XCTAssertLessThan(most, 120)
        // The evaluator plays it: the end of a braid moves against the head.
        let braid = try XCTUnwrap(hanging.chains.first { chain in scene.objects[hanging.hair]?.hair?.layers?.first { $0.id == chain.layer }?.kind == .braid }), tip = try XCTUnwrap(braid.bones.last).id, skeleton = try XCTUnwrap(scene.skeletons[rig])
        let places = (run.startFrame...end).map { frame in
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: run.id, tick: run.tick(atFrame: frame)).pose
            let worlds = SkinningEvaluator.evaluateSkeleton(skeleton, pose: pose, inOwnSpace: true).jointWorldMatrices
            return (worlds[hanging.head]!.inverse * worlds[tip]!).transformPoint(.zero)
        }
        let way = places.map { simd_distance($0, places[0]) }.max() ?? 0
        XCTAssertGreaterThan(way, 0.01)
        XCTAssertLessThan(simd_distance(places[0], try XCTUnwrap(places.last)), 0.005)
        // Doing it again changes nothing, and running the change backward gives the scene from before.
        XCTAssertNil(try HairMotion.command(for: rig, in: scene))
        XCTAssertEqual(try DocumentReducer.apply(command: command, to: start, selection: .init()).get().inversePatch.previousSnapshot.semanticHash(), start.semanticHash())
    }

    func testASettingChangesTheSwingAndHandKeysStay() throws {
        let (start, id, rig) = try hero([.run, .walk]), made = try start.drawnHairCommand(.twinBraids, on: id)
        var scene = try run(HairMotion.adding(to: made.command, of: rig, in: start), start)
        let bone = try XCTUnwrap(scene.hangingHair(on: rig)?.chains.first?.bones.first), walk = try clip("Hero Walk", scene), before = try clip("Hero Run", scene)
        scene = try run(.insertKeyframe(clipID: walk.id, target: .jointRotation(rig, bone.id), keyframe: Keyframe(tick: walk.tick(atFrame: 3), value: .quat(.identity))), scene)
        let keyed = try clip("Hero Walk", scene)
        XCTAssertNotEqual(keyed, walk)
        let style = try XCTUnwrap(scene.objects[made.objectID]?.hair).swinging(1, 0.1)
        scene = try run(HairMotion.adding(to: scene.hairCommand(style, on: id, replacing: made.objectID).command, of: rig, in: scene), scene)
        XCTAssertEqual(try clip("Hero Walk", scene), keyed, "Keys set by hand stay")
        let after = try clip("Hero Run", scene)
        XCTAssertNotEqual(after.tracks.filter(\.isSwing).map(\.keyframes), before.tracks.filter(\.isSwing).map(\.keyframes))
        XCTAssertEqual(after.tracks.count, before.tracks.count)
        // Without swing the bones go, and so do their keys.
        let still = try run(HairMotion.adding(to: scene.hairCommand(style.swinging(0, nil), on: id, replacing: made.objectID).command, of: rig, in: scene), scene)
        XCTAssertFalse(try clip("Hero Run", still).tracks.contains(where: \.isSwing))
    }

    func testNewMovesSwingAndFiguresWithoutHairStayAsTheyAre() throws {
        let (start, id, rig) = try hero([.idle]), bald = try start.humanMovesCommand(.init(moves: [.walk]), skeletonID: rig)
        let plain = try run(HairMotion.adding(to: bald.command, of: rig, in: start), start)
        XCTAssertFalse(plain.clips.values.contains { $0.tracks.contains(where: \.isSwing) })
        let scene = try run(HairMotion.adding(to: start.drawnHairCommand(.highPonytail, on: id).command, of: rig, in: start), start), idle = try clip("Hero Idle", scene)
        let after = try run(HairMotion.adding(to: scene.humanMovesCommand(.init(moves: [.jump]), skeletonID: rig).command, of: rig, in: scene), scene)
        XCTAssertTrue(try clip("Hero Jump", after).tracks.contains(where: \.isSwing))
        XCTAssertEqual(try clip("Hero Idle", after), idle)
    }

    /// How far each part of a chain is from an obstacle, the first part left out, because the head holds it.
    private func gaps(_ points: [SIMD3<Double>], _ a: SIMD3<Double>, _ b: SIMD3<Double>) -> [Double] {
        points.dropFirst().map { point in
            let way = b - a, t = min(1, max(0, simd_dot(point - a, way) / max(simd_length_squared(way), 1e-18)))
            return simd_distance(point, a + way * t)
        }
    }

    func testHairSettlesOutsideTheBodyInATiltedPose() throws {
        let (start, id, rigID) = try hero([.idle]), made = try start.drawnHairCommand(.twinBraids, on: id)
        let scene = try run(HairMotion.adding(to: made.command, of: rigID, in: start), start), rig = try XCTUnwrap(scene.skeletons[rigID]), hanging = try XCTUnwrap(scene.hangingHair(on: rigID))
        XCTAssertTrue(hanging.bones.allSatisfy { rig.poseOverrides[$0] == nil }, "At rest the hair keeps its form")
        let head = try XCTUnwrap(rig.joints.first { $0.id == hanging.head }), rest = rig.restWorldMatrices()
        let layers = try XCTUnwrap(scene.objects[hanging.hair]?.hair?.layers), braids = hanging.chains.filter { chain in layers.first { $0.id == chain.layer }?.kind == .braid }
        XCTAssertEqual(braids.count, 2)
        var sunk = 0.0
        for (axis, angle) in [(SIMD3<Double>(0, 0, 1), 25.0), ([0, 0, 1], -25), ([1, 0, 0], 25)] {
            var place = head.restLocalTransform
            place.rotation = place.rotation * Quatd(axis: axis, angleDegrees: angle)
            let pose = DocumentCommand.poseJoint(skeletonID: rigID, jointID: head.id, transform: place), stiff = try run(pose, scene), command = HairMotion.settling(pose, in: scene), soft = try run(command, scene)
            let posed = try XCTUnwrap(soft.skeletons[rigID])
            XCTAssertEqual(posed.poseOverrides[head.id], stiff.skeletons[rigID]?.poseOverrides[head.id])
            XCTAssertTrue(Set(posed.poseOverrides.keys).subtracting([head.id]).isSubset(of: hanging.bones), "Only hair moves with it")
            func worlds(_ scene: DocumentSnapshot) throws -> [JointID: simd_double4x4] { SkinningEvaluator.evaluateSkeleton(try XCTUnwrap(scene.skeletons[rigID]), inOwnSpace: true).jointWorldMatrices }
            let free = try worlds(soft), rigid = try worlds(stiff)
            for chain in braids {
                func points(_ worlds: [JointID: simd_double4x4]) throws -> [SIMD3<Double>] {
                    let last = try XCTUnwrap(chain.bones.last)
                    return try chain.bones.map { try XCTUnwrap(worlds[$0.id]).transformPoint(.zero) } + [try XCTUnwrap(worlds[last.id]).transformPoint([0, last.boneLength, 0])]
                }
                for thing in hanging.obstacles {
                    let undo = try XCTUnwrap(rest[thing.bone]).inverse, a = undo.transformPoint(thing.a), b = undo.transformPoint(thing.b)
                    func all(_ worlds: [JointID: simd_double4x4]) throws -> [Double] { let world = try XCTUnwrap(worlds[thing.bone]); return gaps(try points(worlds), world.transformPoint(a), world.transformPoint(b)) }
                    // No nearer than at rest, or than the shape itself where the braid was farther away.
                    let allowed = gaps(chain.points, thing.a, thing.b).map { min($0, thing.radius + chain.room) }
                    for (now, least) in zip(try all(free), allowed) { XCTAssertGreaterThan(now, least - 0.005, "\(axis) \(angle)") }
                    for (now, least) in zip(try all(rigid), allowed) { sunk = max(sunk, least - now) }
                }
            }
            // One undo, and a second look finds nothing left to do.
            XCTAssertNil(try soft.settlingHair(on: rigID, from: soft))
            XCTAssertEqual(try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().inversePatch.previousSnapshot.semanticHash(), scene.semanticHash())
            // Back at rest the hair is as it was.
            let back = DocumentCommand.poseJoint(skeletonID: rigID, jointID: head.id, transform: head.restLocalTransform)
            let again = try run(HairMotion.settling(back, in: soft), soft)
            XCTAssertTrue(hanging.bones.allSatisfy { again.skeletons[rigID]?.poseOverrides[$0] == nil })
        }
        XCTAssertGreaterThan(sunk, 0.01, "Without settling a braid sinks into the body")
    }

    func testAStrandPosedByHandStaysWhenThePoseChanges() throws {
        let (start, id, rigID) = try hero([.idle]), made = try start.drawnHairCommand(.twinBraids, on: id)
        var scene = try run(HairMotion.adding(to: made.command, of: rigID, in: start), start)
        let hanging = try XCTUnwrap(scene.hangingHair(on: rigID)), bone = try XCTUnwrap(hanging.chains.first?.bones.first), head = try XCTUnwrap(scene.skeletons[rigID]?.joints.first { $0.id == hanging.head })
        var own = bone.restLocalTransform
        own.rotation = own.rotation * Quatd(axis: [1, 0, 0], angleDegrees: 12)
        scene = try run(HairMotion.settling(.poseJoint(skeletonID: rigID, jointID: bone.id, transform: own), in: scene), scene)
        let kept = try XCTUnwrap(scene.skeletons[rigID]?.poseOverrides[bone.id])
        XCTAssertLessThan(kept.rotation.angularDistanceRadians(to: own.rotation), 1e-6)
        var tilt = head.restLocalTransform
        tilt.rotation = tilt.rotation * Quatd(axis: [0, 0, 1], angleDegrees: 25)
        scene = try run(HairMotion.settling(.poseJoint(skeletonID: rigID, jointID: head.id, transform: tilt), in: scene), scene)
        XCTAssertEqual(scene.skeletons[rigID]?.poseOverrides[bone.id], kept)
        XCTAssertTrue(hanging.chains.dropFirst().contains { $0.bones.contains { scene.skeletons[rigID]?.poseOverrides[$0.id] != nil } })
    }

    func testWhatAFigureWearsKeepsHairAway() throws {
        let (start, id, rigID) = try hero([.idle]), made = try start.drawnHairCommand(.twinBraids, on: id)
        var scene = try run(made.command, start)
        let bare = try XCTUnwrap(scene.hangingHair(on: rigID)).obstacles, body = try XCTUnwrap(scene.objects[id]), data = try XCTUnwrap(body.kind.meshData), rig = try XCTUnwrap(scene.skeletons[rigID]), chest = try HumanBones(rig).chest
        let number = UInt16(try XCTUnwrap(rig.joints.firstIndex { $0.id == chest }))
        // A wide coat: the points of the body that follow the chest, a third farther out.
        var binding = try XCTUnwrap(data.skinBinding), coatData = data
        binding.vertexWeights = binding.vertexWeights.filter { $0.value.jointIndices[0] == number && $0.value.weights[0] > 0.5 }
        coatData.skinBinding = binding
        var coat = SceneObject(name: "Coat", collectionID: body.collectionID, transform: body.transform, kind: .mesh(coatData))
        coat.transform.scale *= [1.33, 1, 1.33]
        scene.objects[coat.id] = coat
        scene.objectOrder.append(coat.id)
        let dressed = try XCTUnwrap(scene.hangingHair(on: rigID))
        XCTAssertEqual(dressed.wearer, id)
        XCTAssertTrue(zip(bare, dressed.obstacles).contains { $1.radius > $0.radius * 1.03 })
        scene.objects[coat.id]?.viewportVisible = false
        XCTAssertEqual(try scene.hangingHair(on: rigID)?.obstacles, bare, "Hidden clothes do not count")
    }
}
