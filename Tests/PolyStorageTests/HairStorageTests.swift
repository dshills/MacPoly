import PolyCore
@testable import PolyStorage
import XCTest

final class HairStorageTests: XCTestCase {
    func testAHairstyleSurvivesSavingAndDeclaresItsFeature() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let plain = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        XCTAssertFalse(try PackageFeature.requirements(for: plain, limits: .default).features.contains("hair-styles.v1"))
        let made = try plain.hairCommand(HairStyle(.braid, finish: .cards, length: 1.4, curl: 0.3), on: hero), scene = try run(made.command, plain)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("hair-styles.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.objects[made.objectID]?.hair, scene.objects[made.objectID]?.hair)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        // It is still adjustable.
        XCTAssertNoThrow(try run(reopened.hairCommand(HairStyle(.short), on: hero, replacing: made.objectID).command, reopened))
    }

    func testBrowsStillFollowTheHairInAnOpenedProject() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("brows-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Brows.macpoly"), empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        XCTAssertFalse(try PackageWriter().write(snapshot: empty, to: url).manifest.requiredFeatures.contains("color-links.v1"))
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let scene = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(saved.manifest.requiredFeatures.contains("color-links.v1"))
        let read = try PackageReader().read(at: url).snapshot, brows = try XCTUnwrap(read.materials.values.first { $0.name == "Hero Brows" })
        XCTAssertEqual(read.semanticHash(), scene.semanticHash())
        XCTAssertNotNil(brows.colorLink)
        XCTAssertEqual(brows.colorLink, scene.materials[brows.id]?.colorLink)
        let blond = try run(read.hairCommand(HairStyle(.short, color: [0.6, 0.4, 0.2]), on: hero).command, read)
        XCTAssertEqual(blond.materials[brows.id]?.baseColorFactor.x ?? 0, 0.6 * 0.65, accuracy: 1e-9)
    }
}
