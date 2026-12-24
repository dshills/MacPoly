@testable import PolyCore
import XCTest

final class VolumeLibraryTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func id(_ name: String, in doc: DocumentSnapshot) throws -> ObjectID {
        try XCTUnwrap(doc.objects.values.first { $0.name == name }?.id, name)
    }

    private func bake(_ density: Double) throws -> VolumeBake {
        try .synthetic(dimensions: [8, 8, 8]) { _, _ in (density, 0, 0) }
    }

    private func library() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        let coal = ObjectID(), plume = ObjectID(), mesh = MeshHandle.cube()
        doc = try run(doc, .addObject(object: SceneObject(id: coal, name: "Coal", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        doc = try run(doc, .addObject(object: SceneObject(id: plume, name: "Plume", collectionID: doc.rootCollectionID, kind: .empty)))
        var volume = SceneVolume(kind: .smoke)
        volume.simulation!.emitters = [GasEmitter(objectID: coal)]
        return try run(run(doc, .setVolume(objectID: plume, volume)), .setVolumeBake(objectID: plume, bake(1)))
    }

    private func add(_ mode: LibraryImport, _ source: DocumentSnapshot, to shot: DocumentSnapshot,
                     take: LibraryResolution? = nil) throws -> (doc: DocumentSnapshot, plan: LibraryPlan) {
        var plan = try LibraryService.prepare(mode, source: source, path: "/library.macpoly", destination: shot)
        if let take {
            XCTAssertFalse(plan.conflicts.isEmpty)
            plan = try LibraryService.prepare(mode, source: source, path: "/library.macpoly", destination: shot,
                                              resolutions: Dictionary(uniqueKeysWithValues: plan.conflicts.map { ($0.id, take) }))
        }
        return (try run(shot, plan.command()), plan)
    }

    func testAppendedSmokeBringsItsBakeAndPointsAtItsOwnEmitter() throws {
        let source = try library()
        let (one, plan) = try add(.append, source, to: .makeEmpty())
        XCTAssertEqual(plan.notes, [])
        let plume = try id("Plume", in: one)
        XCTAssertNil(source.objects[plume])
        XCTAssertEqual(one.volumeBakes, [plume: try bake(1)])
        XCTAssertEqual(one.objects[plume]?.volume?.sourceIDs, [try id("Coal", in: one)])
        XCTAssertEqual(try add(.append, source, to: one).doc.volumeBakes.count, 2)
    }

    func testResyncFollowsTheLibraryAndKeepsLocalChanges() throws {
        var source = try library()
        var shot = try add(.link, source, to: .makeEmpty()).doc
        let link = shot.libraryLinks[0].id, there = try id("Plume", in: source), here = try id("Plume", in: shot)
        XCTAssertEqual(try add(.resync(link), source, to: shot).doc.semanticHash(), shot.semanticHash())
        source.objects[there]!.volume!.look.density = 2
        source = try run(source, .setVolumeBake(objectID: there, bake(2)))
        shot = try add(.resync(link), source, to: shot).doc
        XCTAssertEqual(shot.objects[here]?.volume?.look.density, 2)
        XCTAssertEqual(shot.volumeBakes[here], try bake(2))
        // A bake made here stays until the library also changes, and then the artist decides.
        shot = try run(shot, .setVolumeBake(objectID: here, bake(5)))
        XCTAssertEqual(try add(.resync(link), source, to: shot).doc.volumeBakes[here], try bake(5))
        source = try run(source, .setVolumeBake(objectID: there, bake(3)))
        XCTAssertEqual(try LibraryService.prepare(.resync(link), source: source, path: "/l.macpoly", destination: shot).conflicts.map(\.field), ["baked smoke"])
        XCTAssertEqual(try add(.resync(link), source, to: shot, take: .local).doc.volumeBakes[here], try bake(5))
        XCTAssertEqual(try add(.resync(link), source, to: shot, take: .upstream).doc.volumeBakes[here], try bake(3))
        // The library can take the smoke away, and the bake goes with it.
        source = try run(source, .setVolume(objectID: there, nil))
        let without = try add(.resync(link), source, to: shot, take: .upstream).doc
        XCTAssertFalse(without.usesVolumes)
    }

    func testMissingEmitterIsNamed() throws {
        var source = try library()
        var shot = try add(.link, source, to: .makeEmpty()).doc
        shot = try run(shot, .deleteObjects(objectIDs: [id("Coal", in: shot)], keepChildren: false))
        var volume = source.objects[try id("Plume", in: source)]!.volume!
        volume.look.density = 3
        source = try run(source, .setVolume(objectID: id("Plume", in: source), volume))
        // Deleting the emitter also wrote its name into the settings here, so both sides changed them.
        let (next, plan) = try add(.resync(shot.libraryLinks[0].id), source, to: shot, take: .upstream)
        let plume = try XCTUnwrap(next.objects[try id("Plume", in: next)])
        XCTAssertEqual(plume.volume?.simulation?.emitters.first?.name, "Coal")
        XCTAssertTrue(plan.notes.contains { $0.contains("‘Plume’") }, "\(plan.notes)")
    }

    func testLinksFromBeforeSmokeStillResync() throws {
        var source = DocumentSnapshot.makeEmpty()
        source = try run(source, .addObject(object: SceneObject(name: "Plume", collectionID: source.rootCollectionID, kind: .empty)))
        let shot = try add(.link, source, to: .makeEmpty()).doc
        XCTAssertFalse(shot.libraryLinks[0].records.contains { $0.fields["smoke, fire or fog"] != nil || $0.fields["baked smoke"] != nil })
        source = try run(source, .setVolume(objectID: id("Plume", in: source), SceneVolume(kind: .fire)))
        source = try run(source, .setVolumeBake(objectID: id("Plume", in: source), bake(1)))
        let next = try add(.resync(shot.libraryLinks[0].id), source, to: shot).doc
        XCTAssertEqual(next.objects[try id("Plume", in: next)]?.volume?.kind, .fire)
        XCTAssertEqual(next.volumeBakes.count, 1)
    }
}
