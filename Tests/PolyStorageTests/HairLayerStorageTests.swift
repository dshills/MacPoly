import PolyCore
@testable import PolyStorage
import XCTest

final class HairLayerStorageTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    func testDrawnHairSurvivesSavingAndDeclaresItsFeature() throws {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let start = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        let plain = try run(start.hairCommand(HairStyle(.bob), on: hero).command, start)
        XCTAssertFalse(try PackageFeature.requirements(for: plain, limits: .default).features.contains("hair-layers.v1"))
        let made = try start.drawnHairCommand(.twinBraids, on: hero), scene = try run(made.command, start)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("hair-layers.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.objects[made.objectID]?.hair, scene.objects[made.objectID]?.hair)
        XCTAssertEqual(read.semanticHash(), scene.semanticHash())
        XCTAssertFalse(read.isReadOnly)
        XCTAssertEqual(read.materials.values.first { $0.name == "Hero Hair Shine" }?.colorLink?.shade, ColorLink.hairShine)
        // The light tone outlasts the drawn hair, and older versions cannot read it.
        let bob = try run(read.hairCommand(HairStyle(.bob), on: hero, replacing: made.objectID).command, read)
        XCTAssertTrue(try PackageFeature.requirements(for: bob, limits: .default).features.contains("hair-layers.v1"))
    }

    func testLayersOutOfRangeAreRefusedOnReading() throws {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let start = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        let made = try start.drawnHairCommand(.twinBraids, on: hero)
        var scene = try run(made.command, start)
        scene.objects[made.objectID]?.hair?.layers?[0].width = 50
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try { _ = try PackageWriter().write(snapshot: scene, to: url); _ = try PackageReader().read(at: url) }())
    }
}
