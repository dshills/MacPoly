import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Things on the bones of a character that takes its armature along when it is moved, turned or resized.
final class CarriedAttachmentTests: XCTestCase {
    private struct Figure {
        let id: ObjectID, rig: SkeletonID, hand: JointID, clip: ClipID
    }

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState(), nextRevision: scene.revision + 1).get().snapshot
    }

    private func add(_ name: String, at place: SIMD3<Double> = .zero, turn: Double = 0, to scene: inout DocumentSnapshot) throws -> Figure {
        let id = ObjectID(), made = try scene.characterCommand(.init(), name: name, objectID: id, at: place, turn: turn, moves: .init(moves: [.walk]))
        scene = try apply(made.command, to: scene)
        let bone = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID)).bone
        return Figure(id: id, rig: made.skeletonID, hand: try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == bone }?.id), clip: made.moves[0].clipID)
    }

    private func sword(in hero: Figure, _ scene: inout DocumentSnapshot, name: String = "Sword") throws -> ObjectID {
        let mesh = MeshHandle.cube(size: [0.05, 0.8, 0.02]), grip = try XCTUnwrap(scene.weaponGrip(skeletonID: hero.rig)).position
        let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: grip, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .mesh(.init(meshID: mesh.meshID)))
        scene = try apply(.addObject(object: object, mesh: mesh), to: scene)
        return object.id
    }

    private func attach(_ id: ObjectID, _ hero: Figure, _ scene: DocumentSnapshot, frame: Int = 0, place: BoneAttachmentMotion.Place = .keep) throws -> DocumentSnapshot {
        try apply(.changeAttachments(BoneAttachmentMotion.attach([id], to: BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene), place: place, in: scene, at: .init(clipID: hero.clip, frame: frame))), to: scene)
    }

    /// The world matrices of an object and of the bone that holds it, from the evaluator that draws the canvas.
    private func shown(_ id: ObjectID, _ hero: Figure, _ scene: DocumentSnapshot, _ frame: Int, line: UInt = #line) throws -> (object: simd_double4x4, bone: simd_double4x4) {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: hero.clip, frame: frame)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)", line: line)
        return (try XCTUnwrap(packet.worldMatrices[id], line: line), try XCTUnwrap(packet.skeletons.first { $0.id == hero.rig }?.jointWorldMatrices[hero.hand], line: line))
    }

    /// The sword keeps its place below the bone at every frame.
    private func assertHeld(_ id: ObjectID, _ hero: Figure, _ scene: DocumentSnapshot, grip: simd_double4x4, _ note: String, line: UInt = #line) throws {
        for frame in [0, 3, 7, 12, 19] {
            let now = try shown(id, hero, scene, frame, line: line)
            assertSamePlace(now.object, now.bone * grip, 1e-8, "\(note), frame \(frame)", line: line)
        }
    }

    private let spots = [Transform(translation: [3, 0, -2]), Transform(translation: [-1, 0.5, 2], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 130)),
                         Transform(translation: [2, 0, 1], rotation: .fromEulerXYZDegrees([10, 70, 5]), scale: SIMD3(repeating: 0.5))]

    /// The whole story: attach, move, turn and resize, play, let go, and undo it all.
    func testASwordStaysInTheHandOfAMovedTurnedAndResizedHero() throws {
        for start in [Transform.identity, Transform(translation: [1, 0, 2], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 40))] {
            var scene = DocumentSnapshot.makeEmpty()
            let hero = try add("Hero", at: start.translation, turn: start == .identity ? 0 : 40, to: &scene), sword = try sword(in: hero, &scene), free = scene
            let before = try shown(sword, hero, scene, 0)
            let history = TransactionHistory(initialSnapshot: scene)
            XCTAssertTrue(history.commit(command: .changeAttachments(try BoneAttachmentMotion.attach([sword], to: BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene), in: scene, at: .init(clipID: hero.clip, frame: 0)))).isCommitted)
            let after = try shown(sword, hero, history.currentSnapshot, 0)
            assertSamePlace(after.object, before.object, 1e-9, "Attaching moves nothing.")
            let grip = after.bone.inverse * after.object
            try assertHeld(sword, hero, history.currentSnapshot, grip: grip, "as made")
            for (index, spot) in spots.enumerated() {
                XCTAssertTrue(history.commit(command: .setTransform(objectID: hero.id, transform: spot)).isCommitted)
                try assertHeld(sword, hero, history.currentSnapshot, grip: grip, "spot \(index)")
            }
            let size = try shown(sword, hero, history.currentSnapshot, 7).object
            for axis in [SIMD3<Double>(1, 0, 0), [0, 1, 0], [0, 0, 1]] { XCTAssertEqual(simd_length(size.transformDirection(axis)), 0.5, accuracy: 1e-9, "Half the hero, half the sword.") }

            let held = try shown(sword, hero, history.currentSnapshot, 9).object
            XCTAssertTrue(history.commit(command: .changeAttachments(try BoneAttachmentMotion.letGo([sword], in: history.currentSnapshot, at: .init(clipID: hero.clip, frame: 9)))).isCommitted)
            for frame in [9, 12, 19] { assertSamePlace(try shown(sword, hero, history.currentSnapshot, frame).object, held, 1e-6, "It stays where it was dropped.") }
            let early = try shown(sword, hero, history.currentSnapshot, 4)
            assertSamePlace(early.object, early.bone * grip, 1e-8, "Before the cue it is still in the hand.")
            while history.undoCount > 0 { _ = history.undo() }
            XCTAssertEqual(history.currentSnapshot.semanticHash(), free.semanticHash())
        }
    }

    func testAttachingPickingUpAndDetachingAfterTheHeroMoved() throws {
        for spot in spots {
            var scene = DocumentSnapshot.makeEmpty()
            let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene)
            scene = try apply(.setTransform(objectID: hero.id, transform: spot), to: scene)
            let sword = try sword(in: hero, &scene), lying = try shown(sword, hero, scene, 6).object
            let held = try attach(sword, hero, scene, frame: 6), now = try shown(sword, hero, held, 6)
            assertSamePlace(now.object, lying, 1e-8)
            try assertHeld(sword, hero, held, grip: now.bone.inverse * now.object, "attached there")
            let shownLast = try shown(sword, hero, held, 14).object
            let freed = try apply(.changeAttachments(BoneAttachmentMotion.detach([sword], in: held, at: .init(clipID: hero.clip, frame: 14))), to: held)
            assertSamePlace(try shown(sword, hero, freed, 14).object, shownLast, 1e-8, "detached")
            let link = try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene)
            let picked = try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: link, in: scene, at: .init(clipID: hero.clip, frame: 6))), to: scene)
            for frame in 0...6 { assertSamePlace(try shown(sword, hero, picked, frame).object, lying, 1e-6, "waiting \(frame)") }
            let taken = try shown(sword, hero, picked, 6), later = try shown(sword, hero, picked, 15)
            assertSamePlace(later.object, later.bone * taken.bone.inverse * taken.object, 1e-6, "carried")

            // Onto the bone: the origin lies on the head of the bone, also for a hero that was not made at the center.
            let onto = try shown(sword, hero, try attach(sword, hero, scene, frame: 6, place: .bone), 6)
            XCTAssertLessThan(simd_distance(onto.object.transformPoint(.zero), onto.bone.transformPoint(.zero)), 1e-8)
        }
    }

    /// A rider on a horse with a sword in the hand, while the horse walks along its own keys. Nothing may be a frame late.
    func testARiderWithASwordOnAMovingHorse() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let horse = try add("Horse", to: &scene), rider = try add("Rider", at: [0, 1, 0], to: &scene), sword = try sword(in: rider, &scene)
        let tracks = scene.clips[horse.clip]!.tracks
        let end = scene.clips[rider.clip]!.tick(atFrame: 20)
        scene.clips[rider.clip]?.tracks += tracks + [AnimationTrack(target: .objectTranslation(horse.id), keyframes: [Keyframe(tick: 0, value: .vec3(.zero)), Keyframe(tick: end, value: .vec3([6, 0, 1]))])]
        scene = try attach(sword, rider, scene)
        let first = try shown(sword, rider, scene, 0), grip = first.bone.inverse * first.object
        let saddle = try XCTUnwrap(scene.skeletons[horse.rig]?.joints.first)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.attach([rider.id], to: BoneAttachmentMotion.link(horse.rig, saddle.id, in: scene), in: scene, at: .init(clipID: rider.clip, frame: 0))), to: scene)
        assertSamePlace(try shown(sword, rider, scene, 0).object, first.object, 1e-8)
        try assertHeld(sword, rider, scene, grip: grip, "riding")
        // Compared with the horse's own bone, solved in the same frame.
        func seat(_ frame: Int) throws -> simd_double4x4 {
            let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: rider.clip, frame: frame)
            let bone = try XCTUnwrap(packet.skeletons.first { $0.id == horse.rig }?.jointWorldMatrices[saddle.id])
            return bone.inverse * (try XCTUnwrap(packet.worldMatrices[rider.id]))
        }
        let still = try seat(0)
        for frame in [4, 11, 20] { assertSamePlace(try seat(frame), still, 1e-8, "in the saddle, frame \(frame)") }
        XCTAssertGreaterThan(simd_distance(try shown(sword, rider, scene, 20).object.transformPoint(.zero), first.object.transformPoint(.zero)), 4)
        // One evaluator that plays through shows the same as a fresh one at each frame.
        let playing = SceneEvaluator()
        for frame in [0, 4, 11, 20, 11, 0] {
            assertSamePlace(try XCTUnwrap(playing.evaluate(snapshot: scene, clipID: rider.clip, frame: frame).worldMatrices[sword]), try shown(sword, rider, scene, frame).object, 1e-12, "replayed \(frame)")
        }
    }

    func testTheHeroCannotHangOnItsOwnBones() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", to: &scene), sword = try sword(in: hero, &scene)
        XCTAssertThrowsError(try attach(hero.id, hero, scene)) { XCTAssertTrue($0.localizedDescription.contains("not the character itself"), $0.localizedDescription) }
        scene = try attach(sword, hero, scene)
        // Through the sword, and through a rule that watches a bone.
        XCTAssertThrowsError(try apply(.reparentObject(objectID: hero.id, newParentID: sword, preserveWorld: true), to: scene)) {
            XCTAssertTrue($0.localizedDescription.contains("“Hero”") && $0.localizedDescription.contains("“Sword”"), $0.localizedDescription)
        }
        let follow = ObjectConstraint(kind: .copyLocation(targetObjectID: sword, useX: true, useY: true, useZ: true, offset: .zero))
        XCTAssertThrowsError(try apply(.addConstraint(objectID: hero.id, constraint: follow), to: scene)) { XCTAssertTrue($0.localizedDescription.contains("“Sword” follows a bone of “Hero”"), $0.localizedDescription) }
        // A bare bone link names no character, and the carrier alone closes the circle.
        let bare = ObjectConstraint(kind: .trackTo(targetObjectID: nil, trackAxis: .negZ, upAxis: .y), targetBone: BoneLink(skeletonID: hero.rig, jointID: hero.hand))
        XCTAssertThrowsError(try apply(.addConstraint(objectID: hero.id, constraint: bare), to: scene)) { XCTAssertTrue($0.localizedDescription.contains("carries that bone"), $0.localizedDescription) }
    }

    func testStretchedAndMirroredHeroesKeepUsableMatrices() throws {
        for scale in [SIMD3<Double>(2, 1, 0.5), [-1, 1, 1]] {
            var scene = DocumentSnapshot.makeEmpty()
            let hero = try add("Hero", to: &scene), sword = try sword(in: hero, &scene)
            scene = try attach(sword, hero, scene)
            let now = try shown(sword, hero, scene, 0), grip = now.bone.inverse * now.object
            scene = try apply(.setTransform(objectID: hero.id, transform: Transform(translation: [1, 0, 0], rotation: .fromEulerXYZDegrees([0, 50, 0]), scale: scale)), to: scene)
            try assertHeld(sword, hero, scene, grip: grip, "\(scale)")
            for frame in [0, 7] {
                let world = try shown(sword, hero, scene, frame).object
                XCTAssertTrue(world.isFinite && world.inverse.isFinite && abs(world.determinant) > 1e-3, "\(world)")
            }
        }
    }

    func testBonesAsTargetsFollowTheMovedHero() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [5, 5, 5]), kind: .empty)
        scene = try apply(.addObject(object: lamp, mesh: nil), to: scene)
        let link = try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene)
        XCTAssertEqual(link.characterID, hero.id)
        for (index, kind) in [ObjectConstraintKind.copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero), .trackTo(targetObjectID: nil, trackAxis: .negZ, upAxis: .y)].enumerated() {
            var ruled = try apply(.addConstraint(objectID: lamp.id, constraint: ObjectConstraint(kind: kind).following(link)), to: scene)
            for spot in [nil] + spots.map(Optional.some) {
                if let spot { ruled = try apply(.setTransform(objectID: hero.id, transform: spot), to: ruled) }
                for frame in [0, 11] {
                    let now = try shown(lamp.id, hero, ruled, frame), goal = now.bone.transformPoint(.zero), place = now.object.transformPoint(.zero)
                    if index == 0 { XCTAssertLessThan(simd_distance(place, goal), 1e-8) } else {
                        XCTAssertGreaterThan(simd_dot(simd_normalize(now.object.transformDirection([0, 0, -1])), simd_normalize(goal - place)), 1 - 1e-9)
                    }
                }
            }
        }
    }

    /// New axes for the hero, another skin that takes over the bones, and files whose bones know no carrier move nothing that is held.
    func testNewAxesHeirsAndSettledArmaturesLeaveTheSwordInPlace() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try sword(in: hero, &scene)
        scene = try attach(sword, hero, scene)
        scene = try apply(.setTransform(objectID: hero.id, transform: spots[2]), to: scene)
        func places(_ s: DocumentSnapshot, _ id: ObjectID) throws -> [simd_double4x4] { try [0, 8, 17].map { try XCTUnwrap(SceneEvaluator().evaluate(snapshot: s, clipID: hero.clip, frame: $0).worldMatrices[id]) } }
        func same(_ s: DocumentSnapshot, _ id: ObjectID, _ was: [simd_double4x4], _ note: String, line: UInt = #line) throws {
            for (a, b) in zip(try places(s, id), was) { assertSamePlace(a, b, 1e-7, note, line: line) }
        }
        let was = try places(scene, sword)
        try same(scene.settlingRigs(), sword, was, "settled")
        try same(try apply(.applyObjectTransform(objectID: hero.id, rotation: true, scale: true, makeUniqueIfShared: true), to: scene), sword, was, "applied")
        try same(try apply(.setOrigin(objectID: hero.id, newWorldOrigin: [4, 1, 0]), to: scene), sword, was, "new origin")

        // A second skin on the same bones takes them over when the hero is deleted, and keeps what it holds.
        let twin = ObjectID(), body = try XCTUnwrap(scene.objects[hero.id])
        var pair = try apply(.addObject(object: SceneObject(id: twin, name: "Twin", collectionID: body.collectionID, transform: Transform(translation: [4, 0, 0]), kind: body.kind)), to: scene)
        pair = try apply(.changeAttachments(BoneAttachmentMotion.attach([sword], to: BoneLink(skeletonID: hero.rig, jointID: hero.hand, characterID: twin), in: pair, at: .init(clipID: hero.clip, frame: 0))), to: pair)
        func rest(_ s: DocumentSnapshot) throws -> simd_double4x4 {
            var still = s
            still.clips = [:]
            still.renderSettings.activeClipID = nil
            return try XCTUnwrap(SceneEvaluator().evaluate(snapshot: still, clipID: nil, frame: 0).worldMatrices[sword])
        }
        let held = try rest(pair)
        let alone = try apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: [hero.id], keepChildren: false), in: pair, at: .init(clipID: hero.clip, frame: 0)), to: pair)
        XCTAssertEqual(alone.objects[sword]?.isAttachedToBone, true)
        XCTAssertEqual(alone.skeletons[hero.rig]?.carrier?.objectID, twin)
        assertSamePlace(try rest(alone), held, 1e-7, "The twin took over the bones.")
        // The goals of hands and feet went with the hero, so the walk is another one. The sword still stays in the hand.
        let first = try shown(sword, hero, alone, 0)
        try assertHeld(sword, hero, alone, grip: first.bone.inverse * first.object, "in the twin's hand")
    }

    /// A run reads only what it needs from the scene, and still finds the sword where the canvas shows it.
    func testPhysicsSeesTheSwordInTheHandOfAMovedHero() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try sword(in: hero, &scene)
        scene = try attach(sword, hero, scene)
        scene.objects[sword]?.physics = ObjectPhysics()
        let old = try PhysicsSetup(scene, sourceClipID: hero.clip).digest()
        scene = try apply(.setTransform(objectID: hero.id, transform: spots[2]), to: scene)
        let setup = PhysicsSetup(scene, sourceClipID: hero.clip)
        XCTAssertTrue(setup.placing.contains(hero.id))
        XCTAssertNotEqual(try setup.digest(), old, "A run made before the hero moved is out of date.")
        var sampler = PhysicsSampler(setup.trimmed(to: setup.placing), clipID: hero.clip)
        for frame in [0, 5, 16] {
            let world = try XCTUnwrap(sampler.sample(setup.tick(frame)).worlds[sword])
            assertSamePlace(world, try shown(sword, hero, scene, frame).object, 1e-9, "frame \(frame)")
        }

        // Another character is shown, and the hero goes on with its own walk. The run sees the same sword as the canvas.
        let guardsman = try add("Guard", at: [6, 0, 0], to: &scene)
        XCTAssertEqual(scene.skeletons[hero.rig]?.carrier?.clipID, hero.clip)
        let beside = PhysicsSetup(scene, sourceClipID: guardsman.clip)
        XCTAssertTrue(beside.isAnimated(beside.placing))
        var other = PhysicsSampler(beside.trimmed(to: beside.placing), clipID: guardsman.clip), places = [simd_double4x4]()
        for frame in [0, 5, 16] {
            let world = try XCTUnwrap(other.sample(beside.tick(frame)).worlds[sword])
            assertSamePlace(world, try XCTUnwrap(SceneEvaluator().evaluate(snapshot: scene, clipID: guardsman.clip, frame: frame).worldMatrices[sword]), 1e-9, "beside, frame \(frame)")
            assertSamePlace(world, try shown(sword, hero, scene, frame).object, 1e-9, "its own walk, frame \(frame)")
            places.append(world)
        }
        XCTAssertGreaterThan(simd_distance(places[0].columns.3, places[1].columns.3), 1e-3)
        let digest = try beside.digest()
        scene.clips[hero.clip]?.tracks.removeAll { if case .jointRotation = $0.target { true } else { false } }
        XCTAssertNotEqual(try PhysicsSetup(scene, sourceClipID: guardsman.clip).digest(), digest, "The run depends on the hero's own clip.")
    }
}
