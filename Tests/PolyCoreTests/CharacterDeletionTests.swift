import XCTest
@testable import PolyCore

/// Somebody deletes a character. Its bones, moves and helpers go in the same step, and one undo brings all of it back.
final class CharacterDeletionTests: XCTestCase {
    private func adding(_ build: CharacterBody.Build = .hero, _ name: String = "Hero", to scene: DocumentSnapshot = .makeEmpty()) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let id = ObjectID()
        return (try apply(try scene.characterCommand(CharacterBody(build, detail: .lowPoly), name: name, objectID: id, at: .zero).command, to: scene), id)
    }

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func delete(_ ids: [ObjectID], in scene: DocumentSnapshot, keepChildren: Bool = true) throws -> DocumentSnapshot {
        try apply(FigureRemoval(of: ids, in: scene).command(deleting: ids, keepChildren: keepChildren, in: scene), to: scene)
    }

    func testEveryBodyStyleGoesInOneStepAndComesBack() throws {
        for build in CharacterBody.Build.allCases {
            let empty = DocumentSnapshot.makeEmpty(), (scene, id) = try adding(build)
            XCTAssertGreaterThan(scene.objects.count, 1)
            let removal = FigureRemoval(of: [id], in: scene), history = TransactionHistory(initialSnapshot: scene)
            XCTAssertEqual(removal.parts.count, scene.objects.count - 1, build.rawValue)
            let command = removal.command(deleting: [id], keepChildren: true, in: scene)
            XCTAssertEqual(command.undoLabel, "Delete Hero")
            let done = history.commit(command: command)
            XCTAssertTrue(done.isCommitted, "\(build): \(done)")
            let left = history.currentSnapshot
            XCTAssertEqual(left.objects.count, empty.objects.count)
            XCTAssertTrue(left.skeletons.isEmpty && left.clips.isEmpty, "\(build) leaves \(left.skeletons.count) armatures and \(left.clips.count) clips")
            XCTAssertNil(left.renderSettings.activeClipID)
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "one undo brings all of \(build) back")
        }
    }

    func testOtherCharactersGoOn() throws {
        let (first, hero) = try adding(), (both, small) = try adding(.small, "Mossy", to: first)
        let copied = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [hero], linked: false, offset: [2, 0, 0]), to: both, selection: .init()).get()
        let scene = copied.snapshot, copy = try XCTUnwrap(copied.selection.activeObjectID)
        XCTAssertEqual(scene.skeletons.count, 3)
        // The copy goes, and nothing of the two others changes.
        let without = try delete([copy], in: scene)
        XCTAssertEqual(Set(without.objects.keys), Set(both.objects.keys))
        XCTAssertEqual(Set(without.skeletons.keys), Set(both.skeletons.keys))
        XCTAssertEqual(Set(without.clips.keys), Set(both.clips.keys))
        for id in both.clips.keys { XCTAssertEqual(without.clips[id]?.tracks.count, both.clips[id]?.tracks.count) }
        // The original goes, and the timeline shows a move of somebody who is left.
        let rest = try delete([hero], in: scene)
        XCTAssertEqual(rest.skeletons.count, 2)
        if let shown = rest.renderSettings.activeClipID {
            XCTAssertTrue(rest.skeletons.keys.contains { rest.clips[shown]?.moves($0, in: rest) == true })
        }
        // All at once.
        let none = try delete([hero, small, copy], in: scene)
        XCTAssertTrue(none.objects.count == DocumentSnapshot.makeEmpty().objects.count && none.skeletons.isEmpty && none.clips.isEmpty)
    }

    func testWhatSomebodyGaveItStaysInPlace() throws {
        var (scene, hero) = try adding()
        scene = try apply(.setTransform(objectID: hero, transform: Transform(translation: [3, 0, 1])), to: scene)
        let mesh = MeshHandle.cube(size: [0.1, 1, 0.1])
        let sword = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, parentID: hero, transform: Transform(translation: [0.5, 1, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
        scene = try apply(.addObject(object: sword, mesh: mesh, meshName: "Sword"), to: scene)
        let place = scene.worldMatrix(objectID: sword.id)
        let left = try delete([hero], in: scene)
        XCTAssertNil(left.objects[sword.id]?.parentID)
        XCTAssertEqual(left.worldMatrix(objectID: sword.id), place)
        XCTAssertTrue(left.skeletons.isEmpty)
        let together = try delete([hero, sword.id], in: scene)
        XCTAssertNil(together.objects[sword.id])
    }

    func testAHelperAloneIsAnOrdinaryObject() throws {
        let (scene, hero) = try adding(), helper = try XCTUnwrap(scene.quietHelpers.keys.first)
        XCTAssertTrue(FigureRemoval(of: [helper], in: scene).isEmpty)
        let left = try delete([helper], in: scene)
        XCTAssertEqual(left.objects.count, scene.objects.count - 1)
        XCTAssertNotNil(left.objects[hero])
        XCTAssertEqual(left.skeletons.count, 1)
        XCTAssertEqual(left.clips.count, scene.clips.count)
    }

    func testAClipThatMovesSomethingElseStays() throws {
        var (scene, hero) = try adding()
        let mesh = MeshHandle.cube(size: [1, 1, 1]), door = SceneObject(name: "Door", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        scene = try apply(.addObject(object: door, mesh: mesh, meshName: "Door"), to: scene)
        let clip = try XCTUnwrap(scene.clips.values.first { $0.name.hasSuffix("Walk") })
        scene = try apply(.insertKeyframe(clipID: clip.id, target: .objectTranslation(door.id), keyframe: Keyframe(tick: 0, value: .vec3([0, 1, 0]), interpolation: .linear), replaceExisting: true), to: scene)
        let left = try delete([hero], in: scene)
        XCTAssertEqual(Array(left.clips.keys), [clip.id])
        XCTAssertTrue(left.clips[clip.id]?.tracks.contains { $0.target == .objectTranslation(door.id) } == true)
    }

    /// Clothes that share the bones and stand on their own keep them.
    func testBonesStayWhileSomebodyElseWearsThem() throws {
        var (scene, hero) = try adding()
        let body = try XCTUnwrap(scene.objects[hero]?.kind.meshData)
        let coat = SceneObject(name: "Coat", collectionID: scene.rootCollectionID, kind: .mesh(body))
        scene = try apply(.addObject(object: coat, mesh: nil, meshName: nil), to: scene)
        XCTAssertTrue(FigureRemoval(of: [hero], in: scene).isEmpty)
        let both = try delete([hero, coat.id], in: scene)
        XCTAssertTrue(both.skeletons.isEmpty && both.clips.isEmpty)
    }
}
