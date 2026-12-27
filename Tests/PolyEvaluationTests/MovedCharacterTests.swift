import XCTest
import simd
@testable import PolyCore
import PolyAutomation
@testable import PolyEvaluation

/// A figure keeps its shape and its moves wherever it is moved, turned or resized after it was made.
final class MovedCharacterTests: XCTestCase {
    private struct Hero { var scene: DocumentSnapshot; let id: ObjectID, rig: SkeletonID, moves: [MadeMove]
        func clip(_ move: HumanMove) -> ClipID { moves.first { $0.motion.move == move }!.clipID }
    }
    private let kinds: [HumanMove] = [.walk, .attack, .backFlip, .twoHandChop]
    private let spots = [Transform(translation: [4, 0, -2]), Transform(rotation: Quatd(axis: [0, 1, 0], angleDegrees: 115)), Transform(scale: SIMD3(repeating: 1.6)),
                         Transform(translation: [-3, 1.5, 2], rotation: Quatd(axis: simd_normalize([0.2, 1, -0.1]), angleDegrees: -70), scale: SIMD3(repeating: 0.5))]

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func hero(at place: SIMD3<Double> = .zero, turn: Double = 0, moves: [HumanMove]? = nil) throws -> Hero {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let made = try empty.characterCommand(.init(), name: "Hero", objectID: id, at: place, turn: turn, moves: .init(moves: moves ?? kinds))
        return Hero(scene: try apply(made.command, to: empty), id: id, rig: made.skeletonID, moves: made.moves)
    }

    /// Every point of the skin in the space of the figure, or in the world.
    private func skin(_ scene: DocumentSnapshot, _ id: ObjectID, _ clip: ClipID?, _ frame: Int, inWorld: Bool = false, by evaluator: SceneEvaluator = SceneEvaluator()) throws -> [SIMD3<Double>] {
        let packet = evaluator.evaluate(snapshot: scene, clipID: clip, frame: frame, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id }), mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
        return withExtendedLifetime(mesh) {
            var seen = Set<UInt64>()
            return mesh.vertices.filter { seen.insert($0.vertexID).inserted }.sorted { $0.vertexID < $1.vertexID }.map { p in
                let own = SIMD3(Double(p.position.x), Double(p.position.y), Double(p.position.z))
                return inWorld ? instance.worldMatrix.transformPoint(own) : own
            }
        }
    }

    private func off(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double { a.count == b.count && !a.isEmpty ? zip(a, b).map { simd_distance($0, $1) }.max()! : .infinity }

    private func assertSameMoves(_ scene: DocumentSnapshot, as hero: Hero, _ place: String, line: UInt = #line) throws {
        for move in kinds { for frame in [0, 7, 16] {
            XCTAssertLessThan(off(try skin(scene, hero.id, hero.clip(move), frame), try skin(hero.scene, hero.id, hero.clip(move), frame)), 2e-5, "\(place), \(move) \(frame)", line: line)
        } }
    }

    func testAMovedTurnedOrResizedFigureKeepsItsMoves() throws {
        for start in [(SIMD3<Double>.zero, 0.0), ([1, 0, 2], 90)] {
            let hero = try hero(at: start.0, turn: start.1)
            for spot in spots {
                let moved = try apply(.setTransform(objectID: hero.id, transform: spot), to: hero.scene)
                try assertSameMoves(moved, as: hero, "\(spot)")
                XCTAssertLessThan(off(try skin(moved, hero.id, nil, 0), try skin(hero.scene, hero.id, nil, 0)), 2e-5, "At rest")
                for made in hero.moves {
                    XCTAssertEqual(try MotionCheck(try XCTUnwrap(moved.clips[made.clipID]), of: hero.rig, in: moved).findings.map(\.message), [], made.name)
                }
            }
        }
    }

    func testStretchingAFigureOnOneAxisStretchesItAsItIs() throws {
        let hero = try hero()
        try assertSameMoves(try apply(.setTransform(objectID: hero.id, transform: Transform(translation: [1, 0, 0], scale: [1, 1.4, 0.8])), to: hero.scene), as: hero, "stretched")
    }

    func testAnEvaluatorThatKnowsTheOldPlaceShowsTheNewOne() throws {
        let hero = try hero(), evaluator = SceneEvaluator(), clip = hero.clip(.walk)
        _ = try skin(hero.scene, hero.id, clip, 5, by: evaluator)
        let moved = try apply(.transformObjects(transforms: [hero.id: spots[3]], label: "Move"), to: hero.scene)
        XCTAssertLessThan(off(try skin(moved, hero.id, clip, 5, by: evaluator), try skin(hero.scene, hero.id, clip, 5)), 2e-5)
    }

    func testAScriptMovesAFigureItMade() throws {
        let plain = try hero(), id = UUID().uuidString, rig = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [
            ["op": "character.add", "id": id, "skeletonID": rig, "name": "Hero", "moves": ["walk"]],
            ["op": "object.transform", "id": id, "translation": [5, 1, -4], "rotation": [0, 0.6, 0, 0.8], "scale": [1.5, 1.5, 1.5]],
            ["op": "character.moves", "skeletonID": rig, "moves": ["backFlip"]]]] as [String: Any])
        let empty = DocumentSnapshot.makeEmpty(), plan = try AutomationRegistry.prepare(data, snapshot: empty, services: .init())
        let scene = try apply(try XCTUnwrap(plan.command), to: empty)
        for (move, name) in [(HumanMove.walk, "Hero Walk"), (.backFlip, "Hero Back Flip")] { for frame in [0, 9] {
            let clip = try XCTUnwrap(scene.clips.values.first { $0.name == name }).id
            XCTAssertLessThan(off(try skin(scene, try XCTUnwrap(ObjectID(uuidString: id)), clip, frame), try skin(plain.scene, plain.id, plain.clip(move), frame)), 2e-5, "\(name) \(frame)")
        } }
    }

    func testUndoBringsEverythingBack() throws {
        let hero = try hero(), history = TransactionHistory(initialSnapshot: hero.scene), before = hero.scene.semanticHash()
        if case .failed(let error) = history.commit(command: .setTransform(objectID: hero.id, transform: spots[3])) { throw error }
        XCTAssertNotEqual(history.currentSnapshot.semanticHash(), before)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), before)
        try assertSameMoves(history.currentSnapshot, as: hero, "undone")
    }

    func testTheBonesStandWhereTheFigureStands() throws {
        let hero = try hero(at: [1, 0, 2], turn: 90), clip = hero.clip(.attack)
        func bones(_ scene: DocumentSnapshot) -> EvaluatedSkeleton { SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: 6, quality: .full).skeletons[0] }
        let old = bones(hero.scene), moved = try apply(.setTransform(objectID: hero.id, transform: spots[3]), to: hero.scene), new = bones(moved)
        let way = spots[3].matrix * hero.scene.worldMatrix(objectID: hero.id).inverse
        for (a, b) in zip(old.bones, new.bones) {
            XCTAssertLessThan(simd_distance(way.transformPoint(a.headWorld), b.headWorld), 1e-9, a.name)
            XCTAssertLessThan(simd_distance(way.transformPoint(a.tailWorld), b.tailWorld), 1e-9, a.name)
        }
        let grip = try XCTUnwrap(hero.scene.weaponGrip(skeletonID: hero.rig)), other = try XCTUnwrap(moved.weaponGrip(skeletonID: hero.rig))
        XCTAssertLessThan(simd_distance(way.transformPoint(grip.position), other.position), 1e-9)
        XCTAssertEqual(other.direction.length, 1, accuracy: 1e-9)
    }

    func testMovesAddedAfterMovingAreTheSameMoves() throws {
        let plain = try hero(), bare = try hero(moves: [.idle])
        for spot in spots {
            let moved = try apply(.setTransform(objectID: bare.id, transform: spot), to: bare.scene)
            let more = try moved.humanMovesCommand(.init(moves: kinds), skeletonID: bare.rig), scene = try apply(more.command, to: moved)
            for move in kinds { for frame in [0, 9] {
                let clip = try XCTUnwrap(more.moves.first { $0.motion.move == move }).clipID
                XCTAssertLessThan(off(try skin(scene, bare.id, clip, frame), try skin(plain.scene, plain.id, plain.clip(move), frame)), 2e-5, "\(spot) \(move)")
            } }
        }
    }

    func testAFigureOnAMovingPlatformRidesAlong() throws {
        let hero = try hero(), lift = SceneObject(name: "Lift", collectionID: hero.scene.rootCollectionID, kind: .empty)
        var scene = try apply(.batch(commands: [.addObject(object: lift), .reparentObject(objectID: hero.id, newParentID: lift.id, preserveWorld: true)], label: ""), to: hero.scene)
        for (tick, place) in [(Int64(0), SIMD3<Double>.zero), (scene.clips[hero.clip(.walk)]!.tick(atFrame: 20), SIMD3<Double>(0, 3, 5))] {
            scene = try apply(.insertKeyframe(clipID: hero.clip(.walk), target: .objectTranslation(lift.id), keyframe: Keyframe(tick: tick, value: .vec3(place)), replaceExisting: true), to: scene)
        }
        for frame in [0, 10, 20] {
            let rode = try skin(scene, hero.id, hero.clip(.walk), frame, inWorld: true), walked = try skin(hero.scene, hero.id, hero.clip(.walk), frame, inWorld: true)
            XCTAssertLessThan(off(rode, walked.map { $0 + SIMD3(0, 3, 5) * Double(frame) / 20 }), 3e-5, "\(frame)")
        }
    }

    func testNewAxesLeaveTheFigureInPlace() throws {
        let hero = try hero()
        let moved = try apply(.setTransform(objectID: hero.id, transform: spots[3]), to: hero.scene)
        for command in [DocumentCommand.setOrigin(objectID: hero.id, newWorldOrigin: [0, 1, 0], makeUniqueIfShared: true),
                        .applyObjectTransform(objectID: hero.id, rotation: true, scale: true, makeUniqueIfShared: true)] {
            let edited = try apply(command, to: moved)
            for move in kinds {
                XCTAssertLessThan(off(try skin(edited, hero.id, hero.clip(move), 8, inWorld: true), try skin(moved, hero.id, hero.clip(move), 8, inWorld: true)), 3e-5, "\(move)")
            }
            let again = try apply(.setTransform(objectID: hero.id, transform: Transform(translation: [9, 0, 0])), to: edited)
            XCTAssertEqual(try MotionCheck(try XCTUnwrap(again.clips[hero.clip(.walk)]), of: hero.rig, in: again).findings.map(\.message), [])
        }
    }

    func testDeletingTheFigureLeavesAWorkingScene() throws {
        let hero = try hero(), moved = try apply(.setTransform(objectID: hero.id, transform: spots[3]), to: hero.scene)
        let left = try apply(.deleteObjects(objectIDs: [hero.id], keepChildren: false), to: moved)
        XCTAssertTrue(left.objects.isEmpty, "Its goals go with it.")
        let packet = SceneEvaluator().evaluate(snapshot: left, clipID: hero.clip(.walk), frame: 4, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        XCTAssertNil(left.skeletons[hero.rig]?.carrier)
    }

    /// Poses by hand: the hand goes where the pointer goes, wherever the figure stands and faces.
    func testDraggingAHandFollowsThePointerInTheWorld() throws {
        let hero = try hero(moves: [.idle]), moved = try apply(.setTransform(objectID: hero.id, transform: spots[3]), to: hero.scene)
        let clip = hero.clip(.idle), rig = try XCTUnwrap(moved.skeletons[hero.rig]), hand = try XCTUnwrap(rig.joints.first { $0.name == "Hand.R" }).id
        for keyed in [true, false] {
            let pose = keyed ? AnimationEvaluator.evaluateWithDiagnostics(snapshot: moved, clipID: clip, tick: 0).pose : EvaluatedPose()
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: moved, pose: pose)
            let drag = try PoseDrag(skeleton: rig, bones: [hand], pose: pose, objects: worlds, curves: moved.rigCurves)
            let before = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds).jointWorldMatrices[hand]!.transformPoint(.zero)
            XCTAssertLessThan(simd_distance(drag.pivot, before), 1e-9)
            // Toward the shoulder and a little aside, where the arm can always follow.
            let shoulder = try XCTUnwrap(rig.joints.first { $0.name == "Upper Arm.R" }).id
            let step = (SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds).jointWorldMatrices[shoulder]!.transformPoint(.zero) - before) * 0.3 + SIMD3(0.01, 0, 0.01)
            let posed = try apply(try moved.poseCommand(try drag.change(.move(step)), skeletonID: hero.rig, current: drag.start, objects: worlds,
                                                        keys: keyed ? .init(clipID: clip, tick: 0) : nil, label: "Pose"), to: moved)
            let next = keyed ? AnimationEvaluator.evaluateWithDiagnostics(snapshot: posed, clipID: clip, tick: 0).pose : EvaluatedPose()
            let after = SkinningEvaluator.evaluateSkeleton(posed.skeletons[hero.rig]!, pose: next, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: posed, pose: next)).jointWorldMatrices[hand]!.transformPoint(.zero)
            XCTAssertLessThan(simd_distance(after, before + step), 1e-6, keyed ? "with a key" : "without a clip")
        }
    }

    func testTurningABoneTurnsItInTheWorld() throws {
        let hero = try hero(moves: [.idle]), moved = try apply(.setTransform(objectID: hero.id, transform: spots[1]), to: hero.scene)
        let rig = try XCTUnwrap(moved.skeletons[hero.rig]), head = try XCTUnwrap(rig.joints.first { $0.name == "Head" }).id, worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: moved, pose: .init())
        let drag = try PoseDrag(skeleton: rig, bones: [head], objects: worlds), turn = Quatd(axis: [1, 0, 0], angleDegrees: 25)
        let posed = rig.applying(try drag.change(.rotate(turn)))
        func facing(_ rig: SkeletonResource) -> Quatd { SkinningEvaluator.extractRotation(SkinningEvaluator.evaluateSkeleton(rig, objectWorldMatrices: worlds).jointWorldMatrices[head]!) }
        XCTAssertLessThan(facing(posed).angularDistanceRadians(to: turn * facing(rig)), 1e-6)
    }

    func testSettlingChangesNothingYouCanSee() throws {
        let hero = try hero()
        XCTAssertEqual(try hero.scene.settlingRigs().semanticHash(), hero.scene.semanticHash(), "A figure that was never moved stays as it is.")
        for spot in spots {
            let moved = try apply(.setTransform(objectID: hero.id, transform: spot), to: hero.scene), settled = try moved.settlingRigs()
            XCTAssertNil(settled.rigPlace(of: try XCTUnwrap(settled.skeletons[hero.rig])))
            for move in kinds { for frame in [0, 11] {
                XCTAssertLessThan(off(try skin(settled, hero.id, hero.clip(move), frame, inWorld: true), try skin(moved, hero.id, hero.clip(move), frame, inWorld: true)), 3e-5, "\(spot) \(move)")
            } }
        }
        let stretched = try apply(.setTransform(objectID: hero.id, transform: Transform(scale: [1, 2, 1])), to: hero.scene)
        XCTAssertThrowsError(try stretched.settlingRigs()) { XCTAssertTrue($0.localizedDescription.contains("Hero")) }
    }

    /// Making a crowd: every copy stands, turns and moves on its own.
    func testADuplicateIsAFigureOfItsOwn() throws {
        for linked in [false, true] {
            let hero = try hero(), history = TransactionHistory(initialSnapshot: hero.scene)
            if case .failed(let error) = history.commit(command: .duplicateObjects(objectIDs: [hero.id], linked: linked, offset: [2, 0, 0])) { throw error }
            let copy = try XCTUnwrap(history.currentSelection.activeObjectID)
            XCTAssertEqual(history.currentSelection.selectedObjectIDs, [copy], "The goals are not selected.")
            var scene = try apply(.setTransform(objectID: copy, transform: spots[3]), to: history.currentSnapshot)
            let rig = try XCTUnwrap(scene.objects[copy]?.kind.meshData?.skinBinding?.skeletonID)
            XCTAssertNotEqual(rig, hero.rig)
            XCTAssertEqual(scene.objects.count, hero.scene.objects.count * 2)
            XCTAssertEqual(scene.clips.count, kinds.count * 2)
            XCTAssertTrue(Set(scene.skeletons[rig]!.joints.map(\.id)).isDisjoint(with: scene.skeletons[hero.rig]!.joints.map(\.id)), "A pose names bones by id alone.")
            let goals = Set(try XCTUnwrap(scene.skeletons[rig]).ikConstraints.flatMap(\.objectIDs))
            XCTAssertFalse(goals.isEmpty)
            XCTAssertTrue(goals.allSatisfy { scene.objects[$0]?.parentID == copy })
            for move in kinds {
                let clip = try XCTUnwrap(scene.clips.values.first { $0.name == "Hero.001 \(move.title)" }).id
                for frame in [0, 7, 16] {
                    XCTAssertLessThan(off(try skin(scene, copy, clip, frame), try skin(hero.scene, hero.id, hero.clip(move), frame)), 2e-5, "\(move) \(frame)")
                    XCTAssertEqual(try skin(scene.withoutCompanions(), hero.id, clip, frame), try skin(scene.withoutCompanions(), hero.id, clip, 0), "The first figure is not in this clip.")
                }
                XCTAssertEqual(try MotionCheck(try XCTUnwrap(scene.clips[clip]), of: rig, in: scene).findings.map(\.message), [])
            }
            // A copy of the copy, and the first one deleted.
            scene = try apply(.duplicateObjects(objectIDs: [copy], linked: linked), to: scene)
            scene = try apply(.deleteObjects(objectIDs: [hero.id], keepChildren: false), to: scene)
            XCTAssertEqual(scene.clips.values.filter { $0.name.hasPrefix("Hero.002 ") }.count, kinds.count)
            XCTAssertLessThan(off(try skin(scene, copy, scene.clips.values.first { $0.name == "Hero.001 Walk" }!.id, 5), try skin(hero.scene, hero.id, hero.clip(.walk), 5)), 2e-5)
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), hero.scene.semanticHash())
        }
    }

    /// A copied figure talks by itself: its shapes keep their settings, and its sliders move its own shapes.
    func testACopiedFigureHasAFaceOfItsOwn() throws {
        let hero = try hero(moves: [.walk]), walk = hero.clip(.walk)
        guard case .mesh(var data) = hero.scene.objects[hero.id]?.kind, let mesh = hero.scene.meshes[data.meshID] else { return XCTFail("No mesh") }
        let tall = ShapeKey(name: "Tall", vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(0, 0.1, 0)) }), range: -1...2)
        let grin = ShapeKey(name: "Grin", vertexDeltas: tall.vertexDeltas, isMuted: true, basis: tall.id)
        let slider = FaceControl(name: "Tall", position: .zero, links: [.init(tall.id, .up)], value: .zero)
        data.shapeKeys = [tall, grin]
        data.faceControls = [slider]
        var scene = hero.scene
        scene.objects[hero.id]?.kind = .mesh(data)
        scene = try apply(scene.movingFaceControl(slider.id, of: hero.id, to: [0, 1], key: (walk, 0)), to: scene)
        scene = try apply(.duplicateObjects(objectIDs: [hero.id], linked: false, offset: [2, 0, 0]), to: scene)
        let id = try XCTUnwrap(scene.objects.values.first { $0.name == "Hero.001" }).id, copy = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        XCTAssertEqual(copy.shapeKeys.map(\.name), ["Tall", "Grin"])
        XCTAssertEqual(copy.shapeKeys[0].range, -1...2)
        XCTAssertTrue(copy.shapeKeys[1].isMuted)
        XCTAssertEqual(copy.shapeKeys[1].basis, copy.shapeKeys[0].id)
        XCTAssertTrue(Set(copy.shapeKeys.map(\.id)).isDisjoint(with: [tall.id, grin.id]))
        XCTAssertEqual(copy.faceControls.map { $0.links.map(\.shapeKeyID) }, [[copy.shapeKeys[0].id]])
        XCTAssertNotEqual(copy.faceControls[0].id, slider.id)
        let clip = try XCTUnwrap(scene.clips.values.first { $0.name == "Hero.001 Walk" }).id
        XCTAssertTrue(scene.isFaceControlKeyed(copy.faceControls[0].id, of: id, clip: clip, tick: 0))
        XCTAssertLessThan(off(try skin(scene, id, clip, 0), try skin(scene, hero.id, walk, 0)), 2e-5)
        XCTAssertGreaterThan(off(try skin(scene, id, clip, 0), try skin(hero.scene, hero.id, walk, 0)), 0.05)
    }

    /// Without the goal of a hand the figure still moves, and the message names what is gone, wherever the figure stands.
    func testAFigureWithADeletedGoalStillMovesAndSaysSo() throws {
        let hero = try hero(at: [3, 0, 1], turn: 40), goal = try XCTUnwrap(hero.scene.skeletons[hero.rig]?.ikConstraints.first { $0.name.hasPrefix("Hand") })
        let object = try XCTUnwrap(goal.targetObjectID)
        var scene = hero.scene
        scene.objects[object] = nil
        scene.objectOrder.removeAll { $0 == object }
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: hero.clip(.walk), frame: 7, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        XCTAssertTrue(packet.missingTargetWarnings.contains { $0.message.contains(goal.name) }, "\(packet.diagnostics.map(\.message))")
        XCTAssertGreaterThan(off(try skin(scene, hero.id, hero.clip(.walk), 7), try skin(scene, hero.id, hero.clip(.walk), 0)), 0.1)
    }

    /// A pasted figure stands and moves on bones of its own, in its own project and in another one.
    func testAPastedFigureMovesOnItsOwn() throws {
        let hero = try hero(), copied = try hero.scene.copyObjects([hero.id])
        for (home, document) in [(true, hero.scene), (false, DocumentSnapshot.makeEmpty())] {
            let paste = try document.paste(copied, offset: [2, 0, 0]), scene = try apply(paste.command, to: document), copy = try XCTUnwrap(paste.objects.first)
            let rig = try XCTUnwrap(scene.objects[copy]?.kind.meshData?.skinBinding?.skeletonID), carrier = try XCTUnwrap(scene.skeletons[rig]?.carrier)
            XCTAssertEqual(carrier.objectID, copy)
            if home { XCTAssertNotEqual(rig, hero.rig) }
            let goals = try XCTUnwrap(scene.skeletons[rig]).ikConstraints.compactMap(\.targetObjectID)
            XCTAssertEqual(goals.count, 4)
            for goal in goals { XCTAssertEqual(scene.objects[goal]?.parentID, copy) }
            // It plays the same move two meters away, and moving the first one leaves it where it is.
            let walk = try XCTUnwrap(scene.clips.values.first { clip in clip.name.hasSuffix("Walk") && clip.tracks.contains { if case .jointRotation(rig, _) = $0.target { true } else { false } } })
            let old = try skin(hero.scene, hero.id, hero.clip(.walk), 7), new = try skin(scene, copy, walk.id, 7, inWorld: true)
            XCTAssertLessThan(off(new.map { $0 - SIMD3(2, 0, 0) }, old), 2e-5, home ? "in its own project" : "in another project")
        }
    }

    /// Two figures after Copy and Paste in the same project, each with its own clip: new keys and poses of one leave the other alone.
    func testAPastedFigureTakesOtherKeysAndPoses() throws {
        let hero = try hero(), paste = try hero.scene.paste(try hero.scene.copyObjects([hero.id]), offset: [2, 0, 0]), both = try apply(paste.command, to: hero.scene)
        let copy = try XCTUnwrap(paste.objects.first), twin = try XCTUnwrap(both.objects[copy]?.kind.meshData?.skinBinding?.skeletonID)
        XCTAssertTrue(Set(try XCTUnwrap(both.skeletons[hero.rig]).joints.map(\.id)).isDisjoint(with: try XCTUnwrap(both.skeletons[twin]).joints.map(\.id)))
        for (changed, id, other, title) in [(twin, copy, hero.id, "Hero.001 Walk"), (hero.rig, hero.id, copy, "Hero Walk")] {
            let walk = try XCTUnwrap(both.clips.values.first { $0.name == title }, "\(both.clips.values.map(\.name))").id
            // A clip on show would play over the pose, and so would the one that a figure plays by itself.
            var keyed = both, still = both
            still.renderSettings.activeClipID = nil
            for rig in still.skeletons.keys { still.skeletons[rig]!.carrier?.clipID = nil }
            var posed = still
            let chest = try XCTUnwrap(both.skeletons[changed]?.joints.first { $0.name == "Chest" }), turn = Quatd(axis: [0, 1, 0], angleDegrees: 60), track = TrackTarget.jointRotation(changed, chest.id)
            let index = try XCTUnwrap(both.clips[walk]?.tracks.firstIndex { $0.target == track })
            keyed.clips[walk]!.tracks[index].keyframes = keyed.clips[walk]!.tracks[index].keyframes.map { var key = $0; key.value = .quat(turn); return key }
            XCTAssertLessThan(off(try skin(keyed, other, walk, 7), try skin(both, other, walk, 7)), 1e-9)
            XCTAssertGreaterThan(off(try skin(keyed, id, walk, 7), try skin(both, id, walk, 7)), 0.05)
            posed.skeletons[changed]!.poseOverrides[chest.id] = Transform(translation: chest.restLocalTransform.translation, rotation: turn)
            XCTAssertLessThan(off(try skin(posed, other, nil, 0), try skin(still, other, nil, 0)), 1e-9)
            XCTAssertGreaterThan(off(try skin(posed, id, nil, 0), try skin(still, id, nil, 0)), 0.05)
        }
    }

    /// Only one clip is shown at a time. The other figures go on with the last one that was shown for them.
    func testEveryFigureGoesOnWithItsOwnLastMove() throws {
        let hero = try hero(), tall = ObjectID()
        func show(_ clip: ClipID, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            var render = scene.renderSettings
            render.activeClipID = clip
            return try apply(.updateRenderSettings(render), to: scene)
        }
        var scene = try show(hero.clip(.attack), hero.scene)
        let made = try scene.characterCommand(.init(.tall), name: "Tall", objectID: tall, at: [2, 0, 0], moves: .init(moves: [.idle, .walk]))
        scene = try apply(made.command, to: scene)
        XCTAssertEqual(scene.renderSettings.activeClipID, hero.clip(.attack))
        // The new figure plays its first move at once.
        let idle = made.moves[0].clipID, walk = made.moves[1].clipID
        for frame in [0, 5, 12] { XCTAssertLessThan(off(try skin(scene, tall, hero.clip(.attack), frame), try skin(scene, tall, idle, frame)), 2e-5, "\(frame)") }
        // The new one gets the stage, and the first one goes on attacking, from the start again when its move is over.
        scene = try show(walk, scene)
        let attack = try XCTUnwrap(scene.clips[hero.clip(.attack)]), length = try XCTUnwrap(attack.terminalKeyFrame ?? attack.endFrame + 1) - attack.startFrame
        for frame in [0, 5, 12] {
            let own = try skin(hero.scene, hero.id, attack.id, frame)
            XCTAssertLessThan(off(try skin(scene, hero.id, walk, frame), own), 2e-5, "\(frame)")
            XCTAssertLessThan(off(try skin(scene, hero.id, walk, frame + length), own), 2e-5, "\(frame) again")
            XCTAssertLessThan(off(try skin(scene, tall, walk, frame), try skin(scene.withoutCompanions(), tall, walk, frame)), 1e-9)
        }
        // While playing, the shown clip starts again and the others do not. Such a moment is never saved.
        let shown = try XCTUnwrap(scene.clips[walk]), round = Double(try XCTUnwrap(shown.terminalKeyFrame) - shown.startFrame), seconds = (round * 2 + 5) / shown.preciseFPS
        let place = AnimationEvaluator.playback(forElapsedSeconds: seconds, clip: shown)
        XCTAssertEqual(place.tick, shown.tick(atFrame: 5))
        XCTAssertEqual(place.passed, shown.tick(atFrame: Int(round) * 2) - shown.startTick)
        let moment = scene.goingOn(for: place.passed)
        XCTAssertLessThan(off(try skin(moment, hero.id, walk, 5), try skin(hero.scene, hero.id, attack.id, (Int(round) * 2 + 5) % length)), 2e-5)
        XCTAssertLessThan(off(try skin(moment, tall, walk, 5), try skin(scene, tall, walk, 5)), 1e-9)
        let carrier = try XCTUnwrap(moment.skeletons[hero.rig]?.carrier)
        XCTAssertNotEqual(carrier, scene.skeletons[hero.rig]?.carrier)
        XCTAssertEqual(try JSONDecoder().decode(RigCarrier.self, from: JSONEncoder().encode(carrier)), scene.skeletons[hero.rig]?.carrier)
        // A copy goes on with what the first one shows.
        let twin = try apply(.duplicateObjects(objectIDs: [tall], linked: false, offset: [2, 0, 0]), to: scene), id = try XCTUnwrap(twin.objectOrder.first { twin.objects[$0]?.name == "Tall.001" })
        for frame in [0, 9] { XCTAssertLessThan(off(try skin(twin, id, walk, frame), try skin(twin, tall, walk, frame)), 2e-5) }
        // A sampled clip holds its own keys only.
        let baked = try AnimationEvaluator.bakedAction(snapshot: scene, clipID: walk)
        for track in baked.tracks {
            guard case .jointRotation(hero.rig, _) = track.target else { continue }
            XCTAssertTrue(track.keyframes.allSatisfy { $0.value == track.keyframes[0].value }, "The first figure stays at rest in it.")
        }
        // Replacing or deleting the clip.
        let anew = try apply(try scene.humanMovesCommand(.init(moves: [.attack], style: .heavy, replaces: true), skeletonID: hero.rig).command, to: scene)
        XCTAssertEqual(anew.skeletons[hero.rig]?.carrier?.clipID, attack.id)
        let gone = try apply(.deleteClip(clipID: attack.id), to: scene)
        XCTAssertEqual(SceneEvaluator().evaluate(snapshot: gone, clipID: walk, frame: 3, quality: .full).diagnostics.filter { $0.severity == .error }.map(\.message), [])
    }

    /// Clothes share the bones of the body on purpose.
    func testClothesStayOnTheBonesTheyHadUnlessTheBodyIsCopiedToo() throws {
        let hero = try hero(), coat = ObjectID()
        var scene = hero.scene, object = try XCTUnwrap(scene.objects[hero.id])
        object = SceneObject(id: coat, name: "Coat", collectionID: object.collectionID, transform: object.transform, kind: object.kind)
        scene = try apply(.addObject(object: object), to: scene)
        XCTAssertEqual(scene.objects[coat]?.kind.meshData?.skinBinding?.skeletonID, hero.rig)
        let alone = try apply(.duplicateObjects(objectIDs: [coat], linked: false), to: scene)
        XCTAssertEqual(alone.skeletons.count, 1)
        XCTAssertEqual(alone.clips.count, scene.clips.count)
        let both = try apply(.duplicateObjects(objectIDs: [coat, hero.id], linked: false), to: scene), new = try XCTUnwrap(both.skeletons.keys.first { $0 != hero.rig })
        XCTAssertEqual(both.skeletons.count, 2)
        XCTAssertEqual(both.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == new }.count, 2)
    }

    /// Armatures from earlier versions have no carrier and stay in the world, exactly as before.
    func testAnArmatureWithoutACarrierIsLeftAlone() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.ikConstraints = [.init(endEffectorJointID: rig.joints[2].id, targetWorldPosition: [1, 1, 0])]
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(rig), as: UTF8.self).contains("carrier"))
        let plain = SkinningEvaluator.evaluateSkeleton(rig, objectWorldMatrices: [ObjectID(): Transform(translation: [3, 0, 0]).matrix])
        XCTAssertNil(plain.place)
        XCTAssertEqual(plain, SkinningEvaluator.evaluateSkeleton(rig))
    }
}
