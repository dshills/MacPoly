import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// What a duplicated character holds: copied together it goes to the copy's hand, and copied alone it stays where it was.
final class CopiedAttachmentTests: XCTestCase {
    private struct Figure {
        var id: ObjectID, rig: SkeletonID, hand: JointID, clip: ClipID
    }
    private let step = SIMD3<Double>(2, 0, 1), frames = [0, 5, 9, 14, 19]

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState(), nextRevision: scene.revision + 1).get().snapshot
    }

    private func add(_ name: String, at place: SIMD3<Double> = .zero, turn: Double = 0, to scene: inout DocumentSnapshot) throws -> Figure {
        let id = ObjectID(), made = try scene.characterCommand(.init(), name: name, objectID: id, at: place, turn: turn, moves: .init(moves: [.walk]))
        scene = try apply(made.command, to: scene)
        let bone = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID)).bone
        return Figure(id: id, rig: made.skeletonID, hand: try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == bone }?.id), clip: made.moves[0].clipID)
    }

    private func addSword(in hero: Figure, to scene: inout DocumentSnapshot) throws -> ObjectID {
        let mesh = MeshHandle.cube(size: [0.05, 0.8, 0.02]), grip = try XCTUnwrap(scene.weaponGrip(skeletonID: hero.rig)).position
        let object = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: grip, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .mesh(.init(meshID: mesh.meshID)))
        scene = try apply(.addObject(object: object, mesh: mesh), to: scene)
        return object.id
    }

    private func attach(_ id: ObjectID, _ hero: Figure, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try apply(.changeAttachments(BoneAttachmentMotion.attach([id], to: BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene), in: scene, at: .init(clipID: hero.clip, frame: 0))), to: scene)
    }

    private func world(_ id: ObjectID, _ clip: ClipID, _ frame: Int, _ scene: DocumentSnapshot, line: UInt = #line) throws -> simd_double4x4 {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)", line: line)
        return try XCTUnwrap(packet.worldMatrices[id], line: line)
    }

    private func hand(_ hero: Figure, _ frame: Int, _ scene: DocumentSnapshot, clip: ClipID? = nil, line: UInt = #line) throws -> simd_double4x4 {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip ?? hero.clip, frame: frame)
        return try XCTUnwrap(packet.skeletons.first { $0.id == hero.rig }?.jointWorldMatrices[hero.hand], line: line)
    }

    private func beside(_ matrix: simd_double4x4) -> simd_double4x4 { Transform(translation: step).matrix * matrix }

    /// Copies in one undo step, and says which copy belongs to which object.
    private func copy(_ ids: [ObjectID], in scene: DocumentSnapshot, linked: Bool = false, line: UInt = #line) throws -> (scene: DocumentSnapshot, copies: [ObjectID: ObjectID]) {
        let history = TransactionHistory(initialSnapshot: scene)
        if case .failed(let error) = history.commit(command: .duplicateObjects(objectIDs: ids, linked: linked, offset: step)) { throw error }
        let result = history.currentSnapshot, made = history.currentSelection.selectedObjectIDs
        XCTAssertEqual(made.count, ids.count, line: line)
        XCTAssertNoThrow(try result.validateBoneAttachments(), line: line)
        XCTAssertNoThrow(try result.propertyAnimation?.validate(in: result), line: line)
        XCTAssertEqual(history.undoCount, 1, line: line)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "One undo step removes everything.", line: line)
        return (result, Dictionary(uniqueKeysWithValues: zip(ids, made)))
    }

    private func twin(of hero: Figure, _ made: (scene: DocumentSnapshot, copies: [ObjectID: ObjectID]), from old: DocumentSnapshot) throws -> Figure {
        let id = try XCTUnwrap(made.copies[hero.id]), rig = try XCTUnwrap(made.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID)
        XCTAssertNotEqual(rig, hero.rig)
        let bone = old.skeletons[hero.rig]?.joints.first { $0.id == hero.hand }?.name
        let clips = made.scene.clips.values.filter { clip in old.clips[clip.id] == nil && clip.tracks.contains { if case .jointRotation(rig, _) = $0.target { true } else { false } } && clip.name.hasSuffix(old.clips[hero.clip]!.name.split(separator: " ").last!) }
        return Figure(id: id, rig: rig, hand: try XCTUnwrap(made.scene.skeletons[rig]?.joints.first { $0.name == bone }?.id), clip: try XCTUnwrap(clips.first).id)
    }

    func testHeroAndSwordTogether() throws {
        for linked in [false, true] {
            var scene = DocumentSnapshot.makeEmpty()
            let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene)
            scene = try attach(sword, hero, scene)
            scene = try apply(.setTransform(objectID: hero.id, transform: Transform(translation: [2, 0, 1], rotation: .fromEulerXYZDegrees([10, 70, 5]), scale: SIMD3(repeating: 0.5))), to: scene)
            // The order of the choice makes no difference.
            for ids in [[hero.id, sword], [sword, hero.id]] {
                let made = try copy(ids, in: scene, linked: linked), second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
                let link = try XCTUnwrap(made.scene.objects[blade]?.constraints.first?.kind.attachment?.bone)
                XCTAssertEqual(link, BoneLink(skeletonID: second.rig, jointID: second.hand, characterID: second.id))
                XCTAssertEqual(made.scene.objects[sword], scene.objects[sword])
                for frame in frames {
                    assertSamePlace(try world(blade, second.clip, frame, made.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-8, "copy, frame \(frame)")
                    assertSamePlace(try world(sword, hero.clip, frame, made.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)")
                }
                // Each of them is on its own from here on, also when the first one is gone.
                let grip = try hand(second, 0, made.scene).inverse * world(blade, second.clip, 0, made.scene)
                var later = try apply(.setTransform(objectID: second.id, transform: Transform(translation: [-3, 1, 0], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 200))), to: made.scene)
                assertSamePlace(try world(sword, hero.clip, 9, later), try world(sword, hero.clip, 9, scene), 1e-12)
                later = try apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: [hero.id], keepChildren: false), in: later, at: .init(clipID: hero.clip, frame: 0)), to: later)
                XCTAssertEqual(later.objects[sword]?.isAttachedToBone, false)
                for frame in frames { assertSamePlace(try world(blade, second.clip, frame, later), try hand(second, frame, later) * grip, 1e-8, "alone, frame \(frame)") }
            }
        }
    }

    func testOnlyTheSwordOrOnlyTheHero() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene)
        scene = try attach(sword, hero, scene)
        let blades = try copy([sword], in: scene), blade = try XCTUnwrap(blades.copies[sword])
        XCTAssertEqual(blades.scene.skeletons.count, 1)
        XCTAssertEqual(blades.scene.clips.count, scene.clips.count)
        XCTAssertEqual(blades.scene.objects[blade]?.constraints.first?.kind, scene.objects[sword]?.constraints.first?.kind, "The same bone, the same grip.")
        let grip = try hand(hero, 0, blades.scene).inverse * world(blade, hero.clip, 0, blades.scene)
        for frame in frames { assertSamePlace(try world(blade, hero.clip, frame, blades.scene), try hand(hero, frame, blades.scene) * grip, 1e-8) }

        let heroes = try copy([hero.id], in: scene), second = try twin(of: hero, heroes, from: scene)
        XCTAssertFalse(heroes.scene.objects.values.contains { $0.constraints.contains { $0.bone?.skeletonID == second.rig } }, "Empty hands.")
        XCTAssertEqual(heroes.scene.objects[sword], scene.objects[sword])
        for frame in frames {
            assertSamePlace(try world(sword, hero.clip, frame, heroes.scene), try world(sword, hero.clip, frame, scene), 1e-12)
            assertSamePlace(try world(sword, second.clip, frame, heroes.scene), try world(sword, second.clip, 0, heroes.scene), 1e-12, "The second hero moves no sword.")
        }
    }

    /// Picked up at frame 5 and dropped at frame 14, in the copy too.
    func testCuesGoAlong() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene)
        let link = try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: link, in: scene, at: .init(clipID: hero.clip, frame: 5))), to: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: scene, at: .init(clipID: hero.clip, frame: 14))), to: scene)
        let clip = try XCTUnwrap(scene.clips[hero.clip]), all = [0, 3, 5, 8, 13, 14, 17, 25]
        let made = try copy([hero.id, sword], in: scene), second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
        let cues = made.scene.influenceCurves(of: [blade])
        XCTAssertEqual(cues.map(\.clipID), [second.clip], "In the copy's own clip, and in no other.")
        XCTAssertEqual(cues.first?.keys.map(\.tick), scene.influenceCurves(of: [sword]).first?.keys.map(\.tick))
        XCTAssertEqual(cues.first?.keys.last?.tick, clip.tick(atFrame: 14))
        // Its cues do not keep a sword from being deleted.
        XCTAssertNil(try apply(.deleteObjects(objectIDs: [sword], keepChildren: false), to: scene).propertyAnimation)
        XCTAssertEqual(try apply(.deleteObjects(objectIDs: [sword], keepChildren: false), to: made.scene).propertyAnimation?.curves, cues)
        XCTAssertEqual(made.scene.clips[hero.clip], clip)
        XCTAssertEqual(made.scene.influenceCurves(of: [sword]), scene.influenceCurves(of: [sword]))
        for frame in all {
            assertSamePlace(try world(blade, second.clip, frame, made.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-6, "copy, frame \(frame)")
            assertSamePlace(try world(sword, hero.clip, frame, made.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)")
        }

        // The sword alone: the same hand takes it at the same frame, and it falls where the hand held it, without a jump.
        let blades = try copy([sword], in: scene), other = try XCTUnwrap(blades.copies[sword])
        XCTAssertEqual(blades.scene.influenceCurves(of: [other]).map(\.clipID), [hero.clip])
        XCTAssertEqual(blades.scene.clips.count, scene.clips.count)
        for frame in [0, 3, 5] { assertSamePlace(try world(other, hero.clip, frame, blades.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-6, "waiting, frame \(frame)") }
        let grip = try hand(hero, 5, blades.scene).inverse * world(other, hero.clip, 5, blades.scene)
        for frame in [8, 13, 14] { assertSamePlace(try world(other, hero.clip, frame, blades.scene), try hand(hero, frame, blades.scene) * grip, 1e-6, "held, frame \(frame)") }
        for frame in [17, 25] { assertSamePlace(try world(other, hero.clip, frame, blades.scene), try world(other, hero.clip, 14, blades.scene), 1e-9, "dropped, frame \(frame)") }
        for frame in all { assertSamePlace(try world(sword, hero.clip, frame, blades.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)") }
    }

    /// An animation made of strips has its cues on a layer of its own, which both swords share.
    func testCuesOnThePropsLayerStay() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", to: &scene), sword = try addSword(in: hero, to: &scene)
        var story = AnimationClip(name: "Story", fps: scene.clips[hero.clip]!.fps, startFrame: 0, endFrame: 30)
        story.action = ActionSettings(layers: [ActionLayer(name: "Moves", strips: [ActionStrip(clip: scene.clips[hero.clip]!)])])
        scene.clips[story.id] = story
        for (action, frame) in [(BoneAttachmentRequest.Action.pickUp, 5), (.letGo, 14)] {
            scene = try apply(BoneAttachmentMotion.command(for: .init(action: action, objectIDs: [sword], skeletonID: hero.rig, jointID: hero.hand, movesOntoBone: false, clipID: story.id, frame: frame), in: scene).command, to: scene)
        }
        let made = try copy([hero.id, sword], in: scene), second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
        XCTAssertEqual(made.scene.influenceCurves(of: [blade]).map(\.clipID), scene.influenceCurves(of: [sword]).map(\.clipID))
        for frame in frames { assertSamePlace(try world(sword, story.id, frame, made.scene), try world(sword, story.id, frame, scene), 1e-12) }
        let grip = try hand(second, 5, made.scene, clip: story.id).inverse * world(blade, story.id, 5, made.scene)
        assertSamePlace(try world(blade, story.id, 9, made.scene), try hand(second, 9, made.scene, clip: story.id) * grip, 1e-6)
        assertSamePlace(try world(blade, story.id, 20, made.scene), beside(try world(sword, story.id, 20, scene)), 1e-6, "Dropped beside the first one.")
    }

    /// One clip moves both the horse and its rider, who gets off at frame 14.
    func testRiderHorseAndSwordBecomeASecondGroup() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let horse = try add("Horse", to: &scene), rider = try add("Rider", at: [0, 1, 0], to: &scene), sword = try addSword(in: rider, to: &scene)
        let steps = scene.clips[horse.clip]!.tracks
        scene.clips[rider.clip]?.tracks += steps
        scene = try attach(sword, rider, scene)
        let saddle = try XCTUnwrap(scene.skeletons[horse.rig]?.joints.first)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.attach([rider.id], to: BoneAttachmentMotion.link(horse.rig, saddle.id, in: scene), in: scene, at: .init(clipID: rider.clip, frame: 0))), to: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.letGo([rider.id], in: scene, at: .init(clipID: rider.clip, frame: 14))), to: scene)

        let ids = [horse.id, rider.id, sword], made = try copy(ids, in: scene), second = try twin(of: rider, made, from: scene)
        XCTAssertEqual(made.scene.skeletons.count, 4)
        XCTAssertEqual(made.scene.clips.count, scene.clips.count * 2, "A clip that moves two figures is copied once.")
        XCTAssertEqual(made.scene.clips[second.clip]?.name, "Rider.001 Walk")
        for frame in frames {
            for id in ids {
                assertSamePlace(try world(made.copies[id]!, second.clip, frame, made.scene), beside(try world(id, rider.clip, frame, scene)), 1e-6, "\(scene.objects[id]!.name), frame \(frame)")
                assertSamePlace(try world(id, rider.clip, frame, made.scene), try world(id, rider.clip, frame, scene), 1e-12, "first \(scene.objects[id]!.name), frame \(frame)")
            }
        }
        // The second horse carries its own rider and sword, and needs nothing of the first group.
        let turned = try apply(.setTransform(objectID: made.copies[horse.id]!, transform: Transform(translation: [0, 0, 6], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90))), to: made.scene)
        for frame in [0, 9] {
            let base = try world(made.copies[horse.id]!, second.clip, frame, turned), first = try world(horse.id, rider.clip, frame, scene)
            for id in [rider.id, sword] { assertSamePlace(try world(made.copies[id]!, second.clip, frame, turned), try base * first.inverse * world(id, rider.clip, frame, scene), 1e-6, "turned, frame \(frame)") }
        }
        let alone = try apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: ids, keepChildren: false), in: made.scene, at: .init(clipID: rider.clip, frame: 0)), to: made.scene)
        for id in ids { assertSamePlace(try world(made.copies[id]!, second.clip, 9, alone), try world(made.copies[id]!, second.clip, 9, made.scene), 1e-9) }
    }

    func testBonesAsTargetsPointToTheCopy() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [5, 5, 5]), kind: .empty)
        scene = try apply(.addObject(object: lamp, mesh: nil), to: scene)
        let full = try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene)
        for link in [full, BoneLink(skeletonID: hero.rig, jointID: hero.hand)] {
            let rule = ObjectConstraint(kind: .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero)).following(link)
            let ruled = try apply(.addConstraint(objectID: lamp.id, constraint: rule), to: scene)
            let both = try copy([hero.id, lamp.id], in: ruled), second = try twin(of: hero, both, from: ruled), light = try XCTUnwrap(both.copies[lamp.id])
            if link.characterID != nil {
                XCTAssertEqual(both.scene.objects[light]?.constraints.first?.targetBone, BoneLink(skeletonID: second.rig, jointID: second.hand, characterID: second.id))
                for frame in frames { XCTAssertLessThan(simd_distance(try world(light, second.clip, frame, both.scene).transformPoint(.zero), try hand(second, frame, both.scene).transformPoint(.zero)), 1e-8) }
            } else {
                XCTAssertEqual(both.scene.objects[light]?.constraints.first?.targetBone, BoneLink(skeletonID: second.rig, jointID: second.hand))
            }
            XCTAssertEqual(both.scene.objects[lamp.id], ruled.objects[lamp.id])
            let alone = try copy([lamp.id], in: ruled)
            XCTAssertEqual(alone.scene.objects[alone.copies[lamp.id]!]?.constraints.first?.targetBone, link)
        }
    }

    /// From another project, and as an asset of the open one.
    func testAKnightWithASwordFromTheLibrary() throws {
        var shop = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", to: &shop), sword = try addSword(in: hero, to: &shop)
        shop = try apply(.reparentObject(objectID: sword, newParentID: hero.id, preserveWorld: true), to: shop)
        shop = try attach(sword, hero, shop)
        shop = try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: shop, at: .init(clipID: hero.clip, frame: 14))), to: shop)
        let target = AssetTarget(kind: .object, id: hero.id.rawValue)
        func check(_ scene: DocumentSnapshot, _ id: ObjectID, _ was: DocumentSnapshot, line: UInt = #line) throws {
            let blade = try XCTUnwrap(scene.objects.values.first { $0.parentID == id && $0.isAttachedToBone }, line: line), link = try XCTUnwrap(blade.constraints.first?.kind.attachment?.bone, line: line)
            XCTAssertEqual(link.characterID, id, line: line)
            XCTAssertEqual(link.skeletonID, scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID, line: line)
            let clip = try XCTUnwrap(scene.influenceCurves(of: [blade.id]).first?.clipID, line: line)
            XCTAssertNil(was.clips[clip], "The cue is in a clip that came along.", line: line)
            for frame in frames {
                let shown = try world(id, clip, frame, scene).inverse * world(blade.id, clip, frame, scene)
                assertSamePlace(shown, try world(hero.id, hero.clip, frame, shop).inverse * world(sword, hero.clip, frame, shop), 1e-6, "frame \(frame)", line: line)
            }
        }
        var scene = DocumentSnapshot.makeEmpty()
        for place in [SIMD3<Double>(3, 0, 1), [-2, 0, 4]] {
            let was = scene, added = try AssetImport(target, from: shop, path: "Shop.macpoly", method: .reuse, into: scene, placement: Transform(translation: place, rotation: Quatd(axis: [0, 1, 0], angleDegrees: 50)).matrix)
            scene = try apply(added.command, to: scene)
            try check(scene, try XCTUnwrap(added.objectID), was)
        }
        let again = try AssetImport(target, from: shop, path: "", method: .reuse, into: shop, placement: Transform(translation: [0, 0, 5]).matrix)
        try check(try apply(again.command, to: shop), try XCTUnwrap(again.objectID), shop)
    }
}
