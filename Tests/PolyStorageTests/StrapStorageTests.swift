import PolyCore
@testable import PolyStorage
import XCTest

final class StrapStorageTests: XCTestCase {
    func testStrapsSurviveSavingAndStayAdjustable() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        XCTAssertFalse(try PackageFeature.requirements(for: bare, limits: .default).features.contains("straps.v1"))
        var scene = try run(bare.ruffleCommand(Ruffle(.waist), on: hero).command, bare)
        for set in StrapSet.allCases where set != .cuffs { scene = try run(scene.strapSetCommand(set, on: hero).command, scene) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("straps.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.straps(on: hero), scene.straps(on: hero))
        for id in scene.straps(on: hero) { XCTAssertEqual(reopened.objects[id]?.strap, scene.objects[id]?.strap) }
        // What hangs on the belt still turns with the legs.
        XCTAssertFalse(try XCTUnwrap(scene.skeletons.values.first).relations.isEmpty)
        XCTAssertEqual(reopened.skeletons.values.first?.relations, scene.skeletons.values.first?.relations)
        // The belt can still be changed.
        let belt = try XCTUnwrap(reopened.straps(on: hero).first { reopened.objects[$0]?.strap?.fittings.contains { $0.kind == .pouch } == true && reopened.objects[$0]?.strap?.route.part == .hips })
        var wider = try XCTUnwrap(reopened.objects[belt]?.strap)
        wider.width *= 1.2
        XCTAssertNoThrow(try run(reopened.strapCommand(wider, on: hero, replacing: belt).command, reopened))
    }
}
