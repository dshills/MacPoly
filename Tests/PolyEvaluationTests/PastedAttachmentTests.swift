import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Copy and paste treat what a character holds the way Duplicate does. In another project, only what is copied together stays together.
final class PastedAttachmentTests: XCTestCase {
    private struct Figure {
        var id: ObjectID, rig: SkeletonID, hand: JointID, clip: ClipID
    }
    private let step = SIMD3<Double>(2, 0, 1), frames = [0, 5, 9, 14, 19]

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState(), nextRevision: scene.revision + 1).get().snapshot
    }

    private func add(_ name: String, at place: SIMD3<Double> = .zero, turn: Double = 0, move: HumanMove = .walk, to scene: inout DocumentSnapshot) throws -> Figure {
        let id = ObjectID(), made = try scene.characterCommand(.init(), name: name, objectID: id, at: place, turn: turn, moves: .init(moves: [move]))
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

    private func show(_ clip: ClipID, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var render = scene.renderSettings
        render.activeClipID = clip
        return try apply(.updateRenderSettings(render), to: scene)
    }

    private func beside(_ matrix: simd_double4x4) -> simd_double4x4 { Transform(translation: step).matrix * matrix }

    private func twin(of hero: Figure, _ made: (scene: DocumentSnapshot, copies: [ObjectID: ObjectID]), from old: DocumentSnapshot) throws -> Figure {
        let id = try XCTUnwrap(made.copies[hero.id]), rig = try XCTUnwrap(made.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID)
        XCTAssertNotEqual(rig, hero.rig)
        let bone = old.skeletons[hero.rig]?.joints.first { $0.id == hero.hand }?.name
        let clips = made.scene.clips.values.filter { clip in old.clips[clip.id] == nil && clip.tracks.contains { if case .jointRotation(rig, _) = $0.target { true } else { false } } && clip.name.hasSuffix(old.clips[hero.clip]!.name.split(separator: " ").last!) }
        return Figure(id: id, rig: rig, hand: try XCTUnwrap(made.scene.skeletons[rig]?.joints.first { $0.name == bone }?.id), clip: try XCTUnwrap(clips.first).id)
    }

    private typealias Moment = BoneAttachmentMotion.Moment

    /// Pastes in one undo step, and says which copy belongs to which object.
    private func paste(_ clip: ObjectClip, _ ids: [ObjectID], in scene: DocumentSnapshot, offset: SIMD3<Double>? = nil, line: UInt = #line) throws
        -> (scene: DocumentSnapshot, copies: [ObjectID: ObjectID], notes: [String]) {
        let history = TransactionHistory(initialSnapshot: scene), paste = try scene.paste(clip, offset: offset ?? step)
        if case .failed(let error) = history.commit(command: paste.command) { throw error }
        let result = history.currentSnapshot
        XCTAssertEqual(history.currentSelection.selectedObjectIDs, paste.objects, line: line)
        XCTAssertTrue(Set(ids).isSubset(of: clip.objects), line: line)
        XCTAssertEqual(result.objects.count, scene.objects.count + paste.objects.count, "Nothing else comes along.", line: line)
        XCTAssertNoThrow(try result.validateBoneAttachments(), line: line)
        XCTAssertNoThrow(try result.validateLibraryClosure(), line: line)
        for rig in result.skeletons.values {
            if let carrier = rig.carrier {
                XCTAssertNotNil(result.objects[carrier.objectID], line: line)
                XCTAssertTrue(carrier.clipID.map { result.clips[$0] != nil } ?? true, line: line)
            }
        }
        XCTAssertEqual(history.undoCount, 1, line: line)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "One undo step removes everything.", line: line)
        return (result, Dictionary(uniqueKeysWithValues: zip(clip.objects, paste.objects)), paste.notes)
    }

    private func copyAndPaste(_ ids: [ObjectID], from scene: DocumentSnapshot, to other: DocumentSnapshot? = nil, at moment: Moment? = nil, offset: SIMD3<Double>? = nil, line: UInt = #line) throws
        -> (scene: DocumentSnapshot, copies: [ObjectID: ObjectID], notes: [String]) {
        let clip = try BoneAttachmentMotion.copy(ids, in: scene, at: moment ?? .first(of: scene))
        XCTAssertEqual(Set(clip.objects), scene.objectSubtrees(rootedAt: Set(scene.withCompanions(ids))), "With what belongs to a figure, and nothing else.", line: line)
        return try paste(clip, ids, in: other ?? scene, offset: offset, line: line)
    }

    private func cut(_ ids: [ObjectID], in scene: DocumentSnapshot, at moment: Moment) throws -> DocumentSnapshot {
        try apply(BoneAttachmentMotion.releasing(scene.cutObjects(ids), in: scene, at: moment), to: scene)
    }

    /// The hero takes its sword at frame 5 and drops it at frame 14.
    private func story() throws -> (scene: DocumentSnapshot, hero: Figure, sword: ObjectID) {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene)
        let link = try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: link, in: scene, at: .init(clipID: hero.clip, frame: 5))), to: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: scene, at: .init(clipID: hero.clip, frame: 14))), to: scene)
        return (try show(hero.clip, scene), hero, sword)
    }

    private let all = [0, 3, 5, 8, 13, 14, 17, 25]

    func testHeroAndSwordTogether() throws {
        let (scene, hero, sword) = try story()
        let made = try copyAndPaste([hero.id, sword], from: scene), second = try twin(of: hero, (made.scene, made.copies), from: scene), blade = try XCTUnwrap(made.copies[sword])
        XCTAssertEqual(made.scene.objects[blade]?.constraints.first?.kind.attachment?.bone, BoneLink(skeletonID: second.rig, jointID: second.hand, characterID: second.id))
        XCTAssertEqual(made.scene.influenceCurves(of: [blade]).map(\.clipID), [second.clip])
        XCTAssertEqual(made.scene.skeletons[second.rig]?.carrier?.clipID, second.clip)
        XCTAssertEqual(made.scene.clips.count, scene.clips.count + 1)
        XCTAssertEqual(made.scene.clips[hero.clip], scene.clips[hero.clip])
        for frame in all {
            assertSamePlace(try world(blade, second.clip, frame, made.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-6, "copy, frame \(frame)")
            assertSamePlace(try world(sword, hero.clip, frame, made.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)")
        }
        // Another project gets the same story, also twice, and each hero there is on its own.
        let clip = try BoneAttachmentMotion.copy([hero.id, sword], in: scene, at: .init(clipID: hero.clip, frame: 9))
        let one = try paste(clip, [hero.id, sword], in: .makeEmpty(), offset: .zero), two = try paste(clip, [hero.id, sword], in: one.scene)
        XCTAssertEqual(two.scene.skeletons.count, 2)
        XCTAssertEqual(Set(two.scene.skeletons.values.flatMap { $0.joints.map(\.id) }).count, two.scene.skeletons.values.map(\.joints.count).reduce(0, +), "No bone has the name of another.")
        XCTAssertTrue(two.notes.isEmpty, "\(two.notes)")
        for (made, moves) in [(one, false), (two, true)] {
            let id = try XCTUnwrap(made.copies[hero.id]), rig = try XCTUnwrap(two.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID), own = try XCTUnwrap(two.scene.skeletons[rig]?.carrier?.clipID)
            XCTAssertEqual(two.scene.influenceCurves(of: [made.copies[sword]!]).map(\.clipID), [own])
            for frame in all {
                let place = try world(sword, hero.clip, frame, scene)
                assertSamePlace(try world(made.copies[sword]!, own, frame, two.scene), moves ? beside(place) : place, 1e-6, "elsewhere, frame \(frame)")
            }
        }
    }

    func testOnlyTheSwordInTheSameProjectStaysOnItsHand() throws {
        let (scene, hero, sword) = try story()
        let made = try copyAndPaste([sword], from: scene), blade = try XCTUnwrap(made.copies[sword])
        XCTAssertEqual(made.scene.objects[blade]?.constraints.first?.kind, scene.objects[sword]?.constraints.first?.kind, "The same bone, the same grip.")
        XCTAssertEqual(made.scene.skeletons, scene.skeletons)
        XCTAssertEqual(made.scene.clips.count, scene.clips.count)
        XCTAssertTrue(made.notes.isEmpty, "\(made.notes)")
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: .duplicateObjects(objectIDs: [sword], linked: false, offset: step)).isCommitted)
        let duplicate = try XCTUnwrap(history.currentSelection.activeObjectID)
        for frame in all {
            assertSamePlace(try world(blade, hero.clip, frame, made.scene), try world(duplicate, hero.clip, frame, history.currentSnapshot), 1e-12, "like a duplicate, frame \(frame)")
            assertSamePlace(try world(sword, hero.clip, frame, made.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)")
        }
        // Pasted in place, both are the same sword at every moment.
        let inPlace = try copyAndPaste([sword], from: scene, offset: .zero)
        for frame in all { assertSamePlace(try world(inPlace.copies[sword]!, hero.clip, frame, inPlace.scene), try world(sword, hero.clip, frame, scene), 1e-9, "in place, frame \(frame)") }
    }

    func testOnlyTheSwordInAnotherProjectStandsFree() throws {
        let (scene, hero, sword) = try story()
        var held = DocumentSnapshot.makeEmpty()
        let knight = try add("Knight", at: [1, 0, 2], turn: 40, to: &held), blade = try addSword(in: knight, to: &held)
        held = try attach(blade, knight, held)
        for (source, id, clip) in [(scene, sword, hero.clip), (held, blade, knight.clip)] {
            for frame in [0, 9, 20] {
                for locked in [false, true] {
                    var from = source
                    if locked { from = try apply(.setLocked(objectIDs: from.objectOrder, locked: true), to: from) }
                    let made = try copyAndPaste([id], from: from, to: .makeEmpty(), at: .init(clipID: clip, frame: frame), offset: .zero), copy = try XCTUnwrap(made.copies[id])
                    XCTAssertEqual(made.scene.objects.count, 1)
                    XCTAssertEqual(made.scene.objects[copy]?.constraints, [])
                    XCTAssertTrue(made.scene.skeletons.isEmpty && made.scene.clips.isEmpty && made.scene.propertyAnimation == nil)
                    XCTAssertEqual(made.notes.count, 1)
                    XCTAssertTrue(made.notes[0].contains("stands free"), made.notes[0])
                    assertSamePlace(made.scene.worldMatrix(objectID: copy), try world(id, clip, frame, source), 1e-6, "frame \(frame)")
                }
            }
        }
        XCTAssertGreaterThan(simd_distance(try world(blade, knight.clip, 0, held).columns.3, try world(blade, knight.clip, 9, held).columns.3), 1e-3)
    }

    /// Copied in the middle of a slash by a hero who also slides forward. Elsewhere, everything stands where it was seen.
    func testCopiesInTheMiddleOfASlashStayInPlace() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, move: .swordSlash, to: &scene), sword = try addSword(in: hero, to: &scene)
        scene = try show(hero.clip, attach(sword, hero, scene))
        let bag = SceneObject(name: "Bag", collectionID: scene.rootCollectionID, parentID: hero.id, transform: Transform(translation: [0.2, 1, -0.2]), kind: .empty)
        let cart = SceneObject(name: "Cart", collectionID: scene.rootCollectionID, kind: .empty)
        for object in [bag, cart] { scene = try apply(.addObject(object: object, mesh: nil), to: scene) }
        let start = try XCTUnwrap(scene.objects[hero.id]).transform.translation, clip = try XCTUnwrap(scene.clips[hero.clip]), middle = (clip.startFrame + clip.endFrame) / 2
        func slide(_ id: ObjectID, _ from: SIMD3<Double>, _ to: SIMD3<Double>) -> AnimationTrack {
            AnimationTrack(target: .objectTranslation(id), keyframes: [Keyframe(tick: clip.tick(atFrame: clip.startFrame), value: .vec3(from)), Keyframe(tick: clip.tick(atFrame: clip.endFrame), value: .vec3(to))])
        }
        scene.clips[hero.clip]?.tracks += [slide(hero.id, start, start + [3, 0, 1]), slide(cart.id, .zero, [0, 0, 4])]
        // A held sword goes with the hand, whoever its parent is.
        scene.objects[sword]?.parentID = cart.id
        let now = Moment(clipID: hero.clip, frame: middle)
        for id in [sword, bag.id, cart.id] {
            XCTAssertGreaterThan(simd_distance(try world(id, hero.clip, middle, scene).columns.3, try world(id, hero.clip, clip.startFrame, scene).columns.3), 0.1, "It is on the move.")
        }
        let home = try copyAndPaste([sword], from: scene, at: now, offset: .zero)
        for frame in [clip.startFrame, middle, clip.endFrame] {
            assertSamePlace(try world(home.copies[sword]!, hero.clip, frame, home.scene), try world(sword, hero.clip, frame, scene), 1e-9, "the same hand, frame \(frame)")
        }
        let alone = try copyAndPaste([sword], from: scene, to: .makeEmpty(), at: now, offset: .zero)
        assertSamePlace(alone.scene.worldMatrix(objectID: alone.copies[sword]!), try world(sword, hero.clip, middle, scene), 1e-6, "the sword alone")
        let pair = try copyAndPaste([sword, bag.id], from: scene, to: .makeEmpty(), at: now, offset: .zero)
        for id in [sword, bag.id] { assertSamePlace(pair.scene.worldMatrix(objectID: pair.copies[id]!), try world(id, hero.clip, middle, scene), 1e-6, scene.objects[id]!.name) }
        let load = try copyAndPaste([sword, cart.id], from: scene, to: .makeEmpty(), at: now, offset: .zero), own = try XCTUnwrap(load.scene.clips.keys.first)
        for id in [sword, cart.id] { assertSamePlace(try world(load.copies[id]!, own, middle, load.scene), try world(id, hero.clip, middle, scene), 1e-6, "with the cart, \(scene.objects[id]!.name)") }
        // The hero is deleted before the paste, and the cart rolls on.
        let kept = try BoneAttachmentMotion.copy([sword], in: scene, at: now)
        let left = try apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: [hero.id], keepChildren: false), in: scene, at: now), to: scene)
        let late = try paste(kept, [sword], in: left, offset: .zero), blade = try XCTUnwrap(late.copies[sword])
        XCTAssertEqual(late.scene.objects[blade]?.parentID, cart.id)
        assertSamePlace(try world(blade, hero.clip, middle, late.scene), try world(sword, hero.clip, middle, scene), 1e-6, "beside the cart that stayed")
    }

    func testAHeroBringsItsSword() throws {
        let (scene, hero, sword) = try story()
        for other in [nil, DocumentSnapshot.makeEmpty()] {
            let made = try copyAndPaste([hero.id], from: scene, to: other), blade = try XCTUnwrap(made.copies[sword]), was = other ?? scene
            let id = try XCTUnwrap(made.copies[hero.id]), rig = try XCTUnwrap(made.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID), clip = try XCTUnwrap(made.scene.skeletons[rig]?.carrier?.clipID)
            XCTAssertEqual(made.scene.objects.count, was.objects.count + scene.objects.count)
            XCTAssertEqual(made.scene.objects[blade]?.constraints.first?.bone?.characterID, id)
            XCTAssertEqual(made.scene.influenceCurves(of: [blade]).map(\.clipID), [clip])
            for frame in all { assertSamePlace(try world(blade, clip, frame, made.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-6, "frame \(frame)") }
            guard other == nil else { continue }
            XCTAssertEqual(made.scene.objects[sword], scene.objects[sword])
            XCTAssertEqual(made.scene.influenceCurves(of: [sword]), scene.influenceCurves(of: [sword]))
            for frame in all { assertSamePlace(try world(sword, hero.clip, frame, made.scene), try world(sword, hero.clip, frame, scene), 1e-12) }
        }
    }

    /// One clip moves the horse and its rider, who gets off at frame 14.
    func testRiderHorseAndSword() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let horse = try add("Horse", to: &scene), rider = try add("Rider", at: [0, 1, 0], to: &scene), sword = try addSword(in: rider, to: &scene)
        let steps = scene.clips[horse.clip]!.tracks
        scene.clips[rider.clip]?.tracks += steps
        scene = try attach(sword, rider, scene)
        let saddle = try XCTUnwrap(scene.skeletons[horse.rig]?.joints.first)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.attach([rider.id], to: BoneAttachmentMotion.link(horse.rig, saddle.id, in: scene), in: scene, at: .init(clipID: rider.clip, frame: 0))), to: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.letGo([rider.id], in: scene, at: .init(clipID: rider.clip, frame: 14))), to: scene)
        scene = try show(rider.clip, scene)
        let ids = [horse.id, rider.id, sword]
        for other in [nil, DocumentSnapshot.makeEmpty()] {
            let made = try copyAndPaste(ids, from: scene, to: other), was = other ?? scene
            XCTAssertEqual(made.scene.skeletons.count, was.skeletons.count + 2)
            let rigs = [horse.id, rider.id].compactMap { made.scene.objects[made.copies[$0]!]?.kind.meshData?.skinBinding?.skeletonID }
            let own = Set(rigs.compactMap { made.scene.skeletons[$0]?.carrier?.clipID }), clip = try XCTUnwrap(own.first)
            XCTAssertEqual(own.count, 1, "Both play the one clip that came along.")
            XCTAssertNil(was.clips[clip])
            var watched = made.scene
            let guardsman = try add("Guard", at: [9, 0, 0], move: .run, to: &watched)
            for frame in [0, 5, 9, 14, 19] {
                for id in ids {
                    let place = beside(try world(id, rider.clip, frame, scene))
                    assertSamePlace(try world(made.copies[id]!, clip, frame, made.scene), place, 1e-6, "\(scene.objects[id]!.name), frame \(frame)")
                    assertSamePlace(try world(made.copies[id]!, guardsman.clip, frame, watched), place, 1e-6, "beside the guard, \(scene.objects[id]!.name), frame \(frame)")
                    if other == nil { assertSamePlace(try world(id, rider.clip, frame, made.scene), try world(id, rider.clip, frame, scene), 1e-12) }
                }
            }
        }
        // Without the horse, the rider stands where it sat, and still has its sword.
        let alone = try copyAndPaste([rider.id, sword], from: scene, to: .makeEmpty(), at: .init(clipID: rider.clip, frame: 9), offset: .zero)
        XCTAssertEqual(alone.scene.objects[alone.copies[rider.id]!]?.isAttachedToBone, false)
        XCTAssertEqual(alone.scene.objects[alone.copies[sword]!]?.isAttachedToBone, true)
        assertSamePlace(alone.scene.worldMatrix(objectID: alone.copies[rider.id]!), try world(rider.id, rider.clip, 9, scene), 1e-6)
        let rig = try XCTUnwrap(alone.scene.objects[alone.copies[rider.id]!]?.kind.meshData?.skinBinding?.skeletonID), own = try XCTUnwrap(alone.scene.skeletons[rig]?.carrier?.clipID)
        assertSamePlace(try world(alone.copies[sword]!, own, 9, alone.scene), try world(sword, rider.clip, 9, scene), 1e-6)
    }

    func testBonesAsTargets() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [5, 5, 5]), kind: .empty)
        scene = try apply(.addObject(object: lamp, mesh: nil), to: scene)
        for link in [try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene), BoneLink(skeletonID: hero.rig, jointID: hero.hand)] {
            let rule = ObjectConstraint(kind: .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero)).following(link)
            let ruled = try apply(.addConstraint(objectID: lamp.id, constraint: rule), to: scene)
            let both = try copyAndPaste([hero.id, lamp.id], from: ruled), second = try twin(of: hero, (both.scene, both.copies), from: ruled), light = try XCTUnwrap(both.copies[lamp.id])
            XCTAssertEqual(both.scene.objects[light]?.constraints.first?.targetBone, BoneLink(skeletonID: second.rig, jointID: second.hand, characterID: link.characterID == nil ? nil : second.id))
            for frame in frames { XCTAssertLessThan(simd_distance(try world(light, second.clip, frame, both.scene).transformPoint(.zero), try hand(second, frame, both.scene).transformPoint(.zero)), 1e-8) }
            let alone = try copyAndPaste([lamp.id], from: ruled)
            XCTAssertEqual(alone.scene.objects[alone.copies[lamp.id]!]?.constraints.first?.targetBone, link)
            // Elsewhere it stays where the hand had it.
            let away = try copyAndPaste([lamp.id], from: ruled, to: .makeEmpty(), at: .init(clipID: hero.clip, frame: 9), offset: .zero), free = try XCTUnwrap(away.copies[lamp.id])
            XCTAssertEqual(away.scene.objects[free]?.constraints, [])
            XCTAssertTrue(away.scene.skeletons.isEmpty)
            assertSamePlace(away.scene.worldMatrix(objectID: free), try world(lamp.id, hero.clip, 9, ruled), 1e-9)
        }
    }

    func testCutAndPaste() throws {
        let (scene, hero, sword) = try story(), now = Moment(clipID: hero.clip, frame: 9)
        // Both together, and then once more.
        let both = try BoneAttachmentMotion.copy([hero.id, sword], in: scene, at: now), empty = try cut([hero.id, sword], in: scene, at: now)
        XCTAssertTrue(empty.objects.isEmpty)
        let back = try paste(both, [hero.id, sword], in: empty, offset: .zero)
        XCTAssertEqual(back.scene.skeletons.count, 1, "The rig is taken up again.")
        XCTAssertEqual(back.scene.clips.count, scene.clips.count)
        for frame in all {
            for id in [hero.id, sword] { assertSamePlace(try world(back.copies[id]!, hero.clip, frame, back.scene), try world(id, hero.clip, frame, scene), 1e-9, "back, frame \(frame)") }
        }
        let again = try paste(both, [hero.id, sword], in: back.scene), rig = try XCTUnwrap(again.scene.objects[again.copies[hero.id]!]?.kind.meshData?.skinBinding?.skeletonID)
        let own = try XCTUnwrap(again.scene.skeletons[rig]?.carrier?.clipID)
        XCTAssertNotEqual(own, hero.clip)
        for frame in all {
            assertSamePlace(try world(again.copies[sword]!, own, frame, again.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-6, "again, frame \(frame)")
            assertSamePlace(try world(back.copies[sword]!, hero.clip, frame, again.scene), try world(sword, hero.clip, frame, scene), 1e-9)
        }

        // Only the sword goes back to the hand, with its cues.
        let blade = try BoneAttachmentMotion.copy([sword], in: scene, at: now), bare = try cut([sword], in: scene, at: now)
        XCTAssertNil(bare.propertyAnimation)
        let armed = try paste(blade, [sword], in: bare, offset: .zero)
        for frame in all { assertSamePlace(try world(armed.copies[sword]!, hero.clip, frame, armed.scene), try world(sword, hero.clip, frame, scene), 1e-9, "armed, frame \(frame)") }

        // Only the hero is chosen: the sword goes along, and there is one of each again.
        let figure = try BoneAttachmentMotion.copy([hero.id], in: scene, at: now), gone = try cut([hero.id], in: scene, at: now)
        XCTAssertTrue(gone.objects.isEmpty)
        let returned = try paste(figure, [hero.id], in: gone, offset: .zero)
        XCTAssertEqual(returned.scene.objects.count, scene.objects.count)
        XCTAssertEqual(returned.scene.skeletons.count, 1)
        for frame in all { assertSamePlace(try world(returned.copies[sword]!, hero.clip, frame, returned.scene), try world(sword, hero.clip, frame, scene), 1e-9, "returned, frame \(frame)") }
        let left = try apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: [hero.id], keepChildren: false), in: scene, at: now), to: scene)
        // A sword that was copied before its hero went has no hand to go back to.
        let lone = try paste(blade, [sword], in: left, offset: .zero)
        XCTAssertEqual(lone.scene.objects[lone.copies[sword]!]?.constraints, [])
        XCTAssertEqual(lone.notes.count, 1)
        assertSamePlace(lone.scene.worldMatrix(objectID: lone.copies[sword]!), try world(sword, hero.clip, 9, scene), 1e-6)
    }

    /// Without its hero, the sword stands free where it was, when the hero is deleted.
    func testAHeroThatLeavesWithoutItsSword() throws {
        let (scene, hero, sword) = try story()
        var held = DocumentSnapshot.makeEmpty()
        let knight = try add("Knight", at: [1, 0, 2], turn: 40, to: &held), blade = try addSword(in: knight, to: &held)
        held = try show(knight.clip, attach(blade, knight, held))
        for (scene, hero, sword) in [(scene, hero, sword), (held, knight, blade)] {
            for frame in [0, 9, 20] {
                let now = Moment(clipID: hero.clip, frame: frame)
                for command in [DocumentCommand.deleteObjects(objectIDs: [hero.id], keepChildren: false)] {
                    let history = TransactionHistory(initialSnapshot: scene)
                    let result = history.commit(command: BoneAttachmentMotion.releasing(command, in: scene, at: now))
                    XCTAssertTrue(result.isCommitted, "\(result)")
                    let left = history.currentSnapshot
                    XCTAssertEqual(Set(left.objects.keys), [sword])
                    XCTAssertEqual(left.objects[sword]?.constraints, [])
                    XCTAssertNil(left.propertyAnimation, "No cue without a hand.")
                    XCTAssertNoThrow(try left.validateBoneAttachments())
                    XCTAssertNoThrow(try left.validateLibraryClosure())
                    assertSamePlace(try world(sword, hero.clip, frame, left), try world(sword, hero.clip, frame, scene), 1e-6, "frame \(frame)")
                    _ = try history.undo().get()
                    XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
                }
            }
        }
    }

    /// Something that reads a setting of the hero is no reason to refuse a copy of its sword.
    func testADriverThatReadsTheHeroDoesNotStopACopy() throws {
        var (scene, hero, sword) = try story()
        let lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, kind: .empty)
        scene = try apply(.addObject(object: lamp, mesh: nil), to: scene)
        scene.propertyAnimation?.drivers.append(PropertyDriver(target: AnimatedPath(lamp.id.rawValue, .locationY), expression: "x", variables: ["x": AnimatedPath(hero.id.rawValue, .locationX)]))
        try scene.propertyAnimation?.validate(in: scene)
        let away = try copyAndPaste([sword], from: scene, to: .makeEmpty(), at: .init(clipID: hero.clip, frame: 9), offset: .zero)
        assertSamePlace(away.scene.worldMatrix(objectID: away.copies[sword]!), try world(sword, hero.clip, 9, scene), 1e-6)
        XCTAssertNoThrow(try copyAndPaste([sword], from: scene))
    }

    /// Clothes share the bones of their figure. Alone they stay on them, and elsewhere they bring the bones without the figure.
    func testClothesAlone() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), body = try XCTUnwrap(scene.objects[hero.id])
        var coat = SceneObject(name: "Coat", collectionID: body.collectionID, transform: body.transform, kind: body.kind)
        if case .mesh(var data) = coat.kind { data.shapeKeys = []; coat.kind = .mesh(data) }
        scene = try apply(.addObject(object: coat, mesh: nil), to: scene)
        let home = try copyAndPaste([coat.id], from: scene)
        XCTAssertEqual(home.scene.skeletons, scene.skeletons)
        let away = try copyAndPaste([coat.id], from: scene, to: .makeEmpty(), offset: .zero), rig = try XCTUnwrap(away.scene.skeletons.values.first)
        XCTAssertEqual(rig.carrier?.objectID, away.copies[coat.id])
        XCTAssertNotNil(rig.carrier?.clipID)
        // The goals of the feet went with the figure and are fixed points now, as when it is deleted. So this compares at rest.
        func rest(_ scene: DocumentSnapshot) -> [JointID: simd_double4x4]? {
            var still = scene
            still.clips = [:]; still.propertyAnimation = nil
            return SceneEvaluator().evaluate(snapshot: still.withoutCompanions(), clipID: nil, frame: 0).skeletons.first?.jointWorldMatrices
        }
        let here = try XCTUnwrap(rest(scene)), there = try XCTUnwrap(rest(away.scene))
        let first = try XCTUnwrap(scene.skeletons[hero.rig]).joints
        XCTAssertEqual(rig.joints.map(\.name), first.map(\.name))
        for (joint, old) in zip(rig.joints, first) { assertSamePlace(try XCTUnwrap(there[joint.id]), try XCTUnwrap(here[old.id]), 1e-8) }
    }

    /// A pasted hero has bones of its own. Its sword knows them, and the first two notice nothing.
    func testKeysOfAPastedHeroMoveOnlyItsOwnSword() throws {
        let (scene, hero, sword) = try story()
        let made = try copyAndPaste([hero.id, sword], from: scene), second = try twin(of: hero, (made.scene, made.copies), from: scene), blade = try XCTUnwrap(made.copies[sword])
        func check(_ both: DocumentSnapshot, change a: Figure, holding mine: ObjectID, but b: Figure, holding theirs: ObjectID, _ what: String) throws {
            XCTAssertTrue(Set(try XCTUnwrap(both.skeletons[a.rig]).joints.map(\.id)).isDisjoint(with: try XCTUnwrap(both.skeletons[b.rig]).joints.map(\.id)), what)
            let bone = try XCTUnwrap(both.skeletons[a.rig]?.joints.first { $0.name == "Chest" }), turn = Quatd(axis: [0, 1, 0], angleDegrees: 60)
            var keyed = both, posed = both
            let track = try XCTUnwrap(both.clips[a.clip]?.tracks.firstIndex { $0.target == .jointRotation(a.rig, bone.id) }, what)
            keyed.clips[a.clip]!.tracks[track].keyframes = keyed.clips[a.clip]!.tracks[track].keyframes.map { var key = $0; key.value = .quat(turn); return key }
            posed.skeletons[a.rig]!.poseOverrides[bone.id] = Transform(translation: bone.restLocalTransform.translation, rotation: turn)
            for clip in [a.clip, b.clip] { for frame in [7, 10] {
                assertSamePlace(try world(theirs, clip, frame, keyed), try world(theirs, clip, frame, both), 1e-12, "\(what), the other sword, frame \(frame)")
                assertSamePlace(try hand(b, frame, keyed, clip: clip), try hand(b, frame, both, clip: clip), 1e-12, "\(what), the other hand, frame \(frame)")
                let grip = try hand(a, frame, both, clip: clip).inverse * world(mine, clip, frame, both), now = try world(mine, clip, frame, keyed)
                assertSamePlace(now, try hand(a, frame, keyed, clip: clip) * grip, 1e-9, "\(what), its own hand, frame \(frame)")
                XCTAssertGreaterThan(simd_distance(now.columns.3, try world(mine, clip, frame, both).columns.3), 0.05, what)
            } }
            // Clips play over a pose, and without their cues the hands hold the swords all the time.
            posed.clips = [:]; posed.propertyAnimation = nil; posed.renderSettings.activeClipID = nil
            for id in [mine, theirs] { posed.objects[id]!.constraints[0].influence = 1 }
            for id in posed.skeletons.keys { posed.skeletons[id]?.carrier?.clipID = nil }
            var still = posed
            still.skeletons[a.rig]!.poseOverrides[bone.id] = nil
            func place(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> simd_double4x4 { try XCTUnwrap(SceneEvaluator().evaluate(snapshot: scene, clipID: nil, frame: 0).worldMatrices[id]) }
            assertSamePlace(try place(theirs, posed), try place(theirs, still), 1e-12, "\(what), posed")
            XCTAssertGreaterThan(simd_distance(try place(mine, posed).columns.3, try place(mine, still).columns.3), 0.05, "\(what), posed")
        }
        try check(made.scene, change: second, holding: blade, but: hero, holding: sword, "copy changed")
        try check(made.scene, change: hero, holding: sword, but: second, holding: blade, "first one changed")

        // The same after two pastes into another project.
        let clip = try BoneAttachmentMotion.copy([hero.id, sword], in: scene, at: .init(clipID: hero.clip, frame: 9))
        let one = try paste(clip, [hero.id, sword], in: .makeEmpty(), offset: .zero), two = try paste(clip, [hero.id, sword], in: one.scene)
        let name = scene.skeletons[hero.rig]?.joints.first { $0.id == hero.hand }?.name
        let there = try [one, two].map { made in
            let id = try XCTUnwrap(made.copies[hero.id]), rig = try XCTUnwrap(two.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID), data = try XCTUnwrap(two.scene.skeletons[rig])
            let figure = Figure(id: id, rig: rig, hand: try XCTUnwrap(data.joints.first { $0.name == name }?.id), clip: try XCTUnwrap(data.carrier?.clipID)), blade = try XCTUnwrap(made.copies[sword])
            XCTAssertEqual(two.scene.objects[blade]?.constraints.first?.kind.attachment?.bone, BoneLink(skeletonID: rig, jointID: figure.hand, characterID: id))
            return (figure: figure, sword: blade)
        }
        try check(two.scene, change: there[1].figure, holding: there[1].sword, but: there[0].figure, holding: there[0].sword, "elsewhere")
    }

    /// Only the sword is pasted: the bone and the character stay the first ones, and so do all the bones in the project.
    func testAPastedSwordKeepsTheBoneOfItsHero() throws {
        let (scene, hero, sword) = try story()
        let made = try copyAndPaste([sword], from: scene), blade = try XCTUnwrap(made.copies[sword])
        XCTAssertEqual(made.scene.skeletons, scene.skeletons)
        XCTAssertEqual(made.scene.objects[blade]?.constraints.first?.kind.attachment?.bone, BoneLink(skeletonID: hero.rig, jointID: hero.hand, characterID: hero.id))
        let cue = try XCTUnwrap(made.scene.influenceCurves(of: [blade]).first)
        XCTAssertEqual(cue.target.element, made.scene.objects[blade]?.constraints.first?.id)
    }

    /// A linked hero brings its sword. Loading changes again keeps both, also when an earlier version made the link with the bones of the library.
    func testALinkedHeroKeepsItsSwordAfterResync() throws {
        var (shop, hero, sword) = try story()
        func load(_ mode: LibraryImport, into scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try apply(LibraryService.prepare(mode, source: shop, path: "Shop.macpoly", destination: scene).command(), to: scene)
        }
        func check(_ scene: DocumentSnapshot, keepsBones: Bool, _ what: String) throws {
            let link = try XCTUnwrap(scene.libraryLinks.first), ns = LibraryNamespace(link.id, keepsBones: keepsBones), blade = ns.map(sword)
            let bone = try XCTUnwrap(scene.objects[blade]?.constraints.first?.kind.attachment?.bone, what)
            XCTAssertEqual(bone, BoneLink(skeletonID: ns.map(hero.rig), jointID: ns.map(hero.hand), characterID: ns.map(hero.id)), what)
            XCTAssertNotNil(scene.bone(bone), what)
            XCTAssertEqual(bone.jointID == hero.hand, keepsBones, what)
            XCTAssertNoThrow(try scene.validateBoneAttachments(), what)
            XCTAssertEqual(scene.influenceCurves(of: [blade]).count, 1, what)
            for frame in all { assertSamePlace(try world(blade, ns.map(hero.clip), frame, scene), try world(sword, hero.clip, frame, shop), 1e-9, "\(what), frame \(frame)") }
        }
        var new = try load(.link, into: .makeEmpty())
        try check(new, keepsBones: false, "linked")
        let link = try XCTUnwrap(new.libraryLinks.first)
        // What an earlier version left behind: the same link with the bone and shape names of the library.
        var text = String(decoding: try JSONEncoder().encode(Old(new)), as: UTF8.self)
        let ns = LibraryNamespace(link.id)
        let shapes = shop.objects.values.flatMap { $0.kind.meshData?.shapeKeys.map(\.id) ?? [] }
        for (mine, was) in shop.skeletons.values.flatMap({ $0.joints.map { (ns.map($0.id).rawValue, $0.id.rawValue) } }) + shapes.map({ (ns.map($0).rawValue, $0.rawValue) }) {
            text = text.replacingOccurrences(of: mine.uuidString, with: was.uuidString, options: .caseInsensitive)
        }
        var old = try JSONDecoder().decode(Old.self, from: Data(text.utf8)).put(into: new)
        try check(old, keepsBones: true, "earlier link")

        shop.objects[sword]?.name = "Long Sword"
        shop.generation += 1
        new = try load(.resync(link.id), into: new)
        try check(new, keepsBones: false, "resync")
        old = try load(.resync(link.id), into: old)
        try check(old, keepsBones: true, "resync of an earlier link")
        for scene in [new, old] { XCTAssertEqual(scene.objects[ns.map(sword)]?.name, "Long Sword") }
    }

    private struct Old: Codable {
        var objects: [SceneObject], rigs: [SkeletonResource], clips: [AnimationClip], motion: PropertyAnimation?
        init(_ scene: DocumentSnapshot) {
            (objects, rigs, clips, motion) = (Array(scene.objects.values), Array(scene.skeletons.values), Array(scene.clips.values), scene.propertyAnimation)
        }
        func put(into scene: DocumentSnapshot) -> DocumentSnapshot {
            var next = scene
            for object in objects { next.objects[object.id] = object }
            for rig in rigs { next.skeletons[rig.id] = rig }
            for clip in clips { next.clips[clip.id] = clip }
            next.propertyAnimation = motion
            return next
        }
    }
}
