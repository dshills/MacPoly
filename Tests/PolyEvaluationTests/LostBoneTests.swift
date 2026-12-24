import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Bones that are gone count like any other deleted target, and the moving characters carry what they hold.
final class LostBoneTests: XCTestCase {
    private func lost(_ scene: HeroScene) -> [(name: String, words: String, doc: DocumentSnapshot)] {
        var hero = scene.doc, rig = scene.doc, bone = scene.doc
        hero.objects[scene.hero] = nil
        hero.objectOrder.removeAll { $0 == scene.hero }
        // Another prop keeps the picture from being empty, and the figure without bones is not what this test is about.
        rig = hero
        rig.skeletons[scene.rig.id] = nil
        for index in bone.objects[scene.sword]!.constraints.indices {
            let link = BoneLink(skeletonID: scene.rig.id, jointID: JointID(), characterID: scene.hero)
            if bone.objects[scene.sword]!.constraints[index].targetBone != nil { bone.objects[scene.sword]!.constraints[index].targetBone = link }
            else { bone.objects[scene.sword]!.constraints[index].kind = .attachToBone(BoneAttachment(bone: link)) }
        }
        return [("character", "the object it follows was deleted", hero), ("armature", "the object it follows was deleted", rig), ("bone", "the bone it follows was deleted", bone)]
    }

    func testWhatHeldAnObjectIsGone() throws {
        var held = HeroScene()
        let own = try held.world(held.sword)
        held.pose(held.arm, [10, 20, 30])
        var looking = held
        try held.attach()
        let link = try looking.link(looking.hand)
        looking.doc.objects[looking.sword]?.constraints = [ObjectConstraint(name: "Look", kind: .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero), targetBone: link)]
        held.doc.objects[held.sword]?.constraints[0].name = "Hold"
        for (scene, name) in [(held, "Hold"), (looking, "Look")] {
            let evaluator = SceneEvaluator(), before = evaluator.evaluate(snapshot: scene.doc, frame: 0)
            XCTAssertTrue(before.missingTargetWarnings.isEmpty)
            XCTAssertFalse(before.diagnostics.contains { $0.code == RenderPacket.targetChoiceCode }, "It follows a bone, so nobody has to choose an object.")
            for (what, words, doc) in lost(scene) {
                let packet = evaluator.evaluate(snapshot: doc, frame: 0)
                XCTAssertFalse(packet.hasBlockingErrors, "\(what) \(packet.diagnostics.map(\.message))")
                XCTAssertTrue(packet.instances.contains { $0.objectID == scene.sword }, what)
                assertSamePlace(try XCTUnwrap(packet.worldMatrices[scene.sword]), own, 1e-12, what)
                XCTAssertEqual(packet.missingTargetWarnings.map(\.message), ["‘\(name)’ on ‘Sword’ has no effect, because \(words)."], what)
                XCTAssertEqual(packet.missingTargetWarnings.first?.targetEntity, scene.sword.uuidString)
                XCTAssertEqual(evaluator.evaluate(snapshot: scene.doc, frame: 0).worldMatrices, before.worldMatrices, "\(what): back with undo")
                XCTAssertTrue(BoneAttachmentMotion.frames(of: [scene.sword], in: doc, at: scene.still).isEmpty)
            }
        }
        // It can still be taken off the bone that is gone.
        for (what, _, doc) in lost(held) {
            var free = held
            free.doc = doc
            try free.apply(.changeAttachments(BoneAttachmentMotion.detach([held.sword], in: doc, at: held.still)))
            XCTAssertEqual(free.doc.objects[held.sword]?.isAttachedToBone, false, what)
            assertSamePlace(try free.world(held.sword), own, 1e-12, what)
        }
    }

    /// Deleting by hand or by a tool lets go first, so nothing is lost and the person reads what happened.
    func testDeletingTheHolderLetsGoAndSaysSo() throws {
        var s = HeroScene()
        try s.attach()
        s.pose(s.arm, [10, 20, 30])
        let there = try s.world(s.sword)
        for command in [DocumentCommand.deleteObjects(objectIDs: [s.hero], keepChildren: false), .updateSkeleton(skeleton: SkeletonResource(id: s.rig.id, name: s.rig.name, joints: Array(s.rig.joints.prefix(2))))] {
            var doc = s.doc
            if case .updateSkeleton = command { doc.objects[s.hero]?.kind = .empty }
            let result = try DocumentReducer.apply(command: BoneAttachmentMotion.releasing(command, in: doc, at: s.still), to: doc, selection: SelectionState()).get()
            XCTAssertTrue(result.diagnostics.contains { $0.message == "“Sword” let go and stays where it is." }, "\(result.diagnostics.map(\.message))")
            let packet = SceneEvaluator().evaluate(snapshot: result.snapshot, frame: 0)
            XCTAssertTrue(packet.missingTargetWarnings.isEmpty)
            assertSamePlace(try XCTUnwrap(packet.worldMatrices[s.sword]), there, 1e-9)
        }
    }

    /// Every move that holds a weapon, on low-poly and on detailed figures, standing anywhere in any size.
    func testMovingCharactersCarryTheirWeapon() throws {
        for (detail, moves) in [(CharacterBody.Detail.lowPoly, HumanMove.allCases), (.medium, [.run, .swordSlash, .bowShot])] {
            for move in moves {
                let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
                let made = try empty.characterCommand(CharacterBody(.tall, detail: detail), name: "Hero", objectID: id, at: [2, 0, -1], turn: 65, moves: .init(moves: [move]))
                var scene = try DocumentReducer.apply(command: made.command, to: empty, selection: SelectionState()).get().snapshot
                scene.objects[id]?.transform.scale *= 1.4
                let grip = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID, isBow: move.isBow))
                let hand = try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone }?.id)
                let weapon = SceneObject(name: "Weapon", collectionID: scene.rootCollectionID, transform: Transform(translation: grip.position, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .empty)
                scene = try DocumentReducer.apply(command: .addObject(object: weapon), to: scene, selection: SelectionState()).get().snapshot
                let clip = made.moves[0].clipID, evaluator = SceneEvaluator()
                func shown(_ scene: DocumentSnapshot, _ frame: Int) throws -> (weapon: simd_double4x4, hand: simd_double4x4) {
                    let packet = evaluator.evaluate(snapshot: scene, clipID: clip, frame: frame)
                    XCTAssertFalse(packet.hasBlockingErrors, "\(move) \(packet.diagnostics.map(\.message))")
                    return (try XCTUnwrap(packet.worldMatrices[weapon.id]), try XCTUnwrap(packet.skeletons.first { $0.id == made.skeletonID }?.jointWorldMatrices[hand]))
                }
                let first = scene.clips[clip]!.startFrame, last = scene.clips[clip]!.endFrame, start = try shown(scene, first)
                scene = try DocumentReducer.apply(command: .changeAttachments(BoneAttachmentMotion.attach([weapon.id], to: BoneAttachmentMotion.link(made.skeletonID, hand, in: scene), in: scene, at: .init(clipID: clip, frame: first))),
                                                  to: scene, selection: SelectionState()).get().snapshot
                for frame in [first, first + (last - first) / 3, first + (last - first) / 2, last] {
                    let now = try shown(scene, frame)
                    assertSamePlace(now.weapon, now.hand * start.hand.inverse * start.weapon, 1e-9, "\(detail) \(move) \(frame)")
                }
            }
        }
    }

    /// A character goes with its bones and moves in one step. What it carried is let go first and stays where the picture showed it.
    func testDeletingAWholeCharacterLeavesItsWeapon() throws {
        let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        let made = try empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, at: [2, 0, -1], turn: 65, moves: .init(moves: [.swordSlash]))
        var scene = try DocumentReducer.apply(command: made.command, to: empty, selection: SelectionState()).get().snapshot
        let grip = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID)), hand = try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone }?.id)
        let weapon = SceneObject(name: "Weapon", collectionID: scene.rootCollectionID, transform: Transform(translation: grip.position), kind: .empty)
        scene = try DocumentReducer.apply(command: .addObject(object: weapon), to: scene, selection: SelectionState()).get().snapshot
        let moment = BoneAttachmentMotion.Moment(clipID: made.moves[0].clipID, frame: 5)
        scene = try DocumentReducer.apply(command: .changeAttachments(BoneAttachmentMotion.attach([weapon.id], to: BoneAttachmentMotion.link(made.skeletonID, hand, in: scene), in: scene, at: moment)),
                                          to: scene, selection: SelectionState()).get().snapshot
        let there = try XCTUnwrap(SceneEvaluator().evaluate(snapshot: scene, clipID: moment.clipID, frame: moment.frame).worldMatrices[weapon.id])
        for keepChildren in [true, false] {
            let removal = FigureRemoval(of: [id], in: scene).command(deleting: [id], keepChildren: keepChildren, in: scene)
            let command = BoneAttachmentMotion.releasing(removal, in: scene, at: moment)
            XCTAssertEqual(command.undoLabel, removal.undoLabel)
            let left = try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot
            XCTAssertNil(left.objects[id])
            XCTAssertTrue(left.skeletons.isEmpty && left.clips.isEmpty, "\(left.skeletons.count) skeletons, \(left.clips.count) clips")
            XCTAssertEqual(left.objects[weapon.id]?.isAttachedToBone, false)
            let packet = SceneEvaluator().evaluate(snapshot: left, frame: 0)
            XCTAssertTrue(packet.missingTargetWarnings.isEmpty)
            assertSamePlace(try XCTUnwrap(packet.worldMatrices[weapon.id]), there, 1e-9)
        }
    }

    /// A move from another character is only a new clip. The hand goes on holding its sword in it, also when its bone has another name by now.
    func testABroughtMoveKeepsWhatTheHandHolds() throws {
        var scene = DocumentSnapshot.makeEmpty()
        func apply(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot }
        func add(_ build: CharacterBody.Build, _ name: String, at place: SIMD3<Double>, _ move: HumanMove) throws -> (rig: SkeletonID, clip: ClipID, hand: JointID, sword: ObjectID) {
            let made = try scene.characterCommand(CharacterBody(build), name: name, at: place, turn: 50, moves: .init(moves: [move]))
            try apply(made.command)
            let grip = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID)), hand = try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone }?.id)
            let sword = SceneObject(name: "\(name) Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: grip.position, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .empty)
            try apply(.addObject(object: sword))
            try apply(.changeAttachments(BoneAttachmentMotion.attach([sword.id], to: BoneAttachmentMotion.link(made.skeletonID, hand, in: scene), in: scene, at: .init(clipID: made.moves[0].clipID, frame: 0))))
            return (made.skeletonID, made.moves[0].clipID, hand, sword.id)
        }
        let hero = try add(.hero, "Hero", at: [2, 0, -1], .walk), friend = try add(.small, "Friend", at: [-2, 0, 1], .run)
        func bring(_ name: String?, replaces: Bool = false) throws -> BroughtMove {
            try scene.bringMove(SkeletonMotion(try XCTUnwrap(scene.clips[friend.clip]), of: friend.rig, in: scene), to: hero.rig, name: name, replaces: replaces, checks: false)
        }
        func shown(_ sword: ObjectID, _ rig: SkeletonID, _ hand: JointID, _ clip: ClipID, _ frame: Int) throws -> (sword: simd_double4x4, hand: simd_double4x4) {
            let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))")
            XCTAssertTrue(packet.missingTargetWarnings.isEmpty)
            return (try XCTUnwrap(packet.worldMatrices[sword]), try XCTUnwrap(packet.skeletons.first { $0.id == rig }?.jointWorldMatrices[hand]))
        }
        let start = try shown(hero.sword, hero.rig, hero.hand, hero.clip, 0), grip = start.hand.inverse * start.sword
        let others = try shown(friend.sword, friend.rig, friend.hand, friend.clip, 0), otherGrip = others.hand.inverse * others.sword
        // The bone gets another name, as in a rig from elsewhere. Its identity stays.
        var rig = try XCTUnwrap(scene.skeletons[hero.rig])
        let named = rig.joints
        rig.joints[try XCTUnwrap(rig.joints.firstIndex { $0.id == hero.hand })].name = "hand_r"
        try apply(.updateSkeleton(skeleton: rig))
        let objects = scene.objects

        for (name, replaces) in [("Hero Run", false), ("Hero Run", true), ("Hero Walk", true)] {
            let made = try bring(name, replaces: replaces)
            try apply(made.command)
            XCTAssertEqual(scene.skeletons[hero.rig]?.joints, rig.joints, name)
            for id in [hero.sword, friend.sword] { XCTAssertEqual(scene.objects[id], objects[id], name) }
            let link = try XCTUnwrap(scene.objects[hero.sword]?.constraints.first?.kind.attachment?.bone)
            XCTAssertEqual(scene.bone(link)?.name, "hand_r", name)
            var places = [SIMD4<Double>]()
            for frame in [0, made.clip.motion.frames / 3, made.clip.motion.frames / 2] {
                let now = try shown(hero.sword, hero.rig, hero.hand, made.clip.clipID, frame), other = try shown(friend.sword, friend.rig, friend.hand, made.clip.clipID, frame)
                assertSamePlace(now.sword, now.hand * grip, 1e-9, "\(name), frame \(frame)")
                assertSamePlace(other.sword, other.hand * otherGrip, 1e-9, "\(name), the friend, frame \(frame)")
                places.append(now.sword.columns.3)
            }
            XCTAssertGreaterThan(simd_distance(places[0], places[2]), 0.05, "The brought move swings the sword.")
        }

        // Letting go is a cue in the clip. Such a clip is not replaced, and the message says why. Under another name the move still comes.
        try apply(.changeAttachments(BoneAttachmentMotion.letGo([hero.sword], in: scene, at: .init(clipID: hero.clip, frame: 6))))
        let cues = scene.influenceCurves(of: [hero.sword])
        XCTAssertEqual(cues.map(\.clipID), [hero.clip])
        XCTAssertThrowsError(try bring("Hero Walk", replaces: true)) { XCTAssertTrue($0.localizedDescription.contains("“Hero Walk” also moves other things"), $0.localizedDescription) }
        // Ready moves follow the same rule. They look for the bones by their usual names.
        var usual = scene
        usual.skeletons[hero.rig]!.joints = named
        XCTAssertThrowsError(try usual.humanMovesCommand(.init(moves: [.walk], replaces: true), skeletonID: hero.rig, name: "Hero")) { XCTAssertTrue($0.localizedDescription.contains("“Hero Walk” also moves other things"), $0.localizedDescription) }
        try apply(bring("Hero Dash").command)
        XCTAssertEqual(scene.influenceCurves(of: [hero.sword]), cues)
    }

    /// Fewer triangles change the mesh of one object and nothing else: the hand holds on, and the sword has its own number.
    func testATriangleBudgetLeavesTheSwordInTheHand() throws {
        var scene = DocumentSnapshot.makeEmpty()
        func apply(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot }
        let hero = ObjectID(), made = try scene.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, at: [2, 0, -1], turn: 50, moves: .init(moves: [.swordSlash]))
        try apply(made.command)
        let clip = made.moves[0].clipID, grip = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID)), hand = try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone }?.id)
        let blade = try MeshHandle.cube(size: [0.05, 0.8, 0.02]).subdivideFaces(faceIDs: nil, cuts: 1).get().subdivideFaces(faceIDs: nil, cuts: 1).get()
        let sword = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: grip.position, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .mesh(.init(meshID: blade.meshID)))
        try apply(.addObject(object: sword, mesh: blade))
        try apply(.changeAttachments(BoneAttachmentMotion.attach([sword.id], to: BoneAttachmentMotion.link(made.skeletonID, hand, in: scene), in: scene, at: .init(clipID: clip, frame: 0))))
        func triangles(_ id: ObjectID) throws -> Int { try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }).triangleCount }
        func places() throws -> [simd_double4x4] {
            try [0, 6, 12].map { frame in
                let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame)
                XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))")
                XCTAssertTrue(packet.instances.contains { $0.objectID == sword.id })
                return try XCTUnwrap(packet.worldMatrices[sword.id])
            }
        }
        let before = try places(), rig = scene.skeletons[made.skeletonID], constraints = scene.objects[sword.id]?.constraints
        for (id, other, wanted) in [(hero, sword.id, 400), (sword.id, hero, 40)] {
            let own = try triangles(id), others = try triangles(other)
            try apply(scene.triangleBudget(.init(triangles: wanted), for: id, poses: scene.budgetPoses(for: id)).command)
            XCTAssertLessThanOrEqual(try triangles(id), wanted)
            XCTAssertLessThan(try triangles(id), own)
            XCTAssertEqual(try triangles(other), others, "Only the chosen object gets fewer.")
            XCTAssertEqual(scene.skeletons[made.skeletonID], rig)
            XCTAssertEqual(scene.objects[sword.id]?.constraints, constraints)
            for (now, then) in zip(try places(), before) { assertSamePlace(now, then, 1e-12) }
        }
    }
}
