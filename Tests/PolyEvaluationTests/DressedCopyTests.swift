import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// A copied character has everything on that the first one has. Without its clothes only the head and the hands would show,
/// because the body under clothes is left out.
final class DressedCopyTests: XCTestCase {
    private let step = SIMD3<Double>(2, 0, 1)

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init(), nextRevision: scene.revision + 1).get().snapshot
    }

    /// A hero in winter clothes with hair, a sword in its hand with a gem on it, a mask that bends with its bones and a bag that hangs from it.
    private func stage() throws -> (scene: DocumentSnapshot, hero: ObjectID, rig: SkeletonID, clip: ClipID, named: [String: ObjectID]) {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = ObjectID(), made = try scene.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Hero", objectID: hero, at: [1, 0, 2], turn: 40, moves: .init(moves: [.walk]))
        scene = try apply(made.command, to: scene)
        scene = try apply(scene.hairCommand(HairStyle(.long), on: hero).command, to: scene)
        scene = try apply(scene.dressCommand(Outfit.winter.pieces, on: hero).command, to: scene)
        let grip = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID)), rig = try XCTUnwrap(scene.skeletons[made.skeletonID]), hand = try XCTUnwrap(rig.joints.first { $0.name == grip.bone }?.id)
        let head = try XCTUnwrap(rig.joints.firstIndex { $0.name.hasPrefix("Head") }), body = try XCTUnwrap(scene.objects[hero])
        // The mask, the sword and a barrel stand in a turned group, away from the character in the list.
        let group = SceneObject(name: "Props", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 0, -3], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90)), kind: .empty)
        scene = try apply(.addObject(object: group, mesh: nil), to: scene)
        var named = [String: ObjectID]()
        func add(_ name: String, under parent: ObjectID, at place: simd_double4x4, bone: Int? = nil) throws {
            let mesh = MeshHandle.cube(size: SIMD3(repeating: 0.2)), weight = VertexSkinInfluence(jointIndices: [UInt16(bone ?? 0), 0, 0, 0], weights: [1, 0, 0, 0])
            let binding = bone.map { _ in MeshSkinBinding(skeletonID: made.skeletonID, vertexWeights: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, weight) })) }
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, parentID: parent, transform: try Transform.decompose(matrix: scene.worldMatrix(objectID: parent).inverse * place), kind: .mesh(.init(meshID: mesh.meshID, skinBinding: binding)))
            scene = try apply(.addObject(object: object, mesh: mesh), to: scene)
            named[name] = object.id
        }
        try add("Mask", under: group.id, at: body.transform.matrix, bone: head)
        try add("Sword", under: group.id, at: Transform(translation: grip.position).matrix)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.attach([named["Sword"]!], to: BoneAttachmentMotion.link(rig.id, hand, in: scene), in: scene, at: .init(clipID: made.moves[0].clipID, frame: 0))), to: scene)
        try add("Gem", under: named["Sword"]!, at: Transform(translation: grip.position + [0, 0.5, 0]).matrix)
        try add("Bag", under: hero, at: Transform(translation: [1.2, 1, 2]).matrix)
        try add("Barrel", under: group.id, at: Transform(translation: [5, 0, 5]).matrix)
        return (scene, hero, rig.id, made.moves[0].clipID, named)
    }

    private func boxes(_ scene: DocumentSnapshot, _ clip: ClipID, _ frame: Int, line: UInt = #line) -> [ObjectID: BoundingBox3d] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame, quality: .full)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)", line: line)
        return Dictionary(packet.instances.map { ($0.objectID, $0.worldBounds) }) { a, _ in a }
    }

    /// Each part has one copy, on the bones of the copy, in the same place beside it.
    private func check(_ made: DocumentSnapshot, _ first: (scene: DocumentSnapshot, hero: ObjectID, rig: SkeletonID, clip: ClipID, named: [String: ObjectID]), _ what: String, line: UInt = #line) throws {
        let new = made.objectOrder.filter { first.scene.objects[$0] == nil }, left = Set([first.named["Barrel"]!] + first.scene.objects.values.filter { $0.name == "Props" }.map(\.id))
        let parts = first.scene.objectOrder.filter { !left.contains($0) }
        XCTAssertEqual(new.count, parts.count, "\(what): as many parts as the first one", line: line)
        func base(_ id: ObjectID, _ scene: DocumentSnapshot) -> String { scene.objects[id]!.name.replacingOccurrences(of: #"\.\d+$"#, with: "", options: .regularExpression) }
        let twins = try Dictionary(uniqueKeysWithValues: parts.map { old in (old, try XCTUnwrap(new.first { base($0, made) == base(old, first.scene) }, "\(what): \(first.scene.objects[old]!.name)", line: line)) })
        let hero = twins[first.hero]!, rig = try XCTUnwrap(made.objects[hero]?.kind.meshData?.skinBinding?.skeletonID), clip = try XCTUnwrap(made.skeletons[rig]?.carrier?.clipID)
        XCTAssertNotEqual(rig, first.rig, line: line)
        XCTAssertEqual(made.skeletons.count, 2, line: line)
        XCTAssertEqual(made.garments(on: hero).count, Outfit.winter.pieces.count, what, line: line)
        XCTAssertEqual(made.hair(on: hero).count, 1, what, line: line)
        for (old, copy) in twins {
            if first.scene.objects[old]?.kind.meshData?.skinBinding != nil { XCTAssertEqual(made.objects[copy]?.kind.meshData?.skinBinding?.skeletonID, rig, "\(what): \(made.objects[copy]!.name)", line: line) }
            XCTAssertEqual(made.objects[old], first.scene.objects[old], "\(what): the first one stays as it is", line: line)
        }
        let link = made.objects[twins[first.named["Sword"]!]!]?.constraints.first?.bone
        XCTAssertEqual(link?.skeletonID, rig, what, line: line)
        XCTAssertEqual(link?.characterID, hero, what, line: line)
        func beside(_ made: DocumentSnapshot, _ scene: DocumentSnapshot, _ what: String) {
            for frame in [0, 7, 16] {
                let was = boxes(scene, first.clip, frame, line: line), now = boxes(made, clip, frame, line: line)
                for (old, copy) in twins {
                    guard let a = was[old] else { continue }
                    guard let b = now[copy] else { XCTFail("\(what): \(made.objects[copy]!.name) does not show", line: line); continue }
                    XCTAssertLessThan(max(simd_distance(a.min + step, b.min), simd_distance(a.max + step, b.max)), 1e-4, "\(what): \(made.objects[copy]!.name), frame \(frame)", line: line)
                }
            }
        }
        beside(made, first.scene, what)
        // When the copy walks off, the same things go with it as with the first one.
        func moved(_ id: ObjectID, in scene: DocumentSnapshot) throws -> DocumentSnapshot {
            var place = scene.objects[id]!.transform
            place.translation += [3, 0, -4]
            return try apply(.setTransform(objectID: id, transform: place), to: scene)
        }
        let walked = try moved(hero, in: made)
        beside(walked, try moved(first.hero, in: first.scene), "\(what), moved")
        let still = boxes(made, clip, 7, line: line), now = boxes(walked, clip, 7, line: line)
        for old in first.scene.garments(on: first.hero) + first.scene.hair(on: first.hero) + ["Sword", "Gem", "Bag"].map({ first.named[$0]! }) {
            let copy = twins[old]!
            XCTAssertLessThan(simd_distance(try XCTUnwrap(still[copy]).min + [3, 0, -4], try XCTUnwrap(now[copy]).min), 1e-4, "\(what): \(made.objects[copy]!.name) goes along", line: line)
        }
    }

    func testADuplicateIsDressedInOneStep() throws {
        let first = try stage()
        for linked in [false, true] {
            let history = TransactionHistory(initialSnapshot: first.scene)
            if case .failed(let error) = history.commit(command: .duplicateObjects(objectIDs: [first.hero], linked: linked, offset: step)) { throw error }
            XCTAssertEqual(history.currentSelection.selectedObjectIDs.count, 1, "Only the copy of the hero is selected.")
            XCTAssertEqual(history.undoCount, 1)
            try check(history.currentSnapshot, first, linked ? "linked" : "duplicated")
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), first.scene.semanticHash())
        }
    }

    func testCopyPasteAndCut() throws {
        let first = try stage(), now = BoneAttachmentMotion.Moment(clipID: first.clip, frame: 0)
        let clip = try BoneAttachmentMotion.copy([first.hero], in: first.scene, at: now), history = TransactionHistory(initialSnapshot: first.scene)
        XCTAssertEqual(clip.objects.count, first.scene.objects.count - 2, "All but the barrel and the group.")
        if case .failed(let error) = history.commit(command: try first.scene.paste(clip).command) { throw error }
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.currentSnapshot.objects.count, first.scene.objects.count + clip.objects.count)
        XCTAssertEqual(history.currentSnapshot.skeletons.count, 2)
        // In another project.
        let empty = DocumentSnapshot.makeEmpty(), away = try apply(empty.paste(clip).command, to: empty)
        XCTAssertEqual(away.objects.count, clip.objects.count)
        // Cut takes the same parts, so pasting brings back one of each.
        let cut = try apply(first.scene.cutObjects([first.hero]), to: first.scene)
        XCTAssertEqual(cut.objects.count, 2)
        let back = try apply(cut.paste(clip).command, to: cut)
        XCTAssertEqual(back.objects.count, first.scene.objects.count)
        let was = boxes(first.scene, first.clip, 7).values.map(\.min).reduce(.zero, +)
        for (what, scene, others) in [("elsewhere", away, SIMD3<Double>.zero), ("back", back, .zero)] {
            let hero = try XCTUnwrap(scene.objects.values.first { $0.name == "Hero" }), rig = try XCTUnwrap(hero.kind.meshData?.skinBinding?.skeletonID), play = try XCTUnwrap(scene.skeletons[rig]?.carrier?.clipID)
            XCTAssertEqual(scene.garments(on: hero.id).count, Outfit.winter.pieces.count, what)
            var sum = boxes(scene, play, 7).values.map(\.min).reduce(others, +)
            if what == "elsewhere" { sum += try XCTUnwrap(boxes(first.scene, first.clip, 7)[first.named["Barrel"]!]).min }
            XCTAssertLessThan(simd_distance(sum, was), 1e-3, "\(what): every part is where it was")
        }
    }

    /// The library puts a second one of a character that is here already at the place where it is dropped, with loose clothes too.
    func testAnotherOneFromTheLibraryIsDressed() throws {
        let first = try stage(), old = try XCTUnwrap(first.scene.objects[first.hero]).transform
        var place = old
        place.translation += step
        let target = AssetTarget(kind: .object, id: first.hero.rawValue)
        let added = try AssetImport(target, from: first.scene, path: "", method: .reuse, into: first.scene, placement: Transform(translation: place.translation).matrix)
        let made = try apply(added.command, to: first.scene), hero = try XCTUnwrap(added.objectID), mask = try XCTUnwrap(made.objects.values.first { $0.name == "Mask.001" })
        XCTAssertEqual(made.objects.count, first.scene.objects.count * 2 - 2, "All but the barrel and the group.")
        XCTAssertEqual(made.garments(on: hero).count, Outfit.winter.pieces.count)
        let now = made.worldMatrix(objectID: hero), was = old.matrix
        XCTAssertLessThan(simd_distance(now.columns.3, Transform(translation: place.translation).matrix.columns.3), 1e-9)
        assertSamePlace(now.inverse * made.worldMatrix(objectID: mask.id), was.inverse * first.scene.worldMatrix(objectID: first.named["Mask"]!), 1e-9, "The mask came along.")
    }

    /// What two characters pass on to each other belongs to neither alone.
    func testASwordThatChangesHandsStaysWithBoth() throws {
        var (scene, hero, rig, clip, named) = try stage()
        let friend = ObjectID(), other = try scene.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Friend", objectID: friend, at: [3, 0, 2], moves: .init(moves: [.walk]))
        scene = try apply(other.command, to: scene)
        let sword = named["Sword"]!, hand = try XCTUnwrap(scene.skeletons[other.skeletonID]?.joints.last?.id)
        XCTAssertTrue(scene.withCompanions([hero]).contains(sword))
        scene = try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: BoneAttachmentMotion.link(other.skeletonID, hand, in: scene), in: scene, at: .init(clipID: clip, frame: 9))), to: scene)
        XCTAssertGreaterThan(Set(scene.objects[sword]!.constraints.compactMap(\.bone?.skeletonID)).count, 1, "\(rig)")
        XCTAssertFalse(scene.withCompanions([hero]).contains(sword))
        XCTAssertTrue(scene.withCompanions([hero, friend]).contains(sword))
        XCTAssertEqual(scene.withCompanions([named["Barrel"]!, sword]), [named["Barrel"]!, sword], "Without a figure, nothing else goes along.")
    }
}
