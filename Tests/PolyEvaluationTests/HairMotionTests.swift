import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class HairMotionTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    private func hero(_ moves: [HumanMove]) throws -> (scene: DocumentSnapshot, id: ObjectID, rig: SkeletonID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), rig = SkeletonID()
        return (try run(empty.characterCommand(CharacterBody(.realistic, detail: .medium), name: "Hero", objectID: id, skeletonID: rig, moves: .init(moves: moves)).command, empty), id, rig)
    }

    private func clip(_ name: String, _ scene: DocumentSnapshot) throws -> AnimationClip { try XCTUnwrap(scene.clips.values.first { $0.name == name }) }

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
}
