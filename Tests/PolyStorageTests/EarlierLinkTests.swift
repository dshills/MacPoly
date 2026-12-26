@testable import PolyCore
import PolyStorage
import simd
import XCTest

/// Projects of people hold links that earlier versions made. These two files came from such a version.
final class EarlierLinkTests: XCTestCase {
    private func read(_ name: String) throws -> DocumentSnapshot {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try LibraryArchive.read(root.appending(path: "Fixtures/EarlierLink/\(name).macpoly"))
    }

    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func figure(in scene: DocumentSnapshot) throws -> (object: SceneObject, rig: SkeletonResource) {
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData?.skinBinding != nil })
        return (object, try XCTUnwrap(object.kind.meshData?.skinBinding.flatMap { scene.skeletons[$0.skeletonID] }))
    }

    /// Every bone and shape that is animated has to exist, or the figure would stand still.
    private func checkMotion(_ scene: DocumentSnapshot, _ note: String) throws {
        let bones = Set(scene.skeletons.values.flatMap { rig in rig.joints.map(\.id) })
        let moved = scene.clips.values.flatMap { $0.tracks.compactMap { track -> JointID? in
            switch track.target { case .jointRotation(_, let id), .jointTranslation(_, let id): id default: nil }
        } }
        XCTAssertFalse(moved.isEmpty, note)
        XCTAssertTrue(Set(moved).isSubset(of: bones), note)
        try scene.validateLibraryLinks()
        try scene.validateLibraryClosure()
    }

    /// A field that is always there, but that links from before do not know, stops their updates.
    func testNewFieldsAreOptional() throws {
        let cast = try read("Cast"), old = try XCTUnwrap(read("Set").libraryLinks.first)
        let hero = try figure(in: cast).object.id, room = DocumentSnapshot.makeEmpty(name: "Now")
        let made = try AssetImport(.object(hero), from: cast, path: "Cast.macpoly", method: .link, into: room)
        let new = try XCTUnwrap(applied(made.command, to: room).libraryLinks.first)
        func fields(_ link: LibraryLink) -> [LibraryKind: Set<String>] {
            Dictionary(link.records.map { ($0.kind, Set($0.fields.keys)) }, uniquingKeysWith: { $0.union($1) })
        }
        let before = fields(old)
        XCTAssertTrue(before.keys.contains(.material) && before.keys.contains(.object))
        for (kind, now) in fields(new) {
            XCTAssertEqual(now.subtracting(before[kind] ?? []), [], "Give new fields of \(kind.rawValue) in LibraryMerge.swift the label optional:")
        }
    }

    func testLegacyNullAnimalBaselineIsOmittedOnResync() throws {
        let cast = try read("Cast")
        var scene = try read("Set")
        let index = try XCTUnwrap(scene.libraryLinks.firstIndex { !$0.records.isEmpty })
        let null = try LibraryCoding.digest(LibraryCoding.data(Optional<AnimalRecord>.none))
        let link = scene.libraryLinks[index]
        XCTAssertTrue(link.records.contains { $0.kind == .rig })
        scene.libraryLinks[index].records = link.records.map { record in
            guard record.kind == .rig else { return record }
            var fields = record.fields
            fields["animal"] = null
            return LibraryRecord(remoteID: record.remoteID, kind: .rig, localID: record.localID, fields: fields)
        }
        let plan = try LibraryService.prepare(.resync(link.id), source: cast, path: "Cast.macpoly", destination: scene)
        XCTAssertTrue(plan.conflicts.isEmpty)
        let after = try applied(plan.command(), to: scene)
        XCTAssertEqual(after.skeletons, scene.skeletons)
        XCTAssertTrue(after.libraryLinks[index].records.filter { $0.kind == .rig }.allSatisfy { $0.fields["animal"] == nil })
    }

    func testAnUnchangedLibraryChangesNothing() throws {
        let cast = try read("Cast"), scene = try read("Set"), link = try XCTUnwrap(scene.libraryLinks.first)
        let plan = try LibraryService.prepare(.resync(link.id), source: cast, path: "Cast.macpoly", destination: scene)
        XCTAssertEqual(plan.conflicts.map(\.field), [])
        let after = try applied(plan.command(), to: scene), was = try figure(in: scene), now = try figure(in: after)
        XCTAssertEqual(now.rig, was.rig)
        XCTAssertEqual(now.object, was.object)
        XCTAssertEqual(after.clips, scene.clips)
        try checkMotion(after, "unchanged")
    }

    /// The link does not know the depth of a color. It arrives from the library all the same, and one that was set here stays.
    func testColorDepthArrivesThroughAnOldLink() throws {
        var cast = try read("Cast")
        let scene = try read("Set"), link = try XCTUnwrap(scene.libraryLinks.first)
        let record = try XCTUnwrap(link.records.first { $0.kind == .material })
        let here = MaterialID(rawValue: record.localID), there = MaterialID(rawValue: record.remoteID)
        XCTAssertEqual(scene.materials[here]?.tintDepth, 0)

        var own = scene
        own.materials[here]?.tintDepth = 0.2
        let kept = try applied(LibraryService.prepare(.resync(link.id), source: cast, path: "Cast.macpoly", destination: own).command(), to: own)
        XCTAssertEqual(kept.materials[here]?.tintDepth, 0.2)

        cast.generation += 1
        cast.materials[there]?.tintDepth = 0.05
        let plan = try LibraryService.prepare(.resync(link.id), source: cast, path: "Cast.macpoly", destination: scene)
        XCTAssertEqual(plan.conflicts.map(\.field), [])
        let after = try applied(plan.command(), to: scene)
        XCTAssertEqual(after.materials[here]?.tintDepth, 0.05)

        // The new link knows the depth, so taking it away in the library arrives as well.
        cast.generation += 1
        cast.materials[there]?.tintDepth = 0
        let last = try LibraryService.prepare(.resync(link.id), source: cast, path: "Cast.macpoly", destination: after)
        XCTAssertEqual(last.conflicts.map(\.field), [])
        XCTAssertEqual(try applied(last.command(), to: after).materials[here]?.tintDepth, 0)
    }

    func testItUpdatesAndKeepsBonesAndWorkDoneHere() throws {
        var cast = try read("Cast"), scene = try read("Set")
        let link = try XCTUnwrap(scene.libraryLinks.first), start = try figure(in: scene), source = try figure(in: cast)
        XCTAssertEqual(start.rig.joints.map(\.id), source.rig.joints.map(\.id), "That version gave both the same bones.")
        // Here an arm was turned. In the library the armature got a new name and the walk a new length.
        let arm = start.rig.joints[7].id, bent = Transform(rotation: .init(axis: [0, 0, 1], angleDegrees: 35))
        scene.skeletons[start.rig.id]?.poseOverrides[arm] = bent
        cast.generation += 1
        cast.skeletons[source.rig.id]?.name = "New Rig"
        for id in cast.clips.keys { cast.clips[id]?.endFrame = 77 }
        let plan = try LibraryService.prepare(.resync(link.id), source: cast, path: "Cast.macpoly", destination: scene)
        XCTAssertEqual(plan.conflicts.map(\.field), [])
        let after = try applied(plan.command(), to: scene), now = try figure(in: after)
        XCTAssertEqual(now.rig.name, "New Rig")
        XCTAssertEqual(now.rig.joints.map(\.id), start.rig.joints.map(\.id))
        XCTAssertEqual(now.rig.poseOverrides[arm], bent)
        XCTAssertEqual(now.object.kind.meshData?.shapeKeys.map(\.id), start.object.kind.meshData?.shapeKeys.map(\.id))
        XCTAssertEqual(after.clips.values.map(\.endFrame), [77])
        try checkMotion(after, "updated")

        // A copy that is added today moves on its own beside the old one.
        let copy = try AssetImport(.object(source.object.id), from: cast, path: "Cast.macpoly", method: .append, into: after)
        let both = try applied(copy.command, to: after), id = try XCTUnwrap(copy.objectID)
        let second = try XCTUnwrap(both.objects[id]?.kind.meshData?.skinBinding.flatMap { both.skeletons[$0.skeletonID] })
        XCTAssertTrue(Set(second.joints.map(\.id)).isDisjoint(with: now.rig.joints.map(\.id)))
        try checkMotion(both, "two figures")
    }
}
